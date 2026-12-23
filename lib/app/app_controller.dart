import 'dart:io';

import 'package:flutter/foundation.dart';

import '../core/app/notes_service.dart';
import '../core/archive/archive_tool_service.dart';
import '../core/archive/archive_errors.dart';
import '../core/books/book_models.dart';
import '../core/books/book_parser.dart';
import '../core/state/book_meta.dart';
import '../core/editor/draft_store.dart';
import '../core/security/pin_service.dart';
import '../core/security/secret_vault.dart';
import '../core/settings/local_settings.dart';
import '../core/state/workspace.dart';
import '../core/sync/git_client.dart';
import '../core/sync/git_models.dart';

enum AppPhase { loading, setup, locked, unlocked }

class AppController extends ChangeNotifier {
  AppController({
    required this.service,
    required this.pinService,
    required this.drafts,
  });

  final NotesService service;
  final PinService pinService;
  final DraftStore drafts;

  AppPhase _phase = AppPhase.loading;
  bool _busy = false;
  bool _fallbackRequired = false;
  String? _lastError;
  String? _lastInfo;
  String? _setupWarning;
  String? _lastBackupPath;
  SyncSnapshot? _remoteSnapshot;
  SyncSnapshot? _conflictSnapshot;
  bool _showPullPrompt = false;

  AppPhase get phase => _phase;
  bool get busy => _busy;
  bool get fallbackRequired => _fallbackRequired;
  String? get lastError => _lastError;
  String? get lastInfo => _lastInfo;
  String? get setupWarning => _setupWarning;
  String? get lastBackupPath => _lastBackupPath;
  SyncSnapshot? get remoteSnapshot => _remoteSnapshot;
  SyncSnapshot? get conflictSnapshot => _conflictSnapshot;
  bool get showPullPrompt => _showPullPrompt;
  ArchiveToolService get archiveTool => service.archiveTool;
  String gitErrorMessage(GitException error) => _gitErrorText(error);

  String archiveErrorMessage(ArchiveException error) =>
      _archiveErrorText(error);
  LocalSettings get settings => service.settings;
  NotesWorkspace get workspace => service.workspace;

  Future<void> bootstrap() async {
    if (_phase != AppPhase.loading) {
      return;
    }
    _phase = service.isInitialized ? AppPhase.locked : AppPhase.setup;
    _fallbackRequired =
        service.isInitialized && !service.settings.secretsPersisted;
    notifyListeners();
  }

  void dismissPullPrompt() {
    _showPullPrompt = false;
    notifyListeners();
  }

  void clearSetupWarning() {
    _setupWarning = null;
    notifyListeners();
  }

  void clearMessages() {
    _lastError = null;
    _lastInfo = null;
    notifyListeners();
  }

  Future<bool> setup({
    required String repoUrl,
    required String branch,
    required String token,
    required String password,
    required String pin,
  }) async {
    _busy = true;
    _lastError = null;
    _setupWarning = null;
    notifyListeners();
    try {
      final outcome = await service.initialize(
        repoUrl: repoUrl,
        branch: branch,
        token: token,
        archivePassword: password,
        pin: pin,
      );
      _fallbackRequired = !outcome.secretsPersisted;
      _setupWarning = outcome.warning;
      _phase = AppPhase.unlocked;
      _scheduleDraftCleanup();
      return true;
    } on NotesServiceException catch (error) {
      _lastError = error.message;
      return false;
    } on ArchiveException catch (error) {
      _lastError = _archiveErrorText(error);
      return false;
    } on GitException catch (error) {
      _lastError = _gitErrorText(error);
      return false;
    } catch (error) {
      _lastError = 'Ошибка инициализации: $error';
      return false;
    } finally {
      _busy = false;
      notifyListeners();
      if (_phase == AppPhase.unlocked) {
        await checkRemote(silent: true);
      }
    }
  }

