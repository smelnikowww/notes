import '../app/app_controller.dart';
import '../core/archive/archive_layout.dart';
import 'file_actions.dart';

enum BackupOutcome { saved, cancelled, failed }

class BackupResult {
  const BackupResult(this.outcome, {this.uri, this.error});

  final BackupOutcome outcome;
  final String? uri;
  final String? error;
}

/// Builds a verified `Заметки.7z` and asks the user where to save it.
Future<BackupResult> saveVerifiedBackupToChosenPlace({
  required AppController controller,
  required FileActions fileActions,
}) async {
  final temp = await controller.prepareBackupArchive();
  if (temp == null) {
    return BackupResult(
      BackupOutcome.failed,
      error: controller.lastError ?? 'Не удалось собрать архив для бэкапа.',
    );
  }
  try {
    final uri = await fileActions.saveFile(
      suggestedName: ArchiveLayout.defaultArchiveName,
      source: temp,
    );
    if (uri == null) {
      return const BackupResult(BackupOutcome.cancelled);
    }
    await controller.markBackupSaved();
    return BackupResult(BackupOutcome.saved, uri: uri);
  } catch (error) {
    return BackupResult(
      BackupOutcome.failed,
      error: 'Не удалось сохранить бэкап: $error',
    );
  } finally {
    if (await temp.exists()) {
      await temp.delete();
    }
  }
}
