import 'dart:io';

import '../archive/archive_errors.dart';
import '../archive/archive_layout.dart';
import '../archive/archive_models.dart';
import '../archive/android_seven_zip.dart';
import '../archive/archive_service.dart';
import '../archive/seven_zip.dart';
import '../archive/seven_zip_locator.dart';
import '../security/pin_service.dart';
import '../security/secret_vault.dart';
import '../settings/local_settings.dart';
import '../state/atomic_file.dart';
import '../state/workspace.dart';
import '../sync/android_jgit_client.dart';
import '../sync/git_client.dart';
import '../sync/git_operations.dart';
import '../sync/git_models.dart';

enum NotesServiceErrorCode {
  notInitialized,
  noSession,
  invalidInput,
  conflict,
  pullRequired,
  notSynced,
  missingArchive,
  ioFailure,
}

class NotesServiceException implements Exception {
  const NotesServiceException(
    this.code,
    this.message, {
    this.snapshot,
    this.cause,
  });

  final NotesServiceErrorCode code;
  final String message;
  final SyncSnapshot? snapshot;
  final Object? cause;

  @override
  String toString() => 'NotesServiceException(${code.name}): $message';
}

class InitOutcome {
  const InitOutcome({required this.secretsPersisted, this.warning});

  final bool secretsPersisted;
  final String? warning;
}

/// Application service that combines local workspace, encrypted archive and Git.
class NotesService {
  NotesService({
    required this.appDataDir,
    required this.settingsStore,
    required this.git,
    required this.archiveService,
    required this.vault,
    DateTime Function()? clock,
  }) : _clock = clock ?? DateTime.now;

  final Directory appDataDir;
  final LocalSettingsStore settingsStore;
  final GitOperations git;
  final ArchiveService archiveService;
  final SecretVault vault;
  final DateTime Function() _clock;

  NotesWorkspace? _workspace;
  VaultSecrets? _sessionSecrets;

  static Future<NotesService> open({
    required Directory appDataDir,
    GitOperations? git,
    ArchiveService? archiveService,
    SecretVault? vault,
    DateTime Function()? clock,
  }) async {
    await appDataDir.create(recursive: true);
    _hardenDirectoryPermissions(appDataDir);
    final settingsStore = await LocalSettingsStore.open(appDataDir);
    // Decrypted staging leftovers must never survive a crash/restart.
    final staleTmp = Directory('${appDataDir.path}/tmp');
    if (await staleTmp.exists()) {
      await staleTmp.delete(recursive: true);
    }
    final gitClient =
        git ?? (Platform.isAndroid ? AndroidJGitClient() : GitClient());
    final archive =
        archiveService ??
        ArchiveService(
          Platform.isAndroid
              ? AndroidSevenZipService()
              : SevenZipService(
                  executable: SevenZipLocator.forCurrentProcess().locate(),
                ),
        );
    return NotesService(
      appDataDir: appDataDir,
      settingsStore: settingsStore,
      git: gitClient,
      archiveService: archive,
      vault: vault ?? SecureStorageVault(),
      clock: clock,
    );
  }

  LocalSettings get settings => settingsStore.settings;
  Directory get repoDir => Directory('${appDataDir.path}/repo');
  Directory get stateDir => Directory('${appDataDir.path}/state');
  Directory get draftsDir => Directory('${appDataDir.path}/drafts');
  Directory get tmpDir => Directory('${appDataDir.path}/tmp');
  Directory get savedDir => Directory('${appDataDir.path}/saved');
  File get repoArchiveFile =>
      File('${repoDir.path}/${ArchiveLayout.defaultArchiveName}');

  NotesWorkspace get workspace {
    final ws = _workspace;
    if (ws == null) {
      throw const NotesServiceException(
        NotesServiceErrorCode.noSession,
        'Локальное состояние ещё не загружено.',
      );
    }
    return ws;
  }