  Future<bool> unlock({
    required String pin,
    String? archivePassword,
    String? gitToken,
  }) async {
    _busy = true;
    _lastError = null;
    notifyListeners();
    try {
      VaultSecrets? vaultSecrets;
      if (service.settings.secretsPersisted) {
        try {
          vaultSecrets = await service.vault.read();
        } on SecretStoreUnavailable {
          vaultSecrets = null;
        }
        if (vaultSecrets == null) {
          _fallbackRequired = true;
        }
      } else {
        _fallbackRequired = true;
      }

      final key = service.settings.pinUsesKey ? vaultSecrets?.pinKey : null;
      if (service.settings.pinUsesKey && key == null) {
        _lastError =
            'Системное хранилище секретов недоступно, а PIN привязан к нему. '
            'Переустановите доступ или восстановите приложение заново.';
        return false;
      }

      final check = await pinService.verifyPin(pin, keyBase64: key);
      switch (check.status) {
        case PinCheckStatus.ok:
          break;
        case PinCheckStatus.locked:
          final seconds = check.remainingLockout?.inSeconds ?? 1;
          _lastError = 'Слишком много попыток. Повторите через $seconds с.';
          return false;
        case PinCheckStatus.wrong:
          _lastError = 'Неверный PIN.';
          return false;
        case PinCheckStatus.invalidFormat:
          _lastError = 'PIN должен состоять из 4 цифр.';
          return false;
      }

      final password = vaultSecrets?.archivePassword ?? archivePassword ?? '';
      final token = vaultSecrets?.gitToken ?? gitToken ?? '';
      if (password.isEmpty) {
        _fallbackRequired = true;
        _lastError = 'Введите пароль архива, чтобы продолжить.';
        return false;
      }

      await service.openSession(archivePassword: password, gitToken: token);
      if (vaultSecrets != null) {
        service.setSessionSecrets(vaultSecrets);
      }
      _phase = AppPhase.unlocked;
      _scheduleDraftCleanup();
      return true;
    } on ArchiveException catch (error) {
      _lastError = _archiveErrorText(error);
      return false;
    } on GitException catch (error) {
      _lastError = _gitErrorText(error);
      return false;
    } on NotesServiceException catch (error) {
      _lastError = error.message;
      return false;
    } catch (error) {
      _lastError = 'Не удалось разблокировать приложение: $error';
      return false;
    } finally {
      _busy = false;
      notifyListeners();
      if (_phase == AppPhase.unlocked) {
        await checkRemote(silent: true);
      }
    }
  }

  void lock() {
    service.closeSession();
    _phase = AppPhase.locked;
    _remoteSnapshot = null;
    _conflictSnapshot = null;
    _showPullPrompt = false;
    _lastError = null;
    notifyListeners();
  }

  void resetAfterLock() {
    lock();
  }

  Future<void> _scheduleDraftCleanup() async {
    // Draft store lives in appData; no async work needed here.
    await service.markLocalDirty(dirty: service.settings.localDirty);
  }

  Future<bool> wipeAllData() async {
    _busy = true;
    _lastError = null;
    _lastInfo = null;
    notifyListeners();
    try {
      final warning = await service.wipeLocalData();
      _phase = AppPhase.setup;
      _fallbackRequired = false;
      _remoteSnapshot = null;
      _conflictSnapshot = null;
      _showPullPrompt = false;
      _setupWarning = warning;
      _lastInfo = warning == null
          ? 'Все локальные данные удалены с устройства.'
          : 'Локальные данные удалены. $warning';
      return true;
    } catch (error) {
      _lastError = 'Не удалось стереть данные: $error';
      return false;
    } finally {
      _busy = false;
      notifyListeners();
    }
  }

  // --- Workspace mutations -------------------------------------------------

  List<BookMeta> get books => workspace.books;

  Future<BookMeta> importBook(File source) async {
    final fileName = source.path.split(Platform.pathSeparator).last;
    if (!BookParser.isSupportedName(fileName)) {
      throw const BookParseException(
        'Поддерживаются книги FB2, FB2.ZIP и EPUB.',
      );
    }
    final bytes = await source.readAsBytes();
    final parsed = BookParser.parse(bytes, fileName: fileName);
    final meta = await workspace.addBook(
      source: source,
      ext: parsed.ext,
      format: parsed.format,
      title: parsed.title,
      author: parsed.author,
      displayName: fileName,
      coverBytes: parsed.coverBytes,
      coverExt: parsed.coverExt,
    );
    await service.markLocalDirty();
    notifyListeners();
    return meta;
  }

  Future<void> removeBook(String id) async {
    await workspace.removeBook(id);
    await service.markLocalDirty();
    notifyListeners();
  }

  Future<void> saveBookProgress(String id, BookProgress progress) async {
    await workspace.saveBookProgress(id, progress);
    await service.markLocalDirty();
    notifyListeners();
  }

  Future<void> resetBookProgress(String id) async {
    await workspace.resetBookProgress(id);
    await service.markLocalDirty();
    notifyListeners();
  }

  Future<void> createNote(
    String title, {
    String content = '',
    String folder = '',
  }) async {
    await workspace.createNote(title, content: content, folder: folder);
    await service.markLocalDirty();
    notifyListeners();
  }

