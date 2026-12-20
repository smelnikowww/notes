import 'package:material_ui/material_ui.dart';

import '../app/app_controller.dart';
import '../core/sync/git_models.dart';
import 'backup_helper.dart';
import 'archive_tool_screen.dart';
import 'file_actions.dart';
import 'remote_commits_dialog.dart';

class SettingsScreen extends StatefulWidget {
  const SettingsScreen({
    super.key,
    required this.controller,
    required this.fileActions,
    this.remoteCommitsLoader,
  });

  final AppController controller;
  final FileActions fileActions;
  final Future<List<GitCommit>> Function()? remoteCommitsLoader;

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  AppController get controller => widget.controller;

  void _report() {
    if (!mounted) {
      return;
    }
    final text = controller.lastError ?? controller.lastInfo;
    if (text == null) {
      return;
    }
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(text)));
  }

  Future<void> _saveBackup() async {
    final result = await saveVerifiedBackupToChosenPlace(
      controller: controller,
      fileActions: widget.fileActions,
    );
    if (!mounted) {
      return;
    }
    if (result.outcome == BackupOutcome.saved) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('Бэкап сохранён: ${result.uri}')));
    } else if (result.outcome == BackupOutcome.failed) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(result.error ?? 'Не удалось сохранить бэкап.')),
      );
    }
  }

  Future<bool> _backupBeforeAction() async {
    final result = await saveVerifiedBackupToChosenPlace(
      controller: controller,
      fileActions: widget.fileActions,
    );
    if (result.outcome == BackupOutcome.saved) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Бэкап сохранён: ${result.uri}')),
        );
      }
      return true;
    }
    if (result.outcome == BackupOutcome.failed && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(result.error ?? 'Не удалось сохранить бэкап.')),
      );
    }
    return false;
  }

  Future<void> _wipeAllData() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Стереть все данные?'),
        content: const Text(
          'Будут удалены все заметки, вложения, черновики, '
          'настройки, PIN, пароль архива и PAT из системного хранилища. '
          'Это действие необратимо.\n\n'
          'Данные в Git-репозитории останутся; для доступа к ним потребуется '
          'снова ввести пароль архива и PAT.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('Отмена'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: const Color(0xFFB3261E),
            ),
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('Стереть всё'),
          ),
        ],
      ),
    );
    if (confirmed != true) {
      return;
    }
    final ok = await controller.wipeAllData();
    if (ok && mounted) {
      Navigator.of(context).popUntil((route) => route.isFirst);
    } else if (mounted) {
      _report();
    }
  }

  Future<void> _trimHistory() async {
    var saveBackup = false;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setDialogState) => AlertDialog(
          title: const Text('Компакт истории?'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'История ветки будет сжата в один коммит с текущим состоянием. '
                'Ветки-бэкапы не создаются. Другие устройства должны будут взять '
                'версию из облака.',
              ),
              const SizedBox(height: 12),
              CheckboxListTile(
                contentPadding: EdgeInsets.zero,
                value: saveBackup,
                onChanged: (value) =>
                    setDialogState(() => saveBackup = value ?? false),
                title: const Text(
                  'Сохранить бэкап (Заметки.7z) перед компактированием',
                ),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(false),
              child: const Text('Отмена'),
            ),
            FilledButton(
              onPressed: () => Navigator.of(context).pop(true),
              child: const Text('Компактировать'),
            ),
          ],
        ),
      ),
    );
    if (confirmed == true) {
      if (saveBackup && !await _backupBeforeAction()) {
        return;
      }
      await controller.trimHistory();
      _report();
    }
  }

  Future<void> _showRemoteCommits() async {
    await showDialog<void>(
      context: context,
      builder: (_) => RemoteCommitsDialog(
        controller: controller,
        loader: widget.remoteCommitsLoader,
      ),
    );
  }

  Future<void> _switchBranch() async {
    final branchController = TextEditingController(
      text: controller.settings.branch,
    );
    var saveBackup = false;
    final newBranch = await showDialog<String>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setDialogState) => AlertDialog(
          title: const Text('Сменить ветку'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              TextField(
                controller: branchController,
                decoration: const InputDecoration(labelText: 'Ветка'),
                autocorrect: false,
              ),
              const SizedBox(height: 12),
              const Text(
                'Смена ветки доступна только при синхронизированном состоянии '
                'без локальных изменений. Состояние будет взято из новой ветки.',
                style: TextStyle(fontSize: 13, color: Color(0xFF666666)),
              ),
              CheckboxListTile(
                contentPadding: EdgeInsets.zero,
                value: saveBackup,
                onChanged: (value) =>
                    setDialogState(() => saveBackup = value ?? false),
                title: const Text(
                  'Сохранить бэкап (Заметки.7z) перед сменой ветки',
                ),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(),
              child: const Text('Отмена'),
            ),
            FilledButton(
              onPressed: () =>
                  Navigator.of(context).pop(branchController.text.trim()),
              child: const Text('Сменить'),
            ),
          ],
        ),
      ),
    );
    branchController.dispose();
    if (newBranch == null ||
        newBranch.isEmpty ||
        newBranch == controller.settings.branch) {
      return;
    }
    if (saveBackup && !await _backupBeforeAction()) {
      return;
    }
    await controller.switchBranch(newBranch);
    _report();
  }

  String _formatDate(DateTime? date) {
    if (date == null) {
      return 'никогда';
    }
    final local = date.toLocal();
    String two(int value) => value.toString().padLeft(2, '0');
    return '${local.year}-${two(local.month)}-${two(local.day)} '
        '${two(local.hour)}:${two(local.minute)}';
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Настройки')),
      body: AnimatedBuilder(
        animation: controller,
        builder: (context, _) {
          final settings = controller.settings;
          return ListView(
            padding: const EdgeInsets.only(bottom: 32),
            children: [
              const _SectionHeader('Редактор'),
              SwitchListTile(
                title: const Text('Показывать номера строк'),
                subtitle: const Text(
                  'Отображать аккуратную нумерацию строк в редакторе заметок',
                ),
                value: settings.showLineNumbers,
                onChanged: controller.busy
                    ? null
                    : (value) => controller.setShowLineNumbers(value),
              ),
              SwitchListTile(
                title: const Text('Чередовать фон строк'),
                subtitle: const Text(
                  'Чётные и нечётные логические строки отличаются лёгким фоном — видно, где строка переносится',
                ),
                value: settings.alternateLineBackgrounds,
                onChanged: controller.busy
                    ? null
                    : (value) => controller.setAlternateLineBackgrounds(value),
              ),
              const Divider(),
              const _SectionHeader('7z-архивы'),
              ListTile(
                leading: const Icon(Icons.archive_outlined),
                title: const Text('7z-архивы'),
                subtitle: const Text(
                  'Создать архив из файлов или папок либо распаковать 7z-архив',
                ),
                onTap: () {
                  Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) => ArchiveToolScreen(
                        controller: controller,
                        fileActions: widget.fileActions,
                      ),
                    ),
                  );
                },
              ),
              const Divider(),
              const _SectionHeader('Git'),
              ListTile(
                title: const Text('Репозиторий'),
                subtitle: Text(settings.repoUrl),
              ),
              ListTile(
                title: const Text('Ветка'),
                subtitle: Text(settings.branch),
                trailing: TextButton(
                  onPressed: controller.busy ? null : _switchBranch,
                  child: const Text('Сменить'),
                ),
              ),
              ListTile(
                leading: const Icon(Icons.history),
                title: const Text('Последние коммиты в облаке'),
                subtitle: const Text(
                  'Загрузить актуальные 50 коммитов из удалённого репозитория',
                ),
                onTap: controller.busy ? null : _showRemoteCommits,
              ),
              ListTile(
                title: const Text('Последняя синхронизация'),
                subtitle: Text(_formatDate(settings.lastSyncAt)),
              ),
              ListTile(
                title: const Text('Локальные изменения'),
                subtitle: Text(
                  settings.localDirty ? 'Есть неотправленные изменения' : 'Нет',
                ),
              ),
              const Divider(),
              const _SectionHeader('Секреты'),
              if (settings.secretsPersisted)
                const ListTile(
                  leading: Icon(
                    Icons.verified_user_outlined,
                    color: Color(0xFF2E7D32),
                  ),
                  title: Text('Сохранены в системном хранилище'),
                  subtitle: Text(
                    'Пароль архива и PAT хранятся в Keystore / DPAPI / Secret Service. '
                    'На Android автобэкап этих файлов отключён.',
                  ),
                )
              else
                ListTile(
                  leading: const Icon(
                    Icons.warning_amber_rounded,
                    color: Color(0xFFB86A00),
                  ),
                  title: const Text('Системное хранилище недоступно'),
                  subtitle: const Text(
                    'Пароль архива и PAT не сохраняются и вводятся при каждом запуске. '
                    'Linux: установите и запустите keyring (sudo apt install gnome-keyring libsecret-1-0).',
                  ),
                ),
              const Divider(),
              const _SectionHeader('Бэкап'),
              ListTile(
                title: const Text('Последний бэкап'),
                subtitle: Text(_formatDate(settings.lastBackupAt)),
              ),
              ListTile(
                leading: const Icon(Icons.save_alt),
                title: const Text('Сохранить бэкап'),
                subtitle: const Text(
                  'Сохранить проверенный Заметки.7z в выбранное место',
                ),
                onTap: controller.busy ? null : _saveBackup,
              ),
              const Divider(),
              const _SectionHeader('Компакт истории'),
              ListTile(
                leading: const Icon(Icons.cleaning_services_outlined),
                title: const Text('Компакт истории'),
                subtitle: const Text(
                  'Сжать историю ветки в один коммит. Требует синхронизированного состояния.',
                ),
                onTap: controller.busy ? null : _trimHistory,
              ),
              const Divider(),
              ListTile(
                leading: const Icon(Icons.lock_outline),
                title: const Text('Заблокировать'),
                onTap: () {
                  controller.lock();
                  Navigator.of(context).popUntil((route) => route.isFirst);
                },
              ),
              const Divider(),
              ListTile(
                leading: const Icon(
                  Icons.delete_forever_outlined,
                  color: Color(0xFFB3261E),
                ),
                title: const Text(
                  'Стереть все данные с устройства',
                  style: TextStyle(color: Color(0xFFB3261E)),
                ),
                subtitle: const Text(
                  'Удалить заметки, вложения, настройки, ключи, пароли и PIN. Данные в Git останутся.',
                ),
                onTap: controller.busy ? null : _wipeAllData,
              ),
            ],
          );
        },
      ),
    );
  }
}

class _SectionHeader extends StatelessWidget {
  const _SectionHeader(this.text);
  final String text;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 6),
      child: Text(
        text.toUpperCase(),
        style: const TextStyle(
          fontSize: 12,
          fontWeight: FontWeight.w700,
          letterSpacing: 0.8,
          color: Color(0xFF888888),
        ),
      ),
    );
  }
}
