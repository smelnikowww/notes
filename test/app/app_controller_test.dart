import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:notes/app/app_controller.dart';
import 'package:notes/core/app/notes_service.dart';
import 'package:notes/core/archive/archive_service.dart';
import 'package:notes/core/archive/seven_zip.dart';
import 'package:notes/core/editor/draft_store.dart';
import 'package:notes/core/security/pin_service.dart';
import 'package:notes/core/security/secret_vault.dart';

import '../helpers/git_fixtures.dart';
import '../helpers/memory_vault.dart';

const _password = 'Controller-Test-Password-2026!';

class _FailingDeleteVault extends MemoryVault {
  @override
  Future<void> delete() async {
    throw const SecretStoreUnavailable(
      reason: 'keyring locked',
      hint: 'sudo apt install gnome-keyring libsecret-1-0',
    );
  }
}

void main() {
  late Directory tempDir;
  late Directory bareRepo;
  late String remoteUrl;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('notes_controller_');
    bareRepo = Directory('${tempDir.path}/remote.git')..createSync();
    await createBareRepo(bareRepo);
    remoteUrl = bareRepo.path;
  });

  tearDown(() async {
    await tempDir.delete(recursive: true);
  });

  Future<AppController> makeController(
    String device, {
    MemoryVault? vault,
  }) async {
    final service = await NotesService.open(
      appDataDir: Directory('${tempDir.path}/$device'),
      archiveService: ArchiveService(SevenZipService(executable: '7z')),
      vault: vault ?? MemoryVault(),
    );
    final controller = AppController(
      service: service,
      pinService: PinService(settingsStore: service.settingsStore),
      drafts: DraftStore(service.draftsDir),
    );
    await controller.bootstrap();
    return controller;
  }

  test('setup, workspace edits, lock and unlock', () async {
    final vault = MemoryVault();
    final controller = await makeController('a', vault: vault);
    expect(controller.phase, AppPhase.setup);

    final ok = await controller.setup(
      repoUrl: remoteUrl,
      branch: 'main',
      token: '',
      password: _password,
      pin: '1234',
    );
    expect(ok, isTrue);
    expect(controller.phase, AppPhase.unlocked);
    expect(controller.lastError, isNull);
    expect(vault.stored, isNotNull);

    await controller.createNote('Идеи', content: 'Первая идея');
    expect(controller.workspace.orderedNotes, ['Идеи.txt']);
    expect(controller.settings.localDirty, isTrue);
    await controller.saveNote('Идеи.txt', 'Обновлённая идея');
    expect(controller.workspace.readNote('Идеи.txt'), 'Обновлённая идея');

    controller.lock();
    expect(controller.phase, AppPhase.locked);
    expect(controller.service.hasSession, isFalse);

    final wrong = await controller.unlock(pin: '0000');
    expect(wrong, isFalse);
    expect(controller.lastError, contains('Неверный PIN'));

    final right = await controller.unlock(pin: '1234');
    expect(right, isTrue);
    expect(controller.phase, AppPhase.unlocked);
    expect(controller.workspace.readNote('Идеи.txt'), 'Обновлённая идея');
  });

  test('fallback mode asks archive password and PAT after lock', () async {
    final vault = MemoryVault(available: false);
    final controller = await makeController('fallback', vault: vault);
    final ok = await controller.setup(
      repoUrl: remoteUrl,
      branch: 'main',
      token: '',
      password: _password,
      pin: '4321',
    );
    expect(ok, isTrue);
    expect(controller.fallbackRequired, isTrue);

    controller.lock();
    final unlocked = await controller.unlock(
      pin: '4321',
      archivePassword: _password,
      gitToken: '',
    );
    expect(unlocked, isTrue);
    expect(controller.phase, AppPhase.unlocked);
    expect(vault.stored, isNull);
  });

  test('drafts are recovered and marked as local changes', () async {
    final controller = await makeController('drafts');
    await controller.setup(
      repoUrl: remoteUrl,
      branch: 'main',
      token: '',
      password: _password,
      pin: '1111',
    );
    await controller.createNote('Черновик', content: 'saved');
    await controller.saveDraft(
      noteName: 'Черновик.txt',
      content: 'unsaved text',
      savedContent: 'saved',
    );
    final pending = await controller.pendingDraft('Черновик.txt', 'saved');
    expect(pending, isNotNull);
    expect(pending!.content, 'unsaved text');
    expect(controller.settings.localDirty, isTrue);

    await controller.saveNote('Черновик.txt', 'unsaved text');
    expect(
      await controller.pendingDraft('Черновик.txt', 'unsaved text'),
      isNull,
    );
  });

  test(
    'wipeAllData removes local files, secrets and returns to setup',
    () async {
      final vault = MemoryVault();
      final controller = await makeController('wipe', vault: vault);
      await controller.setup(
        repoUrl: remoteUrl,
        branch: 'main',
        token: '',
        password: _password,
        pin: '1234',
      );
      await controller.createNote('Секретная', content: 'данные');
      await controller.saveDraft(
        noteName: 'Секретная.txt',
        content: 'unsaved',
        savedContent: 'данные',
      );
      final appData = controller.service.appDataDir;
      expect(await Directory('${appData.path}/state').exists(), isTrue);
      expect(await Directory('${appData.path}/repo').exists(), isTrue);
      expect(vault.stored, isNotNull);

      final ok = await controller.wipeAllData();
      expect(ok, isTrue);
      expect(controller.phase, AppPhase.setup);
      expect(controller.service.hasSession, isFalse);
      expect(controller.settings.initialized, isFalse);
      expect(vault.stored, isNull);
      expect(await Directory('${appData.path}/state').exists(), isFalse);
      expect(await Directory('${appData.path}/repo').exists(), isFalse);
      expect(await Directory('${appData.path}/drafts').exists(), isFalse);
      expect(
        File('${appData.path}/settings.json').readAsStringSync(),
        contains('"initialized": false'),
      );
    },
  );

  test(
    'wipeAllData still removes local files when keychain deletion fails',
    () async {
      final vault = _FailingDeleteVault();
      final controller = await makeController('wipe-warn', vault: vault);
      await controller.setup(
        repoUrl: remoteUrl,
        branch: 'main',
        token: '',
        password: _password,
        pin: '1234',
      );
      await controller.createNote('Заметка');
      final ok = await controller.wipeAllData();
      expect(ok, isTrue);
      expect(controller.phase, AppPhase.setup);
      expect(controller.setupWarning, contains('системное хранилище'));
      expect(controller.setupWarning, contains('gnome-keyring'));
      expect(
        await Directory('${controller.service.appDataDir.path}/state').exists(),
        isFalse,
      );
    },
  );

  test('checkRemote sets pull prompt and conflict snapshot', () async {
    final a = await makeController('a');
    await a.setup(
      repoUrl: remoteUrl,
      branch: 'main',
      token: '',
      password: _password,
      pin: '1111',
    );
    await a.createNote('A');
    expect(await a.commitAndPush(), isTrue);

    final b = await makeController('b');
    await b.setup(
      repoUrl: remoteUrl,
      branch: 'main',
      token: '',
      password: _password,
      pin: '2222',
    );
    await b.createNote('B');
    expect(await b.commitAndPush(), isTrue);

    await a.checkRemote();
    expect(a.showPullPrompt, isTrue);
    expect(a.remoteSnapshot!.canPullCleanly, isTrue);
    expect(await a.pull(), isTrue);
    expect(a.workspace.orderedNotes, contains('B.txt'));
    expect(a.showPullPrompt, isFalse);

    await a.checkRemote();
    expect(a.lastInfo, 'Изменений в облаке нет');

    // Dirty local + remote change → conflict snapshot.
    await a.saveNote('A.txt', 'local edit');
    await a.markLocalDirtyForTest();
    await b.createNote('B2');
    expect(await b.commitAndPush(), isTrue);
    await a.checkRemote();
    expect(a.conflictSnapshot, isNotNull);
    expect(a.conflictSnapshot!.needsConflict, isTrue);
  });
}

extension on AppController {
  Future<void> markLocalDirtyForTest() => service.markLocalDirty();
}