  Future<void> createFolder(String path) async {
    await workspace.createFolder(path);
    await service.markLocalDirty();
    notifyListeners();
  }

  Future<void> renameFolder(String path, String newName) async {
    await workspace.renameFolder(path, newName);
    await service.markLocalDirty();
    notifyListeners();
  }

  Future<void> deleteFolder(String path) async {
    await workspace.deleteFolder(path);
    await service.markLocalDirty();
    notifyListeners();
  }

  Future<void> moveNote(String notePath, String targetFolder) async {
    await workspace.moveNote(notePath, targetFolder);
    await service.markLocalDirty();
    notifyListeners();
  }

  Future<void> saveNote(String name, String content) async {
    await workspace.saveNote(name, content);
    await drafts.deleteDraft(name);
    await service.markLocalDirty();
    notifyListeners();
  }

  Future<void> renameNote(String oldName, String newTitle) async {
    await workspace.renameNote(oldName, newTitle);
    await service.markLocalDirty();
    notifyListeners();
  }

  Future<void> deleteNote(String name) async {
    await workspace.deleteNote(name);
    await drafts.deleteDraft(name);
    await service.markLocalDirty();
    notifyListeners();
  }

  Future<void> reorderNotes(List<String> order) async {
    await workspace.reorderNotes(order);
    await service.markLocalDirty();
    notifyListeners();
  }

  Future<void> reorderFolders(List<String> order) async {
    await workspace.reorderFolders(order);
    await service.markLocalDirty();
    notifyListeners();
  }

  Future<void> reorderItems(List<String> order) async {
    await workspace.reorderItems(order);
    await service.markLocalDirty();
    notifyListeners();
  }

  Future<void> addAttachment({
    required String note,
    required File source,
    String? displayName,
  }) async {
    await workspace.addAttachment(
      note: note,
      source: source,
      displayName: displayName,
    );
    await service.markLocalDirty();
    notifyListeners();
  }

  Future<void> removeAttachment(String id) async {
    await workspace.removeAttachment(id);
    await service.markLocalDirty();
    notifyListeners();
  }

  Future<File> exportAttachment({
    required String id,
    required Directory destinationDir,
    String? desiredName,
    bool overwrite = false,
  }) {
    return workspace.exportAttachment(
      id: id,
      destinationDir: destinationDir,
      desiredName: desiredName,
      overwrite: overwrite,
    );
  }

  // --- Drafts --------------------------------------------------------------

  Future<Draft?> pendingDraft(String noteName, String savedContent) async {
    return drafts.loadPendingDraft(
      noteName: noteName,
      savedContent: savedContent,
    );
  }

  Future<void> saveDraft({
    required String noteName,
    required String content,
    required String savedContent,
  }) async {
    if (content == savedContent) {
      await drafts.deleteDraft(noteName);
      return;
    }
    await drafts.saveDraft(
      noteName: noteName,
      content: content,
      savedContent: savedContent,
    );
    await service.markLocalDirty();
  }

  Future<void> discardDraft(String noteName) async {
    await drafts.deleteDraft(noteName);
  }

  // --- Sync ----------------------------------------------------------------

  Future<List<GitCommit>> fetchRemoteCommits({int limit = 50}) {
    return service.remoteCommits(limit: limit);
  }

  Future<void> checkRemote({bool silent = false}) async {
    if (!service.hasSession) {
      return;
    }
    if (!silent) {
      _lastError = null;
      _lastInfo = null;
      notifyListeners();
    }
    try {
      final snapshot = await service.checkRemote();
      _remoteSnapshot = snapshot;
      _conflictSnapshot = snapshot.needsConflict ? snapshot : null;
      _showPullPrompt = snapshot.canPullCleanly;
      if (!silent) {
        _lastError = null;
        if (!snapshot.needsConflict && !snapshot.canPullCleanly) {
          _lastInfo = 'Изменений в облаке нет';
        }
      }
    } on GitException catch (error) {
      if (!silent) {
        _lastError = _gitErrorText(error);
      }
    } catch (error) {
      if (!silent) {
        _lastError = 'Не удалось проверить изменения в облаке: $error';
      }
    } finally {
      notifyListeners();
    }
  }

