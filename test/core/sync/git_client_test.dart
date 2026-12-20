import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:notes/core/sync/git_client.dart';
import 'package:notes/core/sync/git_models.dart';
import 'package:notes/core/sync/git_runner.dart';

import '../../helpers/git_fixtures.dart';

class _FakeGitRunner implements GitRunner {
  _FakeGitRunner(this.result);

  final GitProcessResult result;
  final List<List<String>> args = [];
  final List<Map<String, String>?> envs = [];

  @override
  Future<GitProcessResult> run(
    String executable,
    List<String> arguments, {
    String? workingDirectory,
    Map<String, String>? environment,
    String? stdinText,
  }) async {
    args.add(arguments);
    envs.add(environment);
    return result;
  }
}

void main() {
  late Directory tempDir;
  late Directory bareRepo;
  late String remoteUrl;
  final client = GitClient();

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('notes_git_');
    bareRepo = Directory('${tempDir.path}/remote.git')..createSync();
    await createBareRepo(bareRepo);
    remoteUrl = bareRepo.path;
  });

  tearDown(() async {
    await tempDir.delete(recursive: true);
  });

  Future<Directory> initDevice(String name, {String branch = 'main'}) async {
    final dir = Directory('${tempDir.path}/$name');
    await client.initLocalRepository(
      repoDir: dir,
      remoteUrl: remoteUrl,
      branch: branch,
    );
    return dir;
  }

  Future<void> writeAndCommit(
    Directory repoDir,
    String content, {
    String path = 'Заметки.7z',
    String message = 'Update archive',
  }) async {
    final file = File(
      '${tempDir.path}/src-${DateTime.now().microsecondsSinceEpoch}.7z',
    )..writeAsStringSync(content);
    await client.commitFile(
      repoDir: repoDir,
      source: file,
      relativePath: path,
      message: message,
    );
  }

  test('validates branch names', () async {
    await client.validateBranchName('main');
    await client.validateBranchName('notes/dev-1');
    await expectLater(
      client.validateBranchName('bad branch'),
      throwsA(
        isA<GitException>().having(
          (e) => e.code,
          'code',
          GitErrorCode.invalidBranch,
        ),
      ),
    );
    await expectLater(
      client.validateBranchName(''),
      throwsA(
        isA<GitException>().having(
          (e) => e.code,
          'code',
          GitErrorCode.invalidBranch,
        ),
      ),
    );
    await expectLater(
      client.validateBranchName('bad~name'),
      throwsA(
        isA<GitException>().having(
          (e) => e.code,
          'code',
          GitErrorCode.invalidBranch,
        ),
      ),
    );
  });

  test(
    'initializes fresh repo, commits and fast-forward pushes to default main',
    () async {
      final device = await initDevice('a');
      await writeAndCommit(device, 'v1');

      final before = await client.fetchAndInspect(
        repoDir: device,
        branch: 'main',
      );
      expect(before.relation, SyncRelation.localAhead);
      expect(before.canPushFastForward, isTrue);
      expect(before.needsConflict, isFalse);

      await client.push(repoDir: device, branch: 'main');
      final after = await client.fetchAndInspect(
        repoDir: device,
        branch: 'main',
      );
      expect(after.relation, SyncRelation.upToDate);
      expect(await remoteFile(bareRepo, 'main', 'Заметки.7z'), 'v1');
      expect(await remoteHeads(bareRepo), ['refs/heads/main']);
    },
  );

  test('initializes device from existing remote and custom branch', () async {
    final a = await initDevice('a', branch: 'notes/dev');
    await writeAndCommit(a, 'shared');
    await client.push(repoDir: a, branch: 'notes/dev');

    final b = await initDevice('b', branch: 'notes/dev');
    expect(File('${b.path}/Заметки.7z').readAsStringSync(), 'shared');
    expect(await remoteFile(bareRepo, 'notes/dev', 'Заметки.7z'), 'shared');

    // Branch missing on a non-empty repo is reported clearly.
    await expectLater(
      initDevice('c', branch: 'missing'),
      throwsA(
        isA<GitException>().having(
          (e) => e.code,
          'code',
          GitErrorCode.branchMissing,
        ),
      ),
    );
  });

  test('remote ahead without local changes can pull cleanly', () async {
    final a = await initDevice('a');
    await writeAndCommit(a, 'v1');
    await client.push(repoDir: a, branch: 'main');
    final b = await initDevice('b');

    await writeAndCommit(b, 'v2 from b');
    await client.push(repoDir: b, branch: 'main');

    final snapshot = await client.fetchAndInspect(repoDir: a, branch: 'main');
    expect(snapshot.relation, SyncRelation.remoteAhead);
    expect(snapshot.canPullCleanly, isTrue);
    expect(snapshot.needsConflict, isFalse);

    await client.resetToRemote(repoDir: a, branch: 'main');
    expect(File('${a.path}/Заметки.7z').readAsStringSync(), 'v2 from b');
    final after = await client.fetchAndInspect(repoDir: a, branch: 'main');
    expect(after.relation, SyncRelation.upToDate);
  });

  test(
    'remote ahead with local state changes requires conflict resolution',
    () async {
      final a = await initDevice('a');
      await writeAndCommit(a, 'v1');
      await client.push(repoDir: a, branch: 'main');
      final b = await initDevice('b');
      await writeAndCommit(b, 'v2 from b');
      await client.push(repoDir: b, branch: 'main');

      final snapshot = await client.fetchAndInspect(
        repoDir: a,
        branch: 'main',
        localStateChanges: true,
      );
      expect(snapshot.relation, SyncRelation.remoteAhead);
      expect(snapshot.hasLocalChanges, isTrue);
      expect(snapshot.canPullCleanly, isFalse);
      expect(snapshot.needsConflict, isTrue);

      // Dirty working tree is also detected as local changes.
      File('${a.path}/Заметки.7z').writeAsStringSync('uncommitted');
      final dirty = await client.fetchAndInspect(repoDir: a, branch: 'main');
      expect(dirty.workingTreeDirty, isTrue);
      expect(dirty.needsConflict, isTrue);
    },
  );

  test('local ahead pushes fast-forward when remote did not move', () async {
    final a = await initDevice('a');
    await writeAndCommit(a, 'v1');
    await client.push(repoDir: a, branch: 'main');
    await writeAndCommit(a, 'v2 local');

    final snapshot = await client.fetchAndInspect(repoDir: a, branch: 'main');
    expect(snapshot.relation, SyncRelation.localAhead);
    expect(snapshot.canPushFastForward, isTrue);

    await client.push(repoDir: a, branch: 'main');
    expect(await remoteFile(bareRepo, 'main', 'Заметки.7z'), 'v2 local');
    expect(await commitCount(bareRepo, 'main'), 2);
  });

  test('diverged histories are detected and force-with-lease respects expected sha', () async {
    final a = await initDevice('a');
    await writeAndCommit(a, 'base');
    await client.push(repoDir: a, branch: 'main');
    final b = await initDevice('b');

    await writeAndCommit(a, 'a local');
    await writeAndCommit(b, 'b remote');
    await client.push(repoDir: b, branch: 'main');

    final snapshot = await client.fetchAndInspect(repoDir: a, branch: 'main');
    expect(snapshot.relation, SyncRelation.diverged);
    expect(snapshot.needsConflict, isTrue);
    final expectedRemote = snapshot.remoteHead!;

    // Remote moves again after the snapshot: stale lease must reject the push.
    await writeAndCommit(b, 'b remote 2');
    await client.push(repoDir: b, branch: 'main');
    await expectLater(
      client.forcePushWithLease(
        repoDir: a,
        branch: 'main',
        expectedRemoteSha: expectedRemote,
      ),
      throwsA(
        isA<GitException>().having(
          (e) => e.code,
          'code',
          GitErrorCode.nonFastForward,
        ),
      ),
    );
    expect(await remoteFile(bareRepo, 'main', 'Заметки.7z'), 'b remote 2');

    // Fresh fetch + lease succeeds and makes local state the main version.
    final fresh = await client.fetchAndInspect(repoDir: a, branch: 'main');
    await client.forcePushWithLease(
      repoDir: a,
      branch: 'main',
      expectedRemoteSha: fresh.remoteHead!,
    );
    expect(await remoteFile(bareRepo, 'main', 'Заметки.7z'), 'a local');
    expect(await remoteHeads(bareRepo), ['refs/heads/main']);
  });

  test('take remote after divergence discards local commits without backup branches', () async {
    final a = await initDevice('a');
    await writeAndCommit(a, 'base');
    await client.push(repoDir: a, branch: 'main');
    final b = await initDevice('b');

    await writeAndCommit(a, 'a local');
    await writeAndCommit(b, 'b remote');
    await client.push(repoDir: b, branch: 'main');

    final snapshot = await client.fetchAndInspect(repoDir: a, branch: 'main');
    expect(snapshot.needsConflict, isTrue);
    await client.resetToRemote(repoDir: a, branch: 'main');
    expect(File('${a.path}/Заметки.7z').readAsStringSync(), 'b remote');
    expect(await remoteHeads(bareRepo), ['refs/heads/main']);
  });

  test(
    'trim history creates one orphan commit and force-pushes with lease',
    () async {
      final a = await initDevice('a');
      for (var i = 1; i <= 3; i++) {
        await writeAndCommit(a, 'v$i', message: 'commit $i');
        await client.push(repoDir: a, branch: 'main');
      }
      expect(await commitCount(bareRepo, 'main'), 3);

      final newCommit = await client.trimHistory(
        repoDir: a,
        branch: 'main',
        message: 'Trim history',
      );
      expect(newCommit, isNotEmpty);
      expect(await commitCount(bareRepo, 'main'), 1);
      expect(await remoteFile(bareRepo, 'main', 'Заметки.7z'), 'v3');
      expect(await remoteHeads(bareRepo), ['refs/heads/main']);
      final snapshot = await client.fetchAndInspect(repoDir: a, branch: 'main');
      expect(snapshot.relation, SyncRelation.upToDate);

      // A fresh device can initialize from the trimmed history.
      final fresh = await initDevice('fresh');
      await client.resetToRemote(repoDir: fresh, branch: 'main');
      expect(File('${fresh.path}/Заметки.7z').readAsStringSync(), 'v3');
      expect(await remoteHeads(bareRepo), ['refs/heads/main']);
    },
  );

  test('trim refuses dirty or unsynchronized repository', () async {
    final a = await initDevice('a');
    await writeAndCommit(a, 'v1');
    await client.push(repoDir: a, branch: 'main');

    File('${a.path}/dirty.txt').writeAsStringSync('x');
    await expectLater(
      client.trimHistory(repoDir: a, branch: 'main'),
      throwsA(
        isA<GitException>().having(
          (e) => e.code,
          'code',
          GitErrorCode.dirtyWorkingTree,
        ),
      ),
    );
    File('${a.path}/dirty.txt').deleteSync();

    await writeAndCommit(a, 'v2');
    await expectLater(
      client.trimHistory(repoDir: a, branch: 'main'),
      throwsA(
        isA<GitException>().having(
          (e) => e.code,
          'code',
          GitErrorCode.notSynced,
        ),
      ),
    );
  });

  test(
    'auth token is passed only via environment and never stored in repo config',
    () async {
      final repoDir = await initDevice('a');
      const token = 'unit-test-token-not-a-secret-123';
      final auth = GitAuth(token: token);

      await writeAndCommit(repoDir, 'v1');
      await client.push(repoDir: repoDir, branch: 'main', auth: auth);
      await client.fetch(branch: 'main', auth: auth, repoDir: repoDir);

      final config = File('${repoDir.path}/.git/config').readAsStringSync();
      expect(config, isNot(contains(token)));
      expect(config, isNot(contains('extraHeader')));
      expect(config, isNot(contains('Authorization')));

      // Fake runner records the env: plaintext token is not in argv or env.
      final fake = _FakeGitRunner(
        const GitProcessResult(exitCode: 0, stdout: '', stderr: ''),
      );
      final fakeClient = GitClient(runner: fake);
      await fakeClient.fetch(branch: 'main', auth: auth, repoDir: repoDir);
      final callArgs = fake.args.single;
      final callEnv = fake.envs.single!;
      expect(callArgs.any((arg) => arg.contains(token)), isFalse);
      expect(callEnv.values.any((value) => value.contains(token)), isFalse);
      final encoded = base64.encode(utf8.encode('x-access-token:$token'));
      expect(callEnv['GIT_CONFIG_VALUE_0'], contains(encoded));
      expect(callEnv['GIT_TERMINAL_PROMPT'], '0');
    },
  );

  test('maps auth failures without leaking token', () async {
    const token = 'unit-test-token-leak-check-456';
    final fake = _FakeGitRunner(
      const GitProcessResult(
        exitCode: 128,
        stdout: '',
        stderr: 'fatal: Authentication failed for https://example.com/repo unit-test-token-leak-check-456',
      ),
    );
    final fakeClient = GitClient(runner: fake);
    try {
      await fakeClient.fetch(
        branch: 'main',
        auth: const GitAuth(token: token),
        repoDir: Directory(tempDir.path),
      );
      fail('expected auth failure');
    } on GitException catch (error) {
      expect(error.code, GitErrorCode.authFailed);
      expect(error.toString(), isNot(contains(token)));
      expect(error.stderr, isNot(contains(token)));
    }
  });

  test(
    'remoteCommits fetches fresh remote history, newest first, max 50',
    () async {
      final a = await initDevice('a');
      for (var i = 1; i <= 55; i++) {
        await writeAndCommit(a, 'v$i', message: 'Commit $i');
      }
      await client.push(repoDir: a, branch: 'main');

      final b = await initDevice('b');
      final commits = await client.remoteCommits(repoDir: b, branch: 'main');
      expect(commits, hasLength(50));
      expect(commits.first.subject, 'Commit 55');
      expect(commits.last.subject, 'Commit 6');
      expect(commits.first.shortSha, hasLength(7));
      expect(commits.first.author, 'Notes');
      for (var i = 1; i < commits.length; i++) {
        expect(commits[i - 1].date.isBefore(commits[i].date), isFalse);
      }

      // Another device pushes; the next call must fetch fresh data.
      await writeAndCommit(a, 'v56', message: 'Fresh remote commit');
      await client.push(repoDir: a, branch: 'main');
      final refreshed = await client.remoteCommits(
        repoDir: b,
        branch: 'main',
        limit: 10,
      );
      expect(refreshed, hasLength(10));
      expect(refreshed.first.subject, 'Fresh remote commit');
      expect(refreshed.last.subject, 'Commit 47');

      await expectLater(
        client.remoteCommits(repoDir: b, branch: 'missing'),
        throwsA(
          isA<GitException>().having(
            (e) => e.code,
            'code',
            GitErrorCode.branchMissing,
          ),
        ),
      );
    },
  );
}