  bool get isInitialized => settings.initialized;
  bool get hasSession => _workspace != null && _sessionSecrets != null;

  GitAuth? get _auth {
    final token = _sessionSecrets?.gitToken ?? '';
    return token.isEmpty ? null : GitAuth(token: token);
  }

  Future<InitOutcome> initialize({
    required String repoUrl,
    required String branch,
    required String token,
    required String archivePassword,
    required String pin,
  }) async {
    final trimmedUrl = repoUrl.trim();
    final trimmedBranch = branch.trim().isEmpty
        ? GitClient.defaultBranch
        : branch.trim();
    if (trimmedUrl.isEmpty) {
      throw const NotesServiceException(
        NotesServiceErrorCode.invalidInput,
        'Укажите URL Git-репозитория.',
      );
    }
    if (archivePassword.isEmpty) {
      throw const NotesServiceException(
        NotesServiceErrorCode.invalidInput,
        'Пароль архива не может быть пустым.',
      );
    }
    if (!PinService.isValidPinFormat(pin)) {
      throw const NotesServiceException(
        NotesServiceErrorCode.invalidInput,
        'PIN должен состоять из 4 цифр.',
      );
    }
    await git.validateBranchName(trimmedBranch);

    final pinKey = PinService.generateKey();
    final secrets = VaultSecrets(
      archivePassword: archivePassword,
      gitToken: token,
      pinKey: pinKey,
    );
    final auth = token.isEmpty ? null : GitAuth(token: token);

    await git.initLocalRepository(
      repoDir: repoDir,
      remoteUrl: trimmedUrl,
      branch: trimmedBranch,
      auth: auth,
    );

    if (await repoArchiveFile.exists()) {
      await _extractRepoArchiveToState(archivePassword);
    } else {
      await tmpDir.create(recursive: true);
      if (await stateDir.exists()) {
        await stateDir.delete(recursive: true);
      }
      final workspace = await NotesWorkspace.createEmpty(stateDir);
      final tempArchive = File(
        '${tmpDir.path}/init-${_clock().microsecondsSinceEpoch}.7z',
      );
      try {
        await workspace.saveToArchive(
          archiveService,
          tempArchive,
          archivePassword,
        );
        await git.commitFile(
          repoDir: repoDir,
          source: tempArchive,
          relativePath: ArchiveLayout.defaultArchiveName,
          message: 'Initial notes',
        );
        await git.push(repoDir: repoDir, branch: trimmedBranch, auth: auth);
      } finally {
        if (await tempArchive.exists()) {
          await tempArchive.delete();
        }
      }
      _workspace = workspace;
    }

    _workspace ??= await NotesWorkspace.load(stateDir);
    _sessionSecrets = secrets;

    var vaultAvailable = await vault.isAvailable();
    String? warning;
    if (vaultAvailable) {
      try {
        await vault.write(secrets);
      } on SecretStoreUnavailable catch (error) {
        vaultAvailable = false;
        warning = '${error.reason}\n${error.hint}';
      }
    } else {
      warning =
          'Системное хранилище секретов недоступно. Пароль и PAT не будут '
          'сохранены; их придётся вводить при каждом запуске.\n'
          '${SecretStoreVaultHint.text}';
    }

    await PinService(
      settingsStore: settingsStore,
      clock: _clock,
    ).setPin(pin, keyBase64: vaultAvailable ? pinKey : null);

    settings
      ..initialized = true
      ..repoUrl = trimmedUrl
      ..branch = trimmedBranch
      ..localDirty = false
      ..secretsPersisted = vaultAvailable
      ..lastSyncAt = _clock().toUtc();
    await settingsStore.save();

    return InitOutcome(secretsPersisted: vaultAvailable, warning: warning);
  }