  Future<bool> commitAndPush() async {
    _busy = true;
    _lastError = null;
    notifyListeners();
    try {
      await service.commitAndPush();
      _conflictSnapshot = null;
      _showPullPrompt = false;
      _remoteSnapshot = await service.checkRemote();
      _lastInfo = 'Состояние зафиксировано и отправлено в Git.';
      return true;
    } on NotesServiceException catch (error) {
      if (error.snapshot != null) {
        _remoteSnapshot = error.snapshot;
        _conflictSnapshot = error.snapshot!.needsConflict
            ? error.snapshot
            : _conflictSnapshot;
      }
      _lastError = error.message;
      return false;
    } on GitException catch (error) {
      _lastError = _gitErrorText(error);
      return false;
    } on ArchiveException catch (error) {
      _lastError = _archiveErrorText(error);
      return false;
    } catch (error) {
      _lastError = 'Не удалось зафиксировать состояние: $error';
      return false;
    } finally {
      _busy = false;
      notifyListeners();
    }
  }

  Future<bool> pull() async {
    _busy = true;
    _lastError = null;
    notifyListeners();
    try {
      await service.pullClean();
      _conflictSnapshot = null;
      _showPullPrompt = false;
      _remoteSnapshot = await service.checkRemote();
      _lastInfo = 'Состояние стянуто из облака.';
      return true;
    } on NotesServiceException catch (error) {
      if (error.snapshot != null) {
        _remoteSnapshot = error.snapshot;
        _conflictSnapshot = error.snapshot!.needsConflict
            ? error.snapshot
            : _conflictSnapshot;
      }
      _lastError = error.message;
      return false;
    } on GitException catch (error) {
      _lastError = _gitErrorText(error);
      return false;
    } on ArchiveException catch (error) {
      _lastError = _archiveErrorText(error);
      return false;
    } catch (error) {
      _lastError = 'Не удалось стянуть состояние: $error';
      return false;
    } finally {
      _busy = false;
      notifyListeners();
    }
  }

  Future<bool> takeCloud() async {
    _busy = true;
    _lastError = null;
    notifyListeners();
    try {
      await service.takeCloud();
      _conflictSnapshot = null;
      _showPullPrompt = false;
      _remoteSnapshot = await service.checkRemote();
      _lastInfo = 'Взята версия из облака.';
      return true;
    } on NotesServiceException catch (error) {
      _lastError = error.message;
      return false;
    } on ArchiveException catch (error) {
      _lastError = _archiveErrorText(error);
      return false;
    } on GitException catch (error) {
      _lastError = _gitErrorText(error);
      return false;
    } catch (error) {
      _lastError = 'Не удалось взять версию из облака: $error';
      return false;
    } finally {
      _busy = false;
      notifyListeners();
    }
  }

  Future<bool> makeMineMain() async {
    _busy = true;
    _lastError = null;
    notifyListeners();
    try {
      await service.makeMineMain();
      _conflictSnapshot = null;
      _showPullPrompt = false;
      _remoteSnapshot = await service.checkRemote();
      _lastInfo = 'Локальное состояние сделано главным.';
      return true;
    } on NotesServiceException catch (error) {
      if (error.snapshot != null) {
        _remoteSnapshot = error.snapshot;
        _conflictSnapshot = error.snapshot!.needsConflict
            ? error.snapshot
            : _conflictSnapshot;
      }
      _lastError = error.message;
      return false;
    } on GitException catch (error) {
      _lastError = _gitErrorText(error);
      return false;
    } on ArchiveException catch (error) {
      _lastError = _archiveErrorText(error);
      return false;
    } catch (error) {
      _lastError = 'Не удалось сделать локальное состояние главным: $error';
      return false;
    } finally {
      _busy = false;
      notifyListeners();
    }
  }

  Future<File?> prepareBackupArchive() async {
    _busy = true;
    _lastError = null;
    notifyListeners();
    try {
      return await service.buildVerifiedArchiveTemp(prefix: 'backup');
    } on ArchiveException catch (error) {
      _lastError = _archiveErrorText(error);
      return null;
    } catch (error) {
      _lastError = 'Не удалось собрать архив для бэкапа: $error';
      return null;
    } finally {
      _busy = false;
      notifyListeners();
    }
  }

  Future<void> markBackupSaved() async {
    await service.markBackupCompleted();
    _lastInfo = 'Бэкап сохранён.';
    notifyListeners();
  }

  Future<File?> saveBackupToDirectory(
    Directory destinationDir, {
    String? fileName,
  }) async {
    _busy = true;
    _lastError = null;
    notifyListeners();
    try {
      final file = await service.saveBackup(
        destinationDir: destinationDir,
        fileName: fileName,
      );
      _lastBackupPath = file.path;
      _lastInfo = 'Бэкап сохранён: ${file.path}';
      return file;
    } on ArchiveException catch (error) {
      _lastError = _archiveErrorText(error);
      return null;
    } catch (error) {
      _lastError = 'Не удалось сохранить бэкап: $error';
      return null;
    } finally {
      _busy = false;
      notifyListeners();
    }
  }

