import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:notes/core/app/notes_service.dart';
import 'package:notes/core/archive/archive_errors.dart';
import 'package:notes/core/archive/archive_service.dart';
import 'package:notes/core/archive/seven_zip.dart';
import 'package:notes/core/security/pin_service.dart';
import 'package:notes/core/state/workspace.dart';
import 'package:notes/core/sync/git_client.dart';
import 'package:notes/core/sync/git_models.dart';

import '../../helpers/git_fixtures.dart';
import '../../helpers/memory_vault.dart';

const _password = 'Strong-Archive-Password-2026!';

ArchiveService _archiveService() =>
    ArchiveService(SevenZipService(executable: '7z'));

void main() {
  late Directory tempDir;
  late Directory bareRepo;
  late String remoteUrl;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('notes_service_app_');
    bareRepo = Directory('${tempDir.path}/remote.git')..createSync();
    await createBareRepo(bareRepo);
    remoteUrl = bareRepo.path;
  });

  tearDown(() async {
    await tempDir.delete(recursive: true);
  });

  Future<NotesService> openDevice(String name, {MemoryVault? vault}) async {
    return NotesService.open(
      appDataDir: Directory('${tempDir.path}/$name'),
      git: GitClient(),
      archiveService: _archiveService(),
      vault: vault ?? MemoryVault(),
    );
  }

  test('initializes new repo, stores secrets and verifies PIN', () async {
    final vault = MemoryVault();
    final service = await openDevice('a', vault: vault);
    final outcome = await service.initialize(
      repoUrl: remoteUrl,
      branch: 'main',
      token: '',
      archivePassword: _password,
      pin: '1234',
    );

    expect(outcome.secretsPersisted, isTrue);
    expect(outcome.warning, isNull);
    expect(service.settings.initialized, isTrue);
    expect(service.settings.branch, 'main');
    expect(service.settings.localDirty, isFalse);
    expect(vault.stored!.archivePassword, _password);
    expect(service.workspace.orderedNotes, isEmpty);

    final pin = PinService(settingsStore: service.settingsStore);
    expect(
      (await pin.verifyPin('1234', keyBase64: vault.stored!.pinKey)).status,
      PinCheckStatus.ok,
    );
    expect(
      (await pin.verifyPin('0000', keyBase64: vault.stored!.pinKey)).status,
      PinCheckStatus.wrong,
    );

    // Git contains only the encrypted archive.
    final tree = await runGit([
      '-c',
      'core.quotePath=false',
      'ls-tree',
      '-r',
      '--name-only',
      'refs/heads/main',
    ], cwd: bareRepo.path);
    expect((tree.stdout as String).trim().split('\n'), ['Заметки.7z']);
    expect(await remoteHeads(bareRepo), ['refs/heads/main']);
  });

  test(
    'second device initializes from existing repo and reads notes',
    () async {
      final a = await openDevice('a');
      await a.initialize(
        repoUrl: remoteUrl,
        branch: 'main',
        token: '',
        archivePassword: _password,
        pin: '1111',
      );
      await a.workspace.createNote('Первая', content: 'Текст с устройства A');
      await a.markLocalDirty();
      await a.commitAndPush();

      final b = await openDevice('b');
      await b.initialize(
        repoUrl: remoteUrl,
        branch: 'main',
        token: '',
        archivePassword: _password,
        pin: '2222',
      );
      expect(b.workspace.orderedNotes, ['Первая.txt']);
      expect(b.workspace.readNote('Первая.txt'), 'Текст с устройства A');
      expect(await commitCount(bareRepo, 'main'), 2);
    },
  );

  test('rejects wrong password when existing archive is present', () async {
    final a = await openDevice('a');
    await a.initialize(
      repoUrl: remoteUrl,
      branch: 'main',
      token: '',
      archivePassword: _password,
      pin: '1111',
    );

    final b = await openDevice('b');
    await expectLater(
      b.initialize(
        repoUrl: remoteUrl,
        branch: 'main',
        token: '',
        archivePassword: 'Wrong-Password-123',
        pin: '2222',
      ),
      throwsA(
        isA<ArchiveException>().having(
          (error) => error.code,
          'code',
          ArchiveErrorCode.wrongPasswordOrCorrupt,
        ),
      ),
    );
    expect(b.settings.initialized, isFalse);
  });

  test('supports custom branch', () async {
    final a = await openDevice('a');
    await a.initialize(
      repoUrl: remoteUrl,
      branch: 'notes/dev',
      token: '',
      archivePassword: _password,
      pin: '1111',
    );
    expect(a.settings.branch, 'notes/dev');
    expect(await remoteHeads(bareRepo), ['refs/heads/notes/dev']);
  });

  test('reopens local session with stored secrets', () async {
    final vault = MemoryVault();
    final a = await openDevice('a', vault: vault);
    await a.initialize(
      repoUrl: remoteUrl,
      branch: 'main',
      token: '',
      archivePassword: _password,
      pin: '1234',
    );
    await a.workspace.createNote('Заметка', content: 'text');
    await a.markLocalDirty();
    await a.commitAndPush();

    final reopened = await openDevice('a', vault: vault);
    expect(reopened.settings.initialized, isTrue);
    final workspace = await reopened.openSession(
      archivePassword: vault.stored!.archivePassword,
      gitToken: vault.stored!.gitToken,
    );
    expect(workspace.readNote('Заметка.txt'), 'text');
    expect(reopened.hasSession, isTrue);
  });

  test(
    'sync flow: push, remote ahead pull, conflict actions and backup',
    () async {
      final a = await openDevice('a');
      await a.initialize(
        repoUrl: remoteUrl,
        branch: 'main',
        token: '',
        archivePassword: _password,
        pin: '1111',
      );
      await a.workspace.createNote('Общая', content: 'v1');
      await a.markLocalDirty();
      await a.commitAndPush();

      final b = await openDevice('b');
      await b.initialize(
        repoUrl: remoteUrl,
        branch: 'main',
        token: '',
        archivePassword: _password,
        pin: '2222',
      );

      // B edits and pushes; A pulls cleanly.
      await b.workspace.createNote('От B', content: 'B note');
      await b.markLocalDirty();
      await b.commitAndPush();

      final ahead = await a.checkRemote();
      expect(ahead.relation, SyncRelation.remoteAhead);
      expect(ahead.canPullCleanly, isTrue);
      await a.pullClean();
      expect(a.workspace.orderedNotes, contains('От B.txt'));
      expect(a.settings.localDirty, isFalse);
      expect((await a.checkRemote()).relation, SyncRelation.upToDate);

      // Local dirty change + remote change → conflict.
      await a.workspace.saveNote('Общая.txt', 'A local edit');
      await a.markLocalDirty();
      await b.workspace.saveNote('От B.txt', 'B remote edit');
      await b.markLocalDirty();
      await b.commitAndPush();
      final commitsBeforeCopy = await commitCount(bareRepo, 'main');

      final conflict = await a.checkRemote();
      expect(conflict.needsConflict, isTrue);

      final copy = await a.saveCurrentStateCopy();
      expect(copy.existsSync(), isTrue);
      expect(await commitCount(bareRepo, 'main'), commitsBeforeCopy);

      // Take cloud version.
      await a.takeCloud();
      expect(a.workspace.readNote('Общая.txt'), 'v1');
      expect(a.workspace.readNote('От B.txt'), 'B remote edit');
      expect(a.settings.localDirty, isFalse);

      // Make local state main.
      await a.workspace.saveNote('От B.txt', 'A wins');
      await a.markLocalDirty();
      await b.workspace.saveNote('От B.txt', 'B another edit');
      await b.markLocalDirty();
      await b.commitAndPush();

      final conflict2 = await a.checkRemote();
      expect(conflict2.needsConflict, isTrue);
      final savedBeforeMine = a.savedDir.listSync().length;
      await a.makeMineMain(saveLocalCopyFirst: true);
      expect(a.savedDir.listSync().length, savedBeforeMine + 1);
      expect(a.settings.localDirty, isFalse);

      // Fresh device sees A's version as main.
      final c = await openDevice('c');
      await c.initialize(
        repoUrl: remoteUrl,
        branch: 'main',
        token: '',
        archivePassword: _password,
        pin: '3333',
      );
      expect(c.workspace.readNote('От B.txt'), 'A wins');

      // Local backup saves verified archive and does not touch Git.
      await a.workspace.saveNote('От B.txt', 'not yet pushed');
      await a.markLocalDirty();
      final commitsBeforeBackup = await commitCount(bareRepo, 'main');
      final backupDir = Directory('${tempDir.path}/backups');
      final backup = await a.saveBackup(destinationDir: backupDir);
      expect(backup.path, endsWith('/Заметки.7z'));
      expect(await commitCount(bareRepo, 'main'), commitsBeforeBackup);
      expect(a.settings.lastBackupAt, isNotNull);

      final extractedDir = Directory('${tempDir.path}/backup-extracted');
      await _archiveService().extractVerifiedArchive(
        archive: backup,
        destination: extractedDir,
        password: _password,
      );
      final extracted = await NotesWorkspace.load(extractedDir);
      expect(extracted.readNote('От B.txt'), 'not yet pushed');
    },
  );

  test(
    'commitAndPush requires pull when remote ahead and rejects conflict',
    () async {
      final a = await openDevice('a');
      await a.initialize(
        repoUrl: remoteUrl,
        branch: 'main',
        token: '',
        archivePassword: _password,
        pin: '1111',
      );
      final b = await openDevice('b');
      await b.initialize(
        repoUrl: remoteUrl,
        branch: 'main',
        token: '',
        archivePassword: _password,
        pin: '2222',
      );
      await b.workspace.createNote('B note');
      await b.markLocalDirty();
      await b.commitAndPush();

      await expectLater(
        a.commitAndPush(),
        throwsA(
          isA<NotesServiceException>().having(
            (error) => error.code,
            'code',
            NotesServiceErrorCode.pullRequired,
          ),
        ),
      );

      await a.workspace.createNote('A note');
      await a.markLocalDirty();
      await expectLater(
        a.commitAndPush(),
        throwsA(
          isA<NotesServiceException>().having(
            (error) => error.code,
            'code',
            NotesServiceErrorCode.conflict,
          ),
        ),
      );
    },
  );

  test('trim history reduces remote commits to one and keeps state', () async {
    final a = await openDevice('a');
    await a.initialize(
      repoUrl: remoteUrl,
      branch: 'main',
      token: '',
      archivePassword: _password,
      pin: '1111',
    );
    await a.workspace.createNote('Заметка', content: 'v1');
    for (var i = 2; i <= 3; i++) {
      await a.workspace.saveNote('Заметка.txt', 'v$i');
      await a.markLocalDirty();
      await a.commitAndPush();
    }
    await a.markLocalDirty();
    await a.commitAndPush();
    expect(await commitCount(bareRepo, 'main'), greaterThan(1));

    final sha = await a.trimHistory();
    expect(sha, isNotEmpty);
    expect(await commitCount(bareRepo, 'main'), 1);
    expect(await remoteHeads(bareRepo), ['refs/heads/main']);
    expect(a.workspace.readNote('Заметка.txt'), 'v3');
    expect((await a.checkRemote()).isUpToDate, isTrue);

    // Unsynchronized/dirty trim is refused.
    await a.workspace.saveNote('Заметка.txt', 'dirty');
    await a.markLocalDirty();
    await expectLater(
      a.trimHistory(),
      throwsA(
        isA<NotesServiceException>().having(
          (error) => error.code,
          'code',
          NotesServiceErrorCode.notSynced,
        ),
      ),
    );
  });

  test('falls back without keyring and reports packages to install', () async {
    final vault = MemoryVault(available: false);
    final service = await openDevice('fallback', vault: vault);
    final outcome = await service.initialize(
      repoUrl: remoteUrl,
      branch: 'main',
      token: '',
      archivePassword: _password,
      pin: '1234',
    );
    expect(outcome.secretsPersisted, isFalse);
    expect(outcome.warning, isNotNull);
    expect(outcome.warning, contains('gnome-keyring'));
    expect(outcome.warning, contains('libsecret'));
    expect(service.settings.secretsPersisted, isFalse);
    expect(service.settings.pinUsesKey, isFalse);
    expect(vault.stored, isNull);
    expect(service.hasSession, isTrue);

    final pin = PinService(settingsStore: service.settingsStore);
    expect((await pin.verifyPin('1234')).status, PinCheckStatus.ok);
  });
}
