import 'dart:io';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../app/app_controller.dart';
import '../core/archive/archive_errors.dart';
import '../core/archive/archive_tool_models.dart';
import 'file_actions.dart';

class ArchiveToolScreen extends StatefulWidget {
  const ArchiveToolScreen({
    super.key,
    required this.controller,
    required this.fileActions,
  });

  final AppController controller;
  final FileActions fileActions;

  @override
  State<ArchiveToolScreen> createState() => _ArchiveToolScreenState();
}

class _ArchiveToolScreenState extends State<ArchiveToolScreen> {
  final _sources = <FileSystemEntity>[];
  final _passwordController = TextEditingController();
  final _passwordConfirmController = TextEditingController();
  final _extractPasswordController = TextEditingController();
  bool _passwordEnabled = false;
  bool _obscurePassword = true;
  bool _creating = false;

  String? _archivePath;
  String? _destinationPath;
  String? _destinationSafUri;
  String? _destinationLabel;
  bool _archiveNeedsPassword = false;
  bool _obscureExtractPassword = true;
  bool _extracting = false;

  AppController get controller => widget.controller;

  @override
  void dispose() {
    _passwordController.dispose();
    _passwordConfirmController.dispose();
    _extractPasswordController.dispose();
    super.dispose();
  }

  String _baseName(String path) {
    final normalized = path.replaceAll(r'\', '/');
    final trimmed = normalized.endsWith('/')
        ? normalized.substring(0, normalized.length - 1)
        : normalized;
    final slash = trimmed.lastIndexOf('/');
    return slash == -1 ? trimmed : trimmed.substring(slash + 1);
  }

  void _showMessage(String message) {
    if (!mounted) {
      return;
    }
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  String _errorText(Object error) {
    if (error is ArchiveToolException) {
      return error.message;
    }
    if (error is ArchiveException) {
      return controller.archiveErrorMessage(error);
    }
    return 'Не удалось выполнить операцию: $error';
  }

  Future<void> _addFiles() async {
    final paths = await widget.fileActions.pickFiles();
    if (paths == null || paths.isEmpty) {
      return;
    }
    setState(() {
      for (final path in paths) {
        _sources.add(File(path));
      }
    });
  }

  Future<void> _addFolder() async {
    final path = await widget.fileActions.pickDirectory();
    if (path == null || path.isEmpty) {
      return;
    }
    setState(() => _sources.add(Directory(path)));
  }

  bool get _weakPassword {
    final password = _passwordController.text;
    return password.isNotEmpty && password.length < 12;
  }

  Future<void> _createArchive() async {
    if (_sources.isEmpty) {
      _showMessage('Выберите файлы или папку для архивации.');
      return;
    }
    String? password;
    if (_passwordEnabled) {
      final pwd = _passwordController.text;
      if (pwd.isEmpty) {
        _showMessage('Введите пароль или отключите защиту паролем.');
        return;
      }
      if (pwd != _passwordConfirmController.text) {
        _showMessage('Пароли не совпадают.');
        return;
      }
      if (_weakPassword) {
        final proceed = await showDialog<bool>(
          context: context,
          builder: (context) => AlertDialog(
            title: const Text('Слабый пароль'),
            content: const Text(
              'Пароль короче 12 символов. Для долговременного хранения '
              'рекомендуется более длинный пароль. Продолжить?',
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(context).pop(false),
                child: const Text('Изменить'),
              ),
              FilledButton(
                onPressed: () => Navigator.of(context).pop(true),
                child: const Text('Продолжить'),
              ),
            ],
          ),
        );
        if (proceed != true) {
          return;
        }
      }
      password = pwd;
    }

    setState(() => _creating = true);
    File? tempArchive;
    try {
      final tmp = controller.service.tmpDir;
      await tmp.create(recursive: true);
      tempArchive = File(
        '${tmp.path}/archive-tool-${DateTime.now().microsecondsSinceEpoch}.7z',
      );
      await controller.archiveTool.createArchive(
        sources: List.of(_sources),
        outputFile: tempArchive,
        password: password,
      );
      final suggested = _sources.length == 1
          ? '${_baseName(_sources.first.path)}.7z'
          : 'archive.7z';
      final saved = await widget.fileActions.saveFile(
        suggestedName: suggested,
        source: tempArchive,
      );
      if (saved != null) {
        _showMessage('Архив сохранён: $saved');
        if (mounted) {
          setState(() {
            _sources.clear();
            _passwordController.clear();
            _passwordConfirmController.clear();
          });
        }
      }
    } catch (error) {
      _showMessage(_errorText(error));
    } finally {
      if (tempArchive != null && await tempArchive.exists()) {
        await tempArchive.delete();
      }
      if (mounted) {
        setState(() => _creating = false);
      }
    }
  }

  Future<void> _pickArchive() async {
    final path = await widget.fileActions.pickFileToImport();
    if (path == null || path.isEmpty) {
      return;
    }
    try {
      final needs = await controller.archiveTool.archiveNeedsPassword(
        File(path),
      );
      if (!mounted) {
        return;
      }
      setState(() {
        _archivePath = path;
        _archiveNeedsPassword = needs;
        _extractPasswordController.clear();
      });
    } catch (error) {
      _showMessage(_errorText(error));
    }
  }

  Future<void> _pickDestination() async {
    final picked = await widget.fileActions.pickDirectoryForExtraction();
    if (picked == null) {
      return;
    }
    setState(() {
      _destinationPath = picked.path;
      _destinationSafUri = picked.safUri;
      _destinationLabel = picked.displayName;
    });
  }

  Future<void> _extractArchive() async {
    final archivePath = _archivePath;
    if (archivePath == null || archivePath.isEmpty) {
      _showMessage('Выберите 7z-архив.');
      return;
    }
    final destinationPath = _destinationPath;
    final destinationSafUri = _destinationSafUri;
    if ((destinationPath == null || destinationPath.isEmpty) &&
        (destinationSafUri == null || destinationSafUri.isEmpty)) {
      _showMessage('Выберите папку для распаковки.');
      return;
    }
    final password = _archiveNeedsPassword
        ? _extractPasswordController.text
        : null;
    if (_archiveNeedsPassword && (password == null || password.isEmpty)) {
      _showMessage('Архив зашифрован — введите пароль.');
      return;
    }

    setState(() => _extracting = true);
    try {
      final archive = File(archivePath);
      if (destinationSafUri != null && destinationSafUri.isNotEmpty) {
        const fsChannel = MethodChannel('notes/fs');
        final plan = await controller.archiveTool
            .planExtractionWithConflictProbe(
              archive: archive,
              password: password,
              findConflicts: (filePaths) async {
                final result = await fsChannel.invokeListMethod<dynamic>(
                  'findConflicts',
                  {'uri': destinationSafUri, 'paths': filePaths},
                );
                return (result ?? const <dynamic>[])
                    .map((entry) => entry.toString())
                    .toList();
              },
            );
        ArchiveConflictPolicy policy = ArchiveConflictPolicy.overwrite;
        if (plan.hasConflicts) {
          final chosen = await _askConflictPolicy(plan.conflicts);
          if (chosen == null || chosen == ArchiveConflictPolicy.cancel) {
            return;
          }
          policy = chosen;
        }
        final tempDir = Directory(
          '${controller.service.tmpDir.path}/saf-extract-${DateTime.now().microsecondsSinceEpoch}',
        );
        try {
          await controller.archiveTool.extractArchive(
            archive: archive,
            destinationDir: tempDir,
            password: password,
            policy: ArchiveConflictPolicy.overwrite,
          );
          final result = await fsChannel.invokeMethod<Map<dynamic, dynamic>>(
            'copyDirectoryToTree',
            {
              'uri': destinationSafUri,
              'sourcePath': tempDir.path,
              'policy': policy == ArchiveConflictPolicy.rename
                  ? 'rename'
                  : 'overwrite',
            },
          );
          final written = result?['writtenFiles'] ?? 0;
          final renamed = result?['renamed'] ?? 0;
          final overwritten = result?['overwritten'] ?? 0;
          _showMessage(
            'Распаковано файлов: $written'
            '${renamed != 0 ? ', переименовано: $renamed' : ''}'
            '${overwritten != 0 ? ', перезаписано: $overwritten' : ''}',
          );
        } finally {
          if (await tempDir.exists()) {
            await tempDir.delete(recursive: true);
          }
        }
        return;
      }

      final destination = Directory(destinationPath!);
      final plan = await controller.archiveTool.planExtraction(
        archive: archive,
        destinationDir: destination,
        password: password,
      );
      ArchiveConflictPolicy? policy = ArchiveConflictPolicy.overwrite;
      if (plan.hasConflicts) {
        policy = await _askConflictPolicy(plan.conflicts);
        if (policy == null || policy == ArchiveConflictPolicy.cancel) {
          return;
        }
      }
      final result = await controller.archiveTool.extractArchive(
        archive: archive,
        destinationDir: destination,
        password: password,
        policy: policy,
      );
      _showMessage(
        'Распаковано файлов: ${result.writtenFiles.length}'
        '${result.renamed.isNotEmpty ? ', переименовано: ${result.renamed.length}' : ''}'
        '${result.overwritten.isNotEmpty ? ', перезаписано: ${result.overwritten.length}' : ''}',
      );
    } catch (error) {
      _showMessage(_errorText(error));
    } finally {
      if (mounted) {
        setState(() => _extracting = false);
      }
    }
  }

  Future<ArchiveConflictPolicy?> _askConflictPolicy(List<String> conflicts) {
    final preview = conflicts.take(5).join('\n');
    final more = conflicts.length > 5 ? '\n…и ещё ${conflicts.length - 5}' : '';
    return showDialog<ArchiveConflictPolicy>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Конфликт имён'),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'В папке распаковки уже есть файлы (${conflicts.length}):\n'
                '$preview$more\n\nЧто сделать с конфликтующими файлами?',
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () =>
                Navigator.of(context).pop(ArchiveConflictPolicy.cancel),
            child: const Text('Отмена'),
          ),
          TextButton(
            onPressed: () =>
                Navigator.of(context).pop(ArchiveConflictPolicy.rename),
            child: const Text('Переименовать'),
          ),
          FilledButton(
            onPressed: () =>
                Navigator.of(context).pop(ArchiveConflictPolicy.overwrite),
            child: const Text('Перезаписать'),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final busy = _creating || _extracting;
    return Scaffold(
      appBar: AppBar(title: const Text('7z-архивы')),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
        children: [
          const _SectionTitle('Создать архив'),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      OutlinedButton.icon(
                        onPressed: busy ? null : _addFiles,
                        icon: const Icon(Icons.attach_file),
                        label: const Text('Добавить файлы'),
                      ),
                      OutlinedButton.icon(
                        onPressed: busy ? null : _addFolder,
                        icon: const Icon(Icons.folder_open),
                        label: const Text('Добавить папку'),
                      ),
                      if (_sources.isNotEmpty)
                        TextButton(
                          onPressed: busy
                              ? null
                              : () => setState(() => _sources.clear()),
                          child: const Text('Очистить'),
                        ),
                    ],
                  ),
                  if (_sources.isEmpty)
                    const Padding(
                      padding: EdgeInsets.symmetric(vertical: 12),
                      child: Text(
                        'Файлы или папки не выбраны',
                        style: TextStyle(color: Color(0xFF777777)),
                      ),
                    )
                  else
                    ..._sources.map(
                      (source) => ListTile(
                        dense: true,
                        contentPadding: EdgeInsets.zero,
                        leading: Icon(
                          source is Directory
                              ? Icons.folder_outlined
                              : Icons.insert_drive_file_outlined,
                        ),
                        title: Text(
                          _baseName(source.path),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        trailing: IconButton(
                          tooltip: 'Убрать',
                          icon: const Icon(Icons.close),
                          onPressed: busy
                              ? null
                              : () => setState(() => _sources.remove(source)),
                        ),
                      ),
                    ),
                  const Divider(),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Защитить паролем'),
                    subtitle: const Text(
                      'AES-256 и шифрование имён файлов (-mhe=on)',
                    ),
                    value: _passwordEnabled,
                    onChanged: busy
                        ? null
                        : (value) => setState(() => _passwordEnabled = value),
                  ),
                  if (_passwordEnabled) ...[
                    TextField(
                      controller: _passwordController,
                      obscureText: _obscurePassword,
                      decoration: InputDecoration(
                        labelText: 'Пароль архива',
                        suffixIcon: IconButton(
                          tooltip: 'Показать или скрыть',
                          icon: Icon(
                            _obscurePassword
                                ? Icons.visibility
                                : Icons.visibility_off,
                          ),
                          onPressed: () => setState(
                            () => _obscurePassword = !_obscurePassword,
                          ),
                        ),
                      ),
                      autocorrect: false,
                      enableSuggestions: false,
                      onChanged: (_) => setState(() {}),
                    ),
                    const SizedBox(height: 8),
                    TextField(
                      controller: _passwordConfirmController,
                      obscureText: true,
                      decoration: const InputDecoration(
                        labelText: 'Повторите пароль',
                      ),
                      autocorrect: false,
                      enableSuggestions: false,
                    ),
                    if (_weakPassword)
                      const Padding(
                        padding: EdgeInsets.only(top: 8),
                        child: Text(
                          'Пароль короче 12 символов — при создании будет запрошено подтверждение.',
                          style: TextStyle(
                            color: Color(0xFFB86A00),
                            fontSize: 12,
                          ),
                        ),
                      ),
                  ],
                  const SizedBox(height: 12),
                  FilledButton.icon(
                    onPressed: busy ? null : _createArchive,
                    icon: _creating
                        ? const SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(Icons.archive_outlined),
                    label: const Text('Создать архив'),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 20),
          const _SectionTitle('Распаковать архив'),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: const Icon(Icons.archive_outlined),
                    title: Text(
                      _archivePath == null
                          ? 'Архив не выбран'
                          : _baseName(_archivePath!),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                    trailing: TextButton(
                      onPressed: busy ? null : _pickArchive,
                      child: const Text('Выбрать'),
                    ),
                  ),
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: const Icon(Icons.folder_outlined),
                    title: Text(
                      _destinationLabel ??
                          _destinationPath ??
                          _destinationSafUri ??
                          'Папка не выбрана',
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                    trailing: TextButton(
                      onPressed: busy ? null : _pickDestination,
                      child: const Text('Выбрать'),
                    ),
                  ),
                  if (_archiveNeedsPassword) ...[
                    const SizedBox(height: 8),
                    TextField(
                      controller: _extractPasswordController,
                      obscureText: _obscureExtractPassword,
                      decoration: InputDecoration(
                        labelText: 'Пароль архива',
                        helperText: 'Архив зашифрован',
                        suffixIcon: IconButton(
                          tooltip: 'Показать или скрыть',
                          icon: Icon(
                            _obscureExtractPassword
                                ? Icons.visibility
                                : Icons.visibility_off,
                          ),
                          onPressed: () => setState(
                            () => _obscureExtractPassword =
                                !_obscureExtractPassword,
                          ),
                        ),
                      ),
                      autocorrect: false,
                      enableSuggestions: false,
                    ),
                  ],
                  const SizedBox(height: 12),
                  FilledButton.icon(
                    onPressed: busy ? null : _extractArchive,
                    icon: _extracting
                        ? const SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(Icons.unarchive_outlined),
                    label: const Text('Распаковать'),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _SectionTitle extends StatelessWidget {
  const _SectionTitle(this.text);
  final String text;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Text(
        text,
        style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
      ),
    );
  }
}