  Future<bool> switchBranch(String newBranch) async {
    _busy = true;
    _lastError = null;
    notifyListeners();
    try {
      await service.switchBranch(newBranch: newBranch);
      _remoteSnapshot = await service.checkRemote();
      _conflictSnapshot = null;
      _showPullPrompt = false;
      _lastInfo = 'Ветка изменена на $newBranch.';
      return true;
    } on NotesServiceException catch (error) {
      _lastError = error.message;
      return false;
    } on GitException catch (error) {
      _lastError = _gitErrorText(error);
      return false;
    } on ArchiveException catch (error) {
      _lastError = _archiveErrorText(error);
      return false;
    } catch (error) {
      _lastError = 'Не удалось сменить ветку: $error';
      return false;
    } finally {
      _busy = false;
      notifyListeners();
    }
  }

  Future<bool> trimHistory() async {
    _busy = true;
    _lastError = null;
    notifyListeners();
    try {
      await service.trimHistory();
      _remoteSnapshot = await service.checkRemote();
      _conflictSnapshot = null;
      _lastInfo = 'История Git скомпактирована.';
      return true;
    } on NotesServiceException catch (error) {
      _lastError = error.message;
      return false;
    } on GitException catch (error) {
      _lastError = _gitErrorText(error);
      return false;
    } catch (error) {
      _lastError = 'Не удалось скомпактировать историю: $error';
      return false;
    } finally {
      _busy = false;
      notifyListeners();
    }
  }

  String _archiveErrorText(ArchiveException error) {
    switch (error.code) {
      case ArchiveErrorCode.wrongPasswordOrCorrupt:
        return 'Неверный пароль архива или архив повреждён.';
      case ArchiveErrorCode.headersNotEncrypted:
        return 'Заголовки архива не зашифрованы.';
      case ArchiveErrorCode.dataNotEncrypted:
        return 'Данные архива не зашифрованы AES-256.';
      case ArchiveErrorCode.archiveNotFound:
        return 'Архив не найден.';
      case ArchiveErrorCode.sevenZipNotFound:
        return 'Не найден 7z. Установите 7-Zip или задайте NOTES_7Z_PATH.';
      case ArchiveErrorCode.invalidPassword:
        return 'Некорректный пароль архива.';
      case ArchiveErrorCode.unsafeArchivePath:
        return 'Архив содержит недопустимые пути.';
      case ArchiveErrorCode.processFailed:
      case ArchiveErrorCode.invalidArchive:
      case ArchiveErrorCode.ioFailure:
        return 'Ошибка работы с архивом: ${error.message}';
    }
  }

  String _gitErrorText(GitException error) {
    switch (error.code) {
      case GitErrorCode.authFailed:
        return 'Git отклонил авторизацию. Проверьте PAT.';
      case GitErrorCode.network:
        return 'Нет связи с Git-репозиторием.';
      case GitErrorCode.nonFastForward:
        return 'Ветка в облаке изменилась. Обновите состояние.';
      case GitErrorCode.invalidBranch:
        return error.message;
      case GitErrorCode.branchMissing:
        return error.message;
      case GitErrorCode.notSynced:
      case GitErrorCode.dirtyWorkingTree:
        return error.message;
      case GitErrorCode.gitNotFound:
        return 'Не найден git. Установите Git.';
      case GitErrorCode.timeout:
        return 'Операция Git заняла слишком много времени.';
      case GitErrorCode.notARepository:
      case GitErrorCode.commandFailed:
        return 'Ошибка Git: ${error.message}';
    }
  }

  Future<void> setReaderFontSize(double value) async {
    settings.readerFontSize = value.clamp(12, 36).toDouble();
    await service.settingsStore.save();
    notifyListeners();
  }

  Future<void> setReaderTheme(String value) async {
    if (!const {'day', 'sepia', 'night'}.contains(value)) return;
    settings.readerTheme = value;
    await service.settingsStore.save();
    notifyListeners();
  }

  Future<void> setShowLineNumbers(bool value) async {
    settings.showLineNumbers = value;
    await service.settingsStore.save();
    notifyListeners();
  }

  Future<void> setAlternateLineBackgrounds(bool value) async {
    settings.alternateLineBackgrounds = value;
    await service.settingsStore.save();
    notifyListeners();
  }

  Future<void> updatePin({required String newPin, String? keyBase64}) async {
    await pinService.setPin(newPin, keyBase64: keyBase64);
    notifyListeners();
  }
}
