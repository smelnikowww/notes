import 'dart:io';

import 'package:flutter/services.dart';

import 'git_client.dart';
import 'git_models.dart';
import 'git_operations.dart';

/// Git backend for Android backed by JGit through a MethodChannel.
class AndroidJGitClient implements GitOperations {
  AndroidJGitClient({MethodChannel? channel})
    : _channel = channel ?? const MethodChannel('notes/git');

  final MethodChannel _channel;

  Future<dynamic> _invoke(String method, Map<String, dynamic> args) async {
    try {
      return await _channel.invokeMethod<dynamic>(method, args);
    } on PlatformException catch (error) {
      final code = _mapCode(error.code);
      final message = error.message ?? 'Операция Git завершилась с ошибкой.';
      final details = error.details;
      throw GitException(
        code,
        message,
        stderr: details is String ? details : null,
      );
    } on MissingPluginException catch (error) {
      throw GitException(
        GitErrorCode.commandFailed,
        'JGit-мост недоступен на этом устройстве.',
        stderr: error.toString(),
      );
    }
  }

  GitErrorCode _mapCode(String code) {
    switch (code) {
      case 'authFailed':
        return GitErrorCode.authFailed;
      case 'network':
        return GitErrorCode.network;
      case 'nonFastForward':
        return GitErrorCode.nonFastForward;
      case 'branchMissing':
        return GitErrorCode.branchMissing;
      case 'invalidBranch':
        return GitErrorCode.invalidBranch;
      case 'notSynced':
        return GitErrorCode.notSynced;
      case 'dirtyWorkingTree':
        return GitErrorCode.dirtyWorkingTree;
      case 'notARepository':
        return GitErrorCode.notARepository;
      case 'timeout':
        return GitErrorCode.timeout;
      case 'gitNotFound':
        return GitErrorCode.gitNotFound;
      default:
        return GitErrorCode.commandFailed;
    }
  }

  Map<String, dynamic> _base(
    Directory repoDir,
    String branch, [
    GitAuth? auth,
  ]) {
    return {
      'repoDir': repoDir.path,
      'branch': branch,
      'username': auth?.username ?? 'x-access-token',
      'token': auth?.token ?? '',
    };
  }

  @override
  Future<void> validateBranchName(String branch) async {
    final trimmed = branch.trim();
    if (trimmed.isEmpty || trimmed != branch) {
      throw const GitException(
        GitErrorCode.invalidBranch,
        'Имя ветки не может быть пустым или содержать пробелы по краям.',
      );
    }
    final result = await _invoke('validateBranch', {'branch': branch});
    if (result != true) {
      throw GitException(
        GitErrorCode.invalidBranch,
        'Некорректное имя ветки: $branch',
      );
    }
  }

  @override
  Future<void> initLocalRepository({
    required Directory repoDir,
    required String remoteUrl,
    required String branch,
    GitAuth? auth,
  }) async {
    await validateBranchName(branch);
    await _invoke('initRepository', {
      ..._base(repoDir, branch, auth),
      'remoteUrl': remoteUrl,
    });
  }

  @override
  Future<void> fetch({
    required String branch,
    GitAuth? auth,
    required Directory repoDir,
  }) async {
    await _invoke('fetch', _base(repoDir, branch, auth));
  }

  @override
  Future<String?> remoteHead(
    String branch, {
    required Directory repoDir,
  }) async {
    final result = await _invoke('remoteHead', _base(repoDir, branch));
    return result as String?;
  }

  @override
  Future<List<GitCommit>> remoteCommits({
    required Directory repoDir,
    required String branch,
    GitAuth? auth,
    int limit = 50,
  }) async {
    final result = await _invoke('remoteCommits', {
      ..._base(repoDir, branch, auth),
      'limit': limit.clamp(1, 200),
    });
    if (result is! List) {
      return const [];
    }
    final commits = <GitCommit>[];
    for (final raw in result) {
      if (raw is! Map) {
        continue;
      }
      final map = Map<dynamic, dynamic>.from(raw);
      final sha = map['sha'] as String? ?? '';
      final shortSha = map['shortSha'] as String? ?? '';
      final dateMillis = map['dateMillis'];
      if (sha.isEmpty || shortSha.isEmpty || dateMillis is! num) {
        continue;
      }
      commits.add(
        GitCommit(
          sha: sha,
          shortSha: shortSha,
          author: map['author'] as String? ?? '',
          date: DateTime.fromMillisecondsSinceEpoch(
            dateMillis.toInt(),
            isUtc: true,
          ),
          subject: map['subject'] as String? ?? '',
        ),
      );
    }
    return commits;
  }

  @override
  Future<SyncSnapshot> fetchAndInspect({
    required Directory repoDir,
    required String branch,
    GitAuth? auth,
    bool localStateChanges = false,
  }) async {
    final result = await _invoke('fetchAndInspect', {
      ..._base(repoDir, branch, auth),
      'localStateChanges': localStateChanges,
    }) as Map<dynamic, dynamic>;
    final relationName = result['relation'] as String;
    final relation = SyncRelation.values.firstWhere(
      (value) => value.name == relationName,
      orElse: () => SyncRelation.diverged,
    );
    return SyncSnapshot(
      branch: branch,
      localHead: result['localHead'] as String?,
      remoteHead: result['remoteHead'] as String?,
      relation: relation,
      workingTreeDirty: result['workingTreeDirty'] as bool? ?? false,
      localStateChanges:
          result['localStateChanges'] as bool? ?? localStateChanges,
    );
  }

  @override
  Future<bool> commitFile({
    required Directory repoDir,
    required File source,
    required String relativePath,
    required String message,
  }) async {
    final result = await _invoke('commitFile', {
      'repoDir': repoDir.path,
      'sourcePath': source.path,
      'relativePath': relativePath,
      'message': message,
    });
    return result == true;
  }

  @override
  Future<void> push({
    required Directory repoDir,
    required String branch,
    GitAuth? auth,
  }) async {
    await _invoke('push', _base(repoDir, branch, auth));
  }

  @override
  Future<void> forcePushWithLease({
    required Directory repoDir,
    required String branch,
    required String expectedRemoteSha,
    GitAuth? auth,
  }) async {
    await _invoke('forcePushWithLease', {
      ..._base(repoDir, branch, auth),
      'expectedRemoteSha': expectedRemoteSha,
    });
  }

  @override
  Future<void> resetToRemote({
    required Directory repoDir,
    required String branch,
    GitAuth? auth,
  }) async {
    await _invoke('resetToRemote', _base(repoDir, branch, auth));
  }

  @override
  Future<String> trimHistory({
    required Directory repoDir,
    required String branch,
    GitAuth? auth,
    String message = 'Trim history',
  }) async {
    final result = await _invoke('trimHistory', {
      ..._base(repoDir, branch, auth),
      'message': message,
    });
    return result as String;
  }
}
