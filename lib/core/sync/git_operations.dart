import 'dart:io';

import 'git_client.dart';
import 'git_models.dart';

abstract interface class GitOperations {
  Future<void> validateBranchName(String branch);

  Future<void> initLocalRepository({
    required Directory repoDir,
    required String remoteUrl,
    required String branch,
    GitAuth? auth,
  });

  Future<void> fetch({
    required String branch,
    GitAuth? auth,
    required Directory repoDir,
  });

  Future<String?> remoteHead(String branch, {required Directory repoDir});

  Future<List<GitCommit>> remoteCommits({
    required Directory repoDir,
    required String branch,
    GitAuth? auth,
    int limit = 50,
  });

  Future<SyncSnapshot> fetchAndInspect({
    required Directory repoDir,
    required String branch,
    GitAuth? auth,
    bool localStateChanges = false,
  });

  Future<bool> commitFile({
    required Directory repoDir,
    required File source,
    required String relativePath,
    required String message,
  });

  Future<void> push({
    required Directory repoDir,
    required String branch,
    GitAuth? auth,
  });

  Future<void> forcePushWithLease({
    required Directory repoDir,
    required String branch,
    required String expectedRemoteSha,
    GitAuth? auth,
  });

  Future<void> resetToRemote({
    required Directory repoDir,
    required String branch,
    GitAuth? auth,
  });

  Future<String> trimHistory({
    required Directory repoDir,
    required String branch,
    GitAuth? auth,
    String message = 'Trim history',
  });
}
