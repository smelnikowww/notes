import 'package:material_ui/material_ui.dart';

import '../app/app_controller.dart';
import '../core/editor/markdown_text_controller.dart';
import '../core/editor/search.dart';
import '../core/state/note_name.dart';
import '../core/state/workspace.dart';
import '../core/sync/git_models.dart';
import 'editor_screen.dart';
import 'backup_helper.dart';
import 'file_actions.dart';
import 'archive_tool_screen.dart';
import 'settings_screen.dart';

class HomeScreen extends StatefulWidget {
  const HomeScreen({
    super.key,
    required this.controller,
    required this.fileActions,
  });

  final AppController controller;
  final FileActions fileActions;

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  bool _searchVisible = false;
  final _searchController = TextEditingController();
  String? _shownError;
  String? _shownInfo;
  bool _dialogVisible = false;
  bool _setupWarningShown = false;
  String? _conflictKeyShown;

  AppController get controller => widget.controller;

  @override
  void initState() {
    super.initState();
    controller.addListener(_onControllerChanged);
  }

  @override
  void dispose() {
    controller.removeListener(_onControllerChanged);
    _searchController.dispose();
    super.dispose();
  }

  void _onControllerChanged() {
    if (!mounted) {
      return;
    }
    final error = controller.lastError;
    if (error != null && error != _shownError) {
      _shownError = error;
      _showSnack(error);
    } else if (error == null) {
      _shownError = null;
    }
    final info = controller.lastInfo;
    if (info != null && info != _shownInfo) {
      _shownInfo = info;
      _showSnack(info);
    } else if (info == null) {
      _shownInfo = null;
    }
    if (controller.setupWarning != null && !_setupWarningShown) {
      _setupWarningShown = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) {
          _showSetupWarning();
        }
      });
    }
    final conflict = controller.conflictSnapshot;
    if (conflict != null && !_dialogVisible) {
      final key = '${conflict.localHead}-${conflict.remoteHead}';
      if (key != _conflictKeyShown) {
        _conflictKeyShown = key;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted && !_dialogVisible) {
            _showConflictDialog();
          }
        });
      }
    }
  }

  void _showSnack(String text) {
    final messenger = ScaffoldMessenger.maybeOf(context);
    if (messenger == null) {
      return;
    }
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(text)));
  }

  Future<void> _showSetupWarning() async {
    final warning = controller.setupWarning;
    if (warning == null) {
      return;
    }
    await showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Системное хранилище недоступно'),
        content: Text(warning),
        actions: [
          FilledButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('Понятно'),
          ),
        ],
      ),
    );
    controller.clearSetupWarning();
  }

  Future<void> _createNote() async {
    final controllerText = TextEditingController();
    String? error;
    final title = await showDialog<String>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setDialogState) => AlertDialog(
          title: const Text('Новая заметка'),
          content: TextField(
            controller: controllerText,
            autofocus: true,
            decoration: InputDecoration(
              labelText: 'Название',
              errorText: error,
            ),
            onSubmitted: (_) {
              final name = NoteName.normalize(controllerText.text);
              final validation = NoteName.validate(name);
              if (validation != null) {
                setDialogState(() => error = validation);
              } else {
                Navigator.of(context).pop(controllerText.text);
              }
            },
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(),
              child: const Text('Отмена'),
            ),
            FilledButton(
              onPressed: () {
                final name = NoteName.normalize(controllerText.text);
                final validation = NoteName.validate(name);
                if (validation != null) {
                  setDialogState(() => error = validation);
                } else {
                  Navigator.of(context).pop(controllerText.text);
                }
              },
              child: const Text('Создать'),
            ),
          ],
        ),
      ),
    );
    controllerText.dispose();
    if (title == null) {
      return;
    }
    try {
      await controller.createNote(title);
    } on WorkspaceException catch (error) {
      _showSnack(error.message);
    } catch (error) {
      _showSnack('Не удалось создать заметку: $error');
    }
  }

  Future<void> _renameNote(String oldName) async {
    final textController = TextEditingController(text: NoteName.stem(oldName));
    String? localError;
    final newTitle = await showDialog<String>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setDialogState) => AlertDialog(
          title: const Text('Переименовать заметку'),
          content: TextField(
            controller: textController,
            autofocus: true,
            decoration: InputDecoration(
              labelText: 'Название',
              errorText: localError,
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(),
              child: const Text('Отмена'),
            ),
            FilledButton(
              onPressed: () {
                final validation = NoteName.validate(
                  NoteName.normalize(textController.text),
                );
                if (validation != null) {
                  setDialogState(() => localError = validation);
                } else {
                  Navigator.of(context).pop(textController.text);
                }
              },
              child: const Text('Сохранить'),
            ),
          ],
        ),
      ),
    );
    textController.dispose();
    if (newTitle == null) {
      return;
    }
    try {
      await controller.renameNote(oldName, newTitle);
    } on WorkspaceException catch (error) {
      _showSnack(error.message);
    }
  }

  Future<void> _deleteNote(String name) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Удалить заметку?'),
        content: Text(
          '«${NoteName.stem(name)}» будет удалена вместе с её вложениями.',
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
            child: const Text('Удалить'),
          ),
        ],
      ),
    );
    if (confirmed == true) {
      try {
        await controller.deleteNote(name);
      } on WorkspaceException catch (error) {
        _showSnack(error.message);
      }
    }
  }

  Future<void> _openEditor(String noteName) async {
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => EditorScreen(
          controller: controller,
          fileActions: widget.fileActions,
          noteName: noteName,
        ),
      ),
    );
  }

  Future<void> _confirmCommitAndPush() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Зафиксировать состояние?'),
        content: const Text(
          'Собрать и проверить архив Заметки.7z, создать коммит и отправить '
          'его в Git-репозиторий?',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('Отмена'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('Зафиксировать'),
          ),
        ],
      ),
    );
    if (confirmed == true) {
      await controller.commitAndPush();
    }
  }

  Future<void> _confirmPull() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Стянуть состояние?'),
        content: const Text(
          'Стянуть актуальное состояние из Git-репозитория? Локальное '
          'состояние будет обновлено из облака. При конфликте появится '
          'экран выбора версии.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('Отмена'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('Стянуть'),
          ),
        ],
      ),
    );
    if (confirmed == true) {
      await controller.pull();
    }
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
      _showSnack('Бэкап сохранён: ${result.uri}');
    } else if (result.outcome == BackupOutcome.failed) {
      _showSnack(result.error ?? 'Не удалось сохранить бэкап.');
    }
  }

  Future<bool> _backupBeforeAction() async {
    final result = await saveVerifiedBackupToChosenPlace(
      controller: controller,
      fileActions: widget.fileActions,
    );
    if (result.outcome == BackupOutcome.saved) {
      if (mounted) {
        _showSnack('Бэкап сохранён: ${result.uri}');
      }
      return true;
    }
    if (result.outcome == BackupOutcome.failed && mounted) {
      _showSnack(result.error ?? 'Не удалось сохранить бэкап.');
    }
    return false;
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
                'История будет сжата в один коммит с текущим состоянием. '
                'Старые версии исчезнут из ветки. Ветки-бэкапы не создаются. '
                'Другим устройствам потребуется взять версию из облака.',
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
    }
  }

  void _openArchiveTool() {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => ArchiveToolScreen(
          controller: controller,
          fileActions: widget.fileActions,
        ),
      ),
    );
  }

  void _openSettings() {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => SettingsScreen(
          controller: controller,
          fileActions: widget.fileActions,
        ),
      ),
    );
  }

  Future<void> _showConflictDialog() async {
    if (_dialogVisible || !mounted) {
      return;
    }
    final snapshot = controller.conflictSnapshot;
    if (snapshot == null) {
      return;
    }
    _dialogVisible = true;
    var saveBackup = false;
    try {
      await showDialog<void>(
        context: context,
        barrierDismissible: false,
        builder: (dialogContext) => StatefulBuilder(
          builder: (context, setDialogState) {
            final busy = controller.busy;
            return AlertDialog(
              title: const Text('Конфликт версий'),
              content: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(_conflictDescription(snapshot)),
                    const SizedBox(height: 12),
                    CheckboxListTile(
                      contentPadding: EdgeInsets.zero,
                      value: saveBackup,
                      onChanged: busy
                          ? null
                          : (value) => setDialogState(
                              () => saveBackup = value ?? false,
                            ),
                      title: const Text(
                        'Сохранить бэкап (Заметки.7z) перед действием',
                      ),
                      subtitle: const Text('Необязательно, но рекомендуется'),
                    ),
                  ],
                ),
              ),
              actions: [
                TextButton(
                  onPressed: busy
                      ? null
                      : () async {
                          if (saveBackup && !await _backupBeforeAction()) {
                            return;
                          }
                          final ok = await controller.takeCloud();
                          if (ok && dialogContext.mounted) {
                            Navigator.of(dialogContext).pop();
                          } else if (dialogContext.mounted) {
                            setDialogState(() {});
                          }
                        },
                  child: const Text('Взять версию из облака'),
                ),
                TextButton(
                  onPressed: busy
                      ? null
                      : () async {
                          if (saveBackup && !await _backupBeforeAction()) {
                            return;
                          }
                          final ok = await controller.makeMineMain();
                          if (ok && dialogContext.mounted) {
                            Navigator.of(dialogContext).pop();
                          } else if (dialogContext.mounted) {
                            setDialogState(() {});
                          }
                        },
                  child: const Text('Сделать моё состояние главным'),
                ),
                TextButton(
                  onPressed: busy
                      ? null
                      : () => Navigator.of(dialogContext).pop(),
                  child: const Text('Закрыть'),
                ),
              ],
            );
          },
        ),
      );
    } finally {
      _dialogVisible = false;
    }
  }

  String _conflictDescription(SyncSnapshot snapshot) {
    if (snapshot.relation == SyncRelation.diverged) {
      return 'Локальная история и история в облаке разошлись. '
          'Выберите, какую версию считать главной, или сохраните текущее состояние.';
    }
    return 'В облаке есть изменения, а локально также есть несохранённые или '
        'неотправленные изменения. Выберите действие.';
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: controller,
      builder: (context, _) {
        final workspace = controller.workspace;
        final query = _searchController.text.trim();
        final allNotes = workspace.orderedNotes;
        final List<String> visibleNotes;
        Map<String, String> contents = {};
        Map<String, int> matches = {};
        if (query.isEmpty) {
          visibleNotes = allNotes;
        } else {
          final results = searchNotes(
            workspace.noteContents,
            query,
            order: allNotes,
          );
          visibleNotes = results.map((result) => result.noteName).toList();
          matches = {
            for (final result in results) result.noteName: result.matchCount,
          };
        }
        contents = workspace.noteContents;

        return Scaffold(
          appBar: AppBar(
            title: const Text('Заметки'),
            actions: [
              IconButton(
                tooltip: 'Поиск',
                icon: Icon(_searchVisible ? Icons.search_off : Icons.search),
                onPressed: () {
                  setState(() {
                    _searchVisible = !_searchVisible;
                    if (!_searchVisible) {
                      _searchController.clear();
                    }
                  });
                },
              ),
              IconButton(
                tooltip: 'Зафиксировать состояние',
                icon: controller.busy
                    ? const SizedBox(
                        width: 20,
                        height: 20,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.cloud_upload_outlined),
                onPressed: controller.busy ? null : _confirmCommitAndPush,
              ),
              IconButton(
                tooltip: 'Стянуть состояние',
                icon: const Icon(Icons.cloud_download_outlined),
                onPressed: controller.busy ? null : _confirmPull,
              ),
              PopupMenuButton<String>(
                tooltip: 'Меню',
                onSelected: (value) {
                  switch (value) {
                    case 'check':
                      controller.checkRemote();
                    case 'archives':
                      _openArchiveTool();
                    case 'settings':
                      _openSettings();
                    case 'backup':
                      _saveBackup();
                    case 'trim':
                      _trimHistory();
                    case 'lock':
                      controller.lock();
                  }
                },
                itemBuilder: (context) => const [
                  PopupMenuItem(
                    value: 'check',
                    child: Text('Проверить облако'),
                  ),
                  PopupMenuItem(value: 'archives', child: Text('7z-архивы')),
                  PopupMenuItem(value: 'settings', child: Text('Настройки')),
                  PopupMenuItem(
                    value: 'backup',
                    child: Text('Сохранить бэкап'),
                  ),
                  PopupMenuItem(value: 'trim', child: Text('Компакт истории')),
                  PopupMenuItem(value: 'lock', child: Text('Заблокировать')),
                ],
              ),
            ],
          ),
          body: Column(
            children: [
              if (controller.showPullPrompt)
                Material(
                  color: const Color(0xFFEAF4FF),
                  child: ListTile(
                    leading: const Icon(
                      Icons.cloud_download_outlined,
                      color: Color(0xFF1A6FC4),
                    ),
                    title: const Text('В облаке есть изменения'),
                    subtitle: const Text('Стянуть актуальное состояние?'),
                    trailing: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        TextButton(
                          onPressed: controller.dismissPullPrompt,
                          child: const Text('Позже'),
                        ),
                        FilledButton(
                          onPressed: controller.busy
                              ? null
                              : () => controller.pull(),
                          child: const Text('Стянуть'),
                        ),
                      ],
                    ),
                  ),
                ),
              if (controller.conflictSnapshot != null)
                Material(
                  color: const Color(0xFFFFF2E0),
                  child: ListTile(
                    leading: const Icon(
                      Icons.warning_amber_rounded,
                      color: Color(0xFFB86A00),
                    ),
                    title: const Text('Есть конфликт версий'),
                    trailing: FilledButton(
                      onPressed: controller.busy ? null : _showConflictDialog,
                      child: const Text('Разрешить'),
                    ),
                  ),
                ),
              if (_searchVisible)
                Padding(
                  padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
                  child: TextField(
                    controller: _searchController,
                    autofocus: true,
                    decoration: InputDecoration(
                      hintText: 'Поиск по заметкам',
                      prefixIcon: const Icon(Icons.search),
                      isDense: true,
                      suffixIcon: query.isEmpty
                          ? null
                          : IconButton(
                              icon: const Icon(Icons.clear),
                              onPressed: () {
                                _searchController.clear();
                                setState(() {});
                              },
                            ),
                    ),
                    onChanged: (_) => setState(() {}),
                  ),
                ),
              Expanded(
                child: visibleNotes.isEmpty
                    ? Center(
                        child: Text(
                          query.isEmpty
                              ? 'Нет заметок. Нажмите +, чтобы создать.'
                              : 'Ничего не найдено',
                          style: const TextStyle(
                            color: Color(0xFF777777),
                            fontSize: 16,
                          ),
                        ),
                      )
                    : query.isNotEmpty
                    ? ListView.separated(
                        itemCount: visibleNotes.length,
                        separatorBuilder: (_, _) => const Divider(indent: 56),
                        itemBuilder: (context, index) {
                          final name = visibleNotes[index];
                          return _noteTile(
                            workspace,
                            name,
                            contents[name] ?? '',
                            matches[name] ?? 0,
                            reorderable: false,
                            index: index,
                          );
                        },
                      )
                    : ReorderableListView.builder(
                        buildDefaultDragHandles: false,
                        itemCount: visibleNotes.length,
                        onReorderItem: (oldIndex, newIndex) {
                          final updated = List<String>.from(visibleNotes);
                          final item = updated.removeAt(oldIndex);
                          updated.insert(newIndex, item);
                          controller.reorderNotes(updated);
                        },
                        itemBuilder: (context, index) {
                          final name = visibleNotes[index];
                          return _noteTile(
                            workspace,
                            name,
                            contents[name] ?? '',
                            matches[name] ?? 0,
                            reorderable: true,
                            index: index,
                          );
                        },
                      ),
              ),
            ],
          ),
          floatingActionButton: FloatingActionButton(
            tooltip: 'Новая заметка',
            onPressed: controller.busy ? null : _createNote,
            child: const Icon(Icons.add),
          ),
        );
      },
    );
  }

  Widget _noteTile(
    NotesWorkspace workspace,
    String name,
    String content,
    int matchCount, {
    required bool reorderable,
    required int index,
  }) {
    final preview = _preview(content);
    final attachments = workspace.attachmentsForNote(name).length;
    final tile = ListTile(
      leading: const Icon(Icons.notes_outlined, color: Color(0xFF999999)),
      title: Text(
        NoteName.stem(name),
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 16),
      ),
      subtitle: Text(
        [
          if (preview.isNotEmpty) preview else 'Пустая заметка',
          if (attachments > 0) 'Вложения: $attachments',
          if (matchCount > 0) 'Совпадений: $matchCount',
        ].join(' · '),
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: const TextStyle(color: Color(0xFF777777)),
      ),
      onTap: () => _openEditor(name),
      trailing: PopupMenuButton<String>(
        tooltip: 'Действия с заметкой',
        onSelected: (value) {
          if (value == 'rename') {
            _renameNote(name);
          } else if (value == 'delete') {
            _deleteNote(name);
          }
        },
        itemBuilder: (context) => const [
          PopupMenuItem(value: 'rename', child: Text('Переименовать')),
          PopupMenuItem(value: 'delete', child: Text('Удалить')),
        ],
      ),
    );
    if (!reorderable) {
      return tile;
    }
    return Row(
      key: ValueKey(name),
      children: [
        ReorderableDragStartListener(
          index: index,
          child: const Padding(
            padding: EdgeInsets.only(left: 4),
            child: Icon(Icons.drag_indicator, color: Color(0xFFCCCCCC)),
          ),
        ),
        Expanded(child: tile),
      ],
    );
  }

  String _preview(String content) {
    final plain = notePreviewLine(content);
    if (plain.length <= 70) {
      return plain;
    }
    return '${plain.substring(0, 70)}…';
  }
}
