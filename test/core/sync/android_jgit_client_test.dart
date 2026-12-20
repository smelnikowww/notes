import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notes/core/sync/android_jgit_client.dart';
import 'package:notes/core/sync/git_client.dart';
import 'package:notes/core/sync/git_models.dart';

const _channel = MethodChannel('notes/git.test');

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  tearDown(() async {
    messenger.setMockMethodCallHandler(_channel, null);
  });

  test('fetchAndInspect maps snapshot and passes branch/token', () async {
    final calls = <MethodCall>[];
    messenger.setMockMethodCallHandler(_channel, (call) async {
      calls.add(call);
      return {
        'localHead': 'aaa',
        'remoteHead': 'bbb',
        'relation': 'remoteAhead',
        'workingTreeDirty': false,
        'localStateChanges': true,
      };
    });
    final client = AndroidJGitClient(channel: _channel);

    final snapshot = await client.fetchAndInspect(
      repoDir: Directory('/tmp/repo'),
      branch: 'note-branch',
      auth: const GitAuth(token: 'secret-token'),
      localStateChanges: true,
    );

    expect(calls.single.method, 'fetchAndInspect');
    final args = Map<String, dynamic>.from(calls.single.arguments as Map);
    expect(args['branch'], 'note-branch');
    expect(args['token'], 'secret-token');
    expect(args['localStateChanges'], isTrue);
    expect(snapshot.relation, SyncRelation.remoteAhead);
    expect(snapshot.remoteHead, 'bbb');
    expect(snapshot.localStateChanges, isTrue);
  });

  test(
    'forcePushWithLease passes expected sha and maps platform errors',
    () async {
      final calls = <MethodCall>[];
      var fail = false;
      messenger.setMockMethodCallHandler(_channel, (call) async {
        calls.add(call);
        if (fail) {
          throw PlatformException(
            code: 'nonFastForward',
            message: 'stale lease',
          );
        }
        return null;
      });
      final client = AndroidJGitClient(channel: _channel);

      await client.forcePushWithLease(
        repoDir: Directory('/tmp/repo'),
        branch: 'main',
        expectedRemoteSha: 'deadbeef',
        auth: const GitAuth(token: 'secret'),
      );
      final args = Map<String, dynamic>.from(calls.single.arguments as Map);
      expect(args['expectedRemoteSha'], 'deadbeef');
      expect(args['branch'], 'main');

      fail = true;
      await expectLater(
        client.forcePushWithLease(
          repoDir: Directory('/tmp/repo'),
          branch: 'main',
          expectedRemoteSha: 'old',
        ),
        throwsA(
          isA<GitException>().having(
            (e) => e.code,
            'code',
            GitErrorCode.nonFastForward,
          ),
        ),
      );
    },
  );

  test(
    'validateBranchName rejects invalid and delegates valid names',
    () async {
      messenger.setMockMethodCallHandler(_channel, (call) async {
        final args = Map<String, dynamic>.from(call.arguments as Map);
        return args['branch'] == 'valid-branch';
      });
      final client = AndroidJGitClient(channel: _channel);
      await client.validateBranchName('valid-branch');
      await expectLater(
        client.validateBranchName('bad'),
        throwsA(
          isA<GitException>().having(
            (e) => e.code,
            'code',
            GitErrorCode.invalidBranch,
          ),
        ),
      );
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
    },
  );

  test('commitFile and trimHistory return values', () async {
    messenger.setMockMethodCallHandler(_channel, (call) async {
      if (call.method == 'commitFile') return true;
      if (call.method == 'trimHistory') return 'newsha';
      return null;
    });
    final client = AndroidJGitClient(channel: _channel);
    final tempDir = await Directory.systemTemp.createTemp('android_git_');
    addTearDown(() => tempDir.delete(recursive: true));
    final source = File('${tempDir.path}/archive.7z')..writeAsStringSync('x');

    expect(
      await client.commitFile(
        repoDir: tempDir,
        source: source,
        relativePath: 'Заметки.7z',
        message: 'msg',
      ),
      isTrue,
    );
    expect(
      await client.trimHistory(
        repoDir: tempDir,
        branch: 'main',
        message: 'Trim history',
      ),
      'newsha',
    );
  });

  test('remoteCommits maps list and passes limit', () async {
    final calls = <MethodCall>[];
    messenger.setMockMethodCallHandler(_channel, (call) async {
      calls.add(call);
      return [
        {
          'sha': 'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa',
          'shortSha': 'aaaaaaa',
          'author': 'Alice',
          'dateMillis': 1700000000000,
          'subject': 'Newest commit',
        },
        {
          'sha': 'bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb',
          'shortSha': 'bbbbbbb',
          'author': 'Bob',
          'dateMillis': 1690000000000,
          'subject': 'Older commit',
        },
      ];
    });
    final client = AndroidJGitClient(channel: _channel);
    final commits = await client.remoteCommits(
      repoDir: Directory('/tmp/repo'),
      branch: 'main',
      auth: const GitAuth(token: 'secret-token'),
      limit: 50,
    );
    expect(calls.single.method, 'remoteCommits');
    final args = Map<String, dynamic>.from(calls.single.arguments as Map);
    expect(args['branch'], 'main');
    expect(args['limit'], 50);
    expect(args['token'], 'secret-token');
    expect(commits, hasLength(2));
    expect(commits.first.subject, 'Newest commit');
    expect(commits.first.author, 'Alice');
    expect(commits.first.shortSha, 'aaaaaaa');
    expect(commits.first.date.millisecondsSinceEpoch, 1700000000000);
    expect(commits.first.date.isUtc, isTrue);
  });
}