  /// Loads the local session after PIN verification.
  ///
  /// In fallback mode (no OS keychain) [archivePassword] and [gitToken] are
  /// supplied by the user for the current session and are kept in memory only.
  Future<NotesWorkspace> openSession({
    required String archivePassword,
    required String gitToken,
  }) async {
    if (!settings.initialized) {
      throw const NotesServiceException(
        NotesServiceErrorCode.notInitialized,
        'Приложение ещё не инициализировано.',
      );
    }
    final existingSecrets = _sessionSecrets;
    final pinKey = existingSecrets?.pinKey ?? PinService.generateKey();
    _sessionSecrets = VaultSecrets(
      archivePassword: archivePassword,
      gitToken: gitToken,
      pinKey: pinKey,
    );
    final auth = gitToken.isEmpty ? null : GitAuth(token: gitToken);

    if (!await Directory('${repoDir.path}/.git').exists()) {
      await git.initLocalRepository(
        repoDir: repoDir,
        remoteUrl: settings.repoUrl,
        branch: settings.branch,
        auth: auth,
      );
    }

    final hasLocalState =
        await Directory(stateDir.path).exists() &&
        await File('${stateDir.path}/${ArchiveLayout.configFileName}').exists();
    if (!hasLocalState) {
      if (!await repoArchiveFile.exists()) {
        await git.fetch(branch: settings.branch, auth: auth, repoDir: repoDir);
      }
      if (!await repoArchiveFile.exists()) {
        await git.resetToRemote(
          repoDir: repoDir,
          branch: settings.branch,
          auth: auth,
        );
      }
      if (!await repoArchiveFile.exists()) {
        throw const NotesServiceException(
          NotesServiceErrorCode.missingArchive,
          'В репозитории нет файла ${ArchiveLayout.defaultArchiveName}.',
        );
      }
      await _extractRepoArchiveToState(archivePassword);
    } else {
      _workspace = await NotesWorkspace.load(stateDir);
    }
    return _workspace!;
  }

  void closeSession() {
    _workspace = null;
    _sessionSecrets = null;
  }

  void setSessionSecrets(VaultSecrets secrets) {
    _sessionSecrets = secrets;
  }

  VaultSecrets? get sessionSecrets => _sessionSecrets;

  Future<void> markLocalDirty({bool dirty = true}) async {
    if (settings.localDirty == dirty) {
      return;
    }
    settings.localDirty = dirty;
    await settingsStore.save();
  }

  Future<SyncSnapshot> checkRemote() async {
    _requireSession();
    return git.fetchAndInspect(
      repoDir: repoDir,
      branch: settings.branch,
      auth: _auth,
      localStateChanges: settings.localDirty,
    );
  }

  Future<NotesWorkspace> pullClean() async {
    _requireSession();
    final snapshot = await checkRemote();
    if (snapshot.needsConflict ||
        snapshot.relation == SyncRelation.localAhead) {
      throw NotesServiceException(
        NotesServiceErrorCode.conflict,
        'Есть локальные изменения или расхождение историй. Выберите действие в экране конфликта.',
        snapshot: snapshot,
      );
    }
    if (!snapshot.canPullCleanly && !snapshot.isUpToDate) {
      throw NotesServiceException(
        NotesServiceErrorCode.conflict,
        'Невозможно безопасно стянуть состояние.',
        snapshot: snapshot,
      );
    }
    await git.resetToRemote(
      repoDir: repoDir,
      branch: settings.branch,
      auth: _auth,
    );
    await _extractRepoArchiveToState(_requireSecrets().archivePassword);
    settings
      ..localDirty = false
      ..lastSyncAt = _clock().toUtc();
    await settingsStore.save();
    await _clearDrafts();
    return workspace;
  }

  Future<void> commitAndPush({String? message}) async {
    _requireSession();
    final snapshot = await checkRemote();
    if (snapshot.needsConflict) {
      throw NotesServiceException(
        NotesServiceErrorCode.conflict,
        'Обнаружено расхождение с удалённым репозиторием.',
        snapshot: snapshot,
      );
    }
    if (snapshot.relation == SyncRelation.remoteAhead) {
      throw NotesServiceException(
        NotesServiceErrorCode.pullRequired,
        'В облаке есть изменения. Сначала стяните их.',
        snapshot: snapshot,
      );
    }

    final password = _requireSecrets().archivePassword;
    await tmpDir.create(recursive: true);
    final tempArchive = File(
      '${tmpDir.path}/state-${_clock().microsecondsSinceEpoch}.7z',
    );
    try {
      await workspace.saveToArchive(archiveService, tempArchive, password);
      final committed = await git.commitFile(
        repoDir: repoDir,
        source: tempArchive,
        relativePath: ArchiveLayout.defaultArchiveName,
        message: message ?? 'Update notes',
      );
      if (committed || snapshot.relation == SyncRelation.localAhead) {
        try {
          await git.push(
            repoDir: repoDir,
            branch: settings.branch,
            auth: _auth,
          );
        } on GitException catch (error) {
          if (error.code == GitErrorCode.nonFastForward) {
            final latest = await checkRemote();
            throw NotesServiceException(
              NotesServiceErrorCode.conflict,
              'Ветка в облаке изменилась во время отправки.',
              snapshot: latest,
              cause: error,
            );
          }
          rethrow;
        }
      }
    } finally {
      if (await tempArchive.exists()) {
        await tempArchive.delete();
      }
    }
    settings
      ..localDirty = false
      ..lastSyncAt = _clock().toUtc();
    await settingsStore.save();
    await _clearDrafts();
  }

  Future<File> buildVerifiedArchiveTemp({String prefix = 'backup'}) async {
    _requireSession();
    final password = _requireSecrets().archivePassword;
    await tmpDir.create(recursive: true);
    final file = File(
      '${tmpDir.path}/$prefix-${_clock().microsecondsSinceEpoch}.7z',
    );
    await workspace.saveToArchive(archiveService, file, password);
    return file;
  }

  Future<void> markBackupCompleted() async {
    settings.lastBackupAt = _clock().toUtc();
    await settingsStore.save();
  }

  Future<File> saveBackup({
    required Directory destinationDir,
    String? fileName,
  }) async {
    _requireSession();
    final password = _requireSecrets().archivePassword;
    await tmpDir.create(recursive: true);
    final tempArchive = File(
      '${tmpDir.path}/backup-${_clock().microsecondsSinceEpoch}.7z',
    );
    try {
      await workspace.saveToArchive(archiveService, tempArchive, password);
      await destinationDir.create(recursive: true);
      final name = (fileName == null || fileName.trim().isEmpty)
          ? ArchiveLayout.defaultArchiveName
          : fileName.trim();
      final target = File('${destinationDir.path}/$name');
      await AtomicFile.copy(tempArchive, target);
      settings.lastBackupAt = _clock().toUtc();
      await settingsStore.save();
      return target;
    } finally {
      if (await tempArchive.exists()) {
        await tempArchive.delete();
      }
    }
  }

  Future<File> saveCurrentStateCopy() async {
    _requireSession();
    await savedDir.create(recursive: true);
    final now = _clock();
    String two(int value) => value.toString().padLeft(2, '0');
    final base =
        'state-${now.year}-${two(now.month)}-${two(now.day)}-${two(now.hour)}${two(now.minute)}';
    var name = '$base.7z';
    var target = File('${savedDir.path}/$name');
    var counter = 1;
    while (await target.exists()) {
      name = '$base-$counter.7z';
      target = File('${savedDir.path}/$name');
      counter++;
    }
    await saveBackup(destinationDir: savedDir, fileName: name);
    return target;
  }

  Future<NotesWorkspace> takeCloud({bool saveLocalCopyFirst = false}) async {
    _requireSession();
    if (saveLocalCopyFirst) {
      await saveCurrentStateCopy();
    }
    await git.resetToRemote(
      repoDir: repoDir,
      branch: settings.branch,
      auth: _auth,
    );
    await _extractRepoArchiveToState(_requireSecrets().archivePassword);
    settings
      ..localDirty = false
      ..lastSyncAt = _clock().toUtc();
    await settingsStore.save();
    await _clearDrafts();
    return workspace;
  }

  Future<void> makeMineMain({bool saveLocalCopyFirst = false}) async {
    _requireSession();
    if (saveLocalCopyFirst) {
      await saveCurrentStateCopy();
    }
    final password = _requireSecrets().archivePassword;
    final snapshot = await checkRemote();
    await tmpDir.create(recursive: true);
    final tempArchive = File(
      '${tmpDir.path}/mine-${_clock().microsecondsSinceEpoch}.7z',
    );
    try {
      await workspace.saveToArchive(archiveService, tempArchive, password);
      await git.commitFile(
        repoDir: repoDir,
        source: tempArchive,
        relativePath: ArchiveLayout.defaultArchiveName,
        message: 'Make local state main',
      );
      try {
        if (snapshot.remoteHead == null) {
          await git.push(
            repoDir: repoDir,
            branch: settings.branch,
            auth: _auth,
          );
        } else {
          await git.forcePushWithLease(
            repoDir: repoDir,
            branch: settings.branch,
            expectedRemoteSha: snapshot.remoteHead!,
            auth: _auth,
          );
        }
      } on GitException catch (error) {
        if (error.code == GitErrorCode.nonFastForward) {
          final latest = await checkRemote();
          throw NotesServiceException(
            NotesServiceErrorCode.conflict,
            'Ветка в облаке изменилась. Обновите состояние и повторите.',
            snapshot: latest,
            cause: error,
          );
        }
        rethrow;
      }
    } finally {
      if (await tempArchive.exists()) {
        await tempArchive.delete();
      }
    }
    settings
      ..localDirty = false
      ..lastSyncAt = _clock().toUtc();
    await settingsStore.save();
    await _clearDrafts();
  }

  Future<NotesWorkspace> switchBranch({
    required String newBranch,
    bool saveLocalCopyFirst = false,
  }) async {
    _requireSession();
    final trimmed = newBranch.trim();
    await git.validateBranchName(trimmed);
    if (trimmed == settings.branch) {
      return workspace;
    }
    if (saveLocalCopyFirst) {
      await saveCurrentStateCopy();
    }
    final current = await checkRemote();
    if (!current.isUpToDate || current.hasLocalChanges) {
      throw NotesServiceException(
        NotesServiceErrorCode.notSynced,
        'Сменить ветку можно только при синхронизированном состоянии без локальных изменений.',
        snapshot: current,
      );
    }
    await git.fetch(branch: trimmed, auth: _auth, repoDir: repoDir);
    final remote = await git.remoteHead(trimmed, repoDir: repoDir);
    if (remote == null) {
      throw GitException(
        GitErrorCode.branchMissing,
        'В репозитории нет ветки $trimmed.',
      );
    }
    await git.resetToRemote(repoDir: repoDir, branch: trimmed, auth: _auth);
    settings
      ..branch = trimmed
      ..localDirty = false
      ..lastSyncAt = _clock().toUtc();
    await settingsStore.save();
    await _extractRepoArchiveToState(_requireSecrets().archivePassword);
    return workspace;
  }

  Future<String> trimHistory({bool saveLocalCopyFirst = false}) async {
    _requireSession();
    if (saveLocalCopyFirst) {
      await saveCurrentStateCopy();
    }
    final snapshot = await checkRemote();
    if (!snapshot.isUpToDate || snapshot.hasLocalChanges) {
      throw NotesServiceException(
        NotesServiceErrorCode.notSynced,
        'Компакт истории доступен только при синхронизированном состоянии без локальных изменений.',
        snapshot: snapshot,
      );
    }
    final newCommit = await git.trimHistory(
      repoDir: repoDir,
      branch: settings.branch,
      auth: _auth,
      message: 'Trim history',
    );
    settings.lastSyncAt = _clock().toUtc();
    await settingsStore.save();
    return newCommit;
  }

  /// Erases all local data on this device: workspace, local repo, drafts,
  /// saved copies, settings and secrets from the OS keychain.
  ///
  /// Remote Git data is not touched. Returns a warning when the OS keychain
  /// could not be cleared (local files are still erased).
  Future<String?> wipeLocalData() async {
    closeSession();
    String? warning;
    try {
      await vault.delete();
    } on SecretStoreUnavailable catch (error) {
      warning =
          'Не удалось очистить системное хранилище секретов: ${error.reason}\n${error.hint}';
    } catch (error) {
      warning = 'Не удалось очистить системное хранилище секретов: $error';
    }
    if (await appDataDir.exists()) {
      await appDataDir.delete(recursive: true);
    }
    await appDataDir.create(recursive: true);
    _hardenDirectoryPermissions(appDataDir);
    settingsStore.settings = LocalSettings();
    await settingsStore.save();
    return warning;
  }

  Future<void> _extractRepoArchiveToState(String password) async {
    await appDataDir.create(recursive: true);
    final tempDir = Directory(
      '${appDataDir.path}/state_next_${_clock().microsecondsSinceEpoch}',
    );
    if (await tempDir.exists()) {
      await tempDir.delete(recursive: true);
    }
    await archiveService.extractVerifiedArchive(
      archive: repoArchiveFile,
      destination: tempDir,
      password: password,
    );
    await NotesWorkspace.load(tempDir);
    await _replaceDirectory(tempDir, stateDir);
    _workspace = await NotesWorkspace.load(stateDir);
  }

  Future<void> _replaceDirectory(Directory source, Directory target) async {
    final backup = Directory(
      '${target.path}.old_${_clock().microsecondsSinceEpoch}',
    );
    final hadTarget = await target.exists();
    if (hadTarget) {
      await target.rename(backup.path);
    }
    try {
      await source.rename(target.path);
    } catch (error) {
      if (hadTarget && await backup.exists()) {
        await backup.rename(target.path);
      }
      throw NotesServiceException(
        NotesServiceErrorCode.ioFailure,
        'Не удалось заменить локальное состояние.',
        cause: error,
      );
    }
    if (await backup.exists()) {
      await backup.delete(recursive: true);
    }
  }

  Future<void> _clearDrafts() async {
    if (await draftsDir.exists()) {
      await draftsDir.delete(recursive: true);
    }
  }

  /// Variant A stores decrypted notes/drafts in the app-private directory.
  /// On POSIX desktop the directory is restricted to the current user (0700),
  /// which blocks other OS users from traversing any child files.
  static void _hardenDirectoryPermissions(Directory dir) {
    if (Platform.isAndroid || Platform.isWindows) {
      return;
    }
    try {
      Process.runSync('chmod', ['700', dir.path]);
    } on ProcessException {
      // Best-effort: some minimal environments may not expose chmod.
    }
  }

  void _requireSession() {
    if (!hasSession) {
      throw const NotesServiceException(
        NotesServiceErrorCode.noSession,
        'Нет активной сессии. Разблокируйте приложение.',
      );
    }
  }

  VaultSecrets _requireSecrets() {
    final secrets = _sessionSecrets;
    if (secrets == null) {
      throw const NotesServiceException(
        NotesServiceErrorCode.noSession,
        'Нет активной сессии. Разблокируйте приложение.',
      );
    }
    return secrets;
  }
}

/// Centralised text so the UI and logs show the same install hint.
class SecretStoreVaultHint {
  SecretStoreVaultHint._();
  static const String text =
      'Linux: установите и запустите keyring (sudo apt install gnome-keyring libsecret-1-0). '
      'Windows: DPAPI/Credential Manager. Android: Android Keystore.';
}

/// Re-export archive helpers that callers may need.
typedef NotesArchiveException = ArchiveException;
typedef NotesVerificationReport = VerificationReport;
