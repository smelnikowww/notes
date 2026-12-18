import 'dart:async';
import 'dart:io';

import 'package:material_ui/material_ui.dart';

import '../app/app_controller.dart';
import '../core/editor/search.dart';
import '../core/editor/text_history.dart';
import '../core/state/attachment_names.dart';
import '../core/state/note_name.dart';
import 'file_actions.dart';

class EditorScreen extends StatefulWidget {
  const EditorScreen({
    super.key,
    required this.controller,
    required this.fileActions,
    required this.noteName,
  });

  final AppController controller;
  final FileActions fileActions;
  final String noteName;

  @override
  State<EditorScreen> createState() => _EditorScreenState();
}

class _EditorScreenState extends State<EditorScreen> {
  final _textController = TextEditingController();
  final _editorScrollController = ScrollController();
  final _history = TextHistory();
  final _searchController = TextEditingController();
  Timer? _draftTimer;
  String _savedContent = '';
  String _noteName = '';
  bool _loaded = false;
  bool _searchVisible = false;
  List<SearchMatch> _matches = const [];
  int _currentMatch = 0;

  AppController get controller => widget.controller;

  @override
  void initState() {
    super.initState();
    _noteName = widget.noteName;
    _textController.addListener(_onTextSelectionChanged);
    controller.addListener(_onControllerChanged);
    _loadNote();
  }

  void _onControllerChanged() {
    if (mounted) {
      setState(() {});
    }
  }

  void _onTextSelectionChanged() {
    final selection = _textController.selection;
    final length = _textController.text.length;
    if (!selection.isValid ||
        selection.baseOffset < length ||
        selection.extentOffset < length) {
      return;
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_editorScrollController.hasClients) {
        return;
      }
      _editorScrollController.jumpTo(
        _editorScrollController.position.maxScrollExtent,
      );
    });
  }

  Future<void> _loadNote() async {
    final content = controller.workspace.readNote(_noteName);
    _savedContent = content;
    _textController.text = content;
    _history.reset(content);
    _loaded = true;
    if (mounted) {
      setState(() {});
    }
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      final draft = await controller.pendingDraft(_noteName, content);
      if (!mounted || draft == null) {
        return;
      }
      final restore = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('Найден несохранённый черновик'),
          content: Text(
            'После последнего сохранения остались несохранённые изменения '
            '(${NoteName.stem(_noteName)}). Восстановить их?',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(false),
              child: const Text('Удалить черновик'),
            ),
            FilledButton(
              onPressed: () => Navigator.of(context).pop(true),
              child: const Text('Восстановить'),
            ),
          ],
        ),
      );
      if (!mounted) {
        return;
      }
      if (restore == true) {
        _textController.value = TextEditingValue(
          text: draft.content,
          selection: TextSelection.collapsed(offset: draft.content.length),
        );
        _history.reset(draft.content);
        _recalculateSearch();
        setState(() {});
      } else {
        await controller.discardDraft(_noteName);
      }
    });
  }

  @override
  void dispose() {
    controller.removeListener(_onControllerChanged);
    _textController.removeListener(_onTextSelectionChanged);
    _editorScrollController.dispose();
    _draftTimer?.cancel();
    if (_loaded && _textController.text != _savedContent) {
      unawaited(
        controller.saveDraft(
          noteName: _noteName,
          content: _textController.text,
          savedContent: _savedContent,
        ),
      );
    }
    _textController.dispose();
    _searchController.dispose();
    super.dispose();
  }

  void _onChanged(String value) {
    _history.recordChange(value);
    _recalculateSearch();
    _scheduleDraftSave(value);
    setState(() {});
  }

  void _scheduleDraftSave(String value) {
    _draftTimer?.cancel();
    _draftTimer = Timer(const Duration(milliseconds: 400), () {
      unawaited(
        controller.saveDraft(
          noteName: _noteName,
          content: value,
          savedContent: _savedContent,
        ),
      );
    });
  }

  Future<void> _save() async {
    _draftTimer?.cancel();
    final text = _textController.text;
    try {
      await controller.saveNote(_noteName, text);
      _savedContent = text;
      await controller.discardDraft(_noteName);
      if (mounted) {
        setState(() {});
        ScaffoldMessenger.of(context)
          ..hideCurrentSnackBar()
          ..showSnackBar(const SnackBar(content: Text('Заметка сохранена')));
      }
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context)
          ..hideCurrentSnackBar()
          ..showSnackBar(
            SnackBar(content: Text('Не удалось сохранить: $error')),
          );
      }
    }
  }

  void _undo() {
    if (!_history.canUndo) {
      return;
    }
    final text = _history.undo();
    _applyHistoryText(text);
  }

  void _redo() {
    if (!_history.canRedo) {
      return;
    }
    final text = _history.redo();
    _applyHistoryText(text);
  }

  void _applyHistoryText(String text) {
    _textController.value = TextEditingValue(
      text: text,
      selection: TextSelection.collapsed(offset: text.length),
    );
    _recalculateSearch();
    _scheduleDraftSave(text);
    setState(() {});
  }

  void _recalculateSearch() {
    if (!_searchVisible || _searchController.text.isEmpty) {
      _matches = const [];
      _currentMatch = 0;
      return;
    }
    _matches = findMatches(_textController.text, _searchController.text);
    if (_matches.isEmpty) {
      _currentMatch = 0;
    } else if (_currentMatch >= _matches.length) {
      _currentMatch = _matches.length - 1;
    }
  }

  void _moveMatch(int delta) {
    if (_matches.isEmpty) {
      return;
    }
    setState(() {
      _currentMatch = (_currentMatch + delta) % _matches.length;
      if (_currentMatch < 0) {
        _currentMatch += _matches.length;
      }
      final match = _matches[_currentMatch];
      _textController.selection = TextSelection(
        baseOffset: match.start,
        extentOffset: match.end,
      );
    });
  }

  Future<void> _openAttachments() async {
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (sheetContext) {
        return SafeArea(
          child: AnimatedBuilder(
            animation: controller,
            builder: (context, _) {
              final attachments = controller.workspace.attachmentsForNote(
                _noteName,
              );
              return Padding(
                padding: const EdgeInsets.fromLTRB(8, 8, 8, 16),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 8,
                      ),
                      child: Row(
                        children: [
                          const Text(
                            'Вложения',
                            style: TextStyle(
                              fontSize: 18,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          const Spacer(),
                          TextButton.icon(
                            onPressed: () => _addAttachment(sheetContext),
                            icon: const Icon(Icons.attach_file),
                            label: const Text('Добавить'),
                          ),
                        ],
                      ),
                    ),
                    if (attachments.isEmpty)
                      const Padding(
                        padding: EdgeInsets.all(24),
                        child: Text(
                          'Вложений пока нет',
                          textAlign: TextAlign.center,
                          style: TextStyle(color: Color(0xFF777777)),
                        ),
                      )
                    else
                      Flexible(
                        child: ListView.separated(
                          shrinkWrap: true,
                          itemCount: attachments.length,
                          separatorBuilder: (_, _) => const Divider(),
                          itemBuilder: (context, index) {
                            final meta = attachments[index];
                            return ListTile(
                              leading: const Icon(
                                Icons.insert_drive_file_outlined,
                              ),
                              title: Text(
                                meta.name,
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                              ),
                              subtitle: Text(
                                '${_formatSize(meta.size)} · ${meta.id}.${meta.ext}',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                              trailing: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  IconButton(
                                    tooltip: 'Сохранить как…',
                                    icon: const Icon(Icons.download_outlined),
                                    onPressed: () => _exportAttachment(
                                      sheetContext,
                                      meta.id,
                                    ),
                                  ),
                                  IconButton(
                                    tooltip: 'Удалить вложение',
                                    icon: const Icon(Icons.delete_outline),
                                    onPressed: () => _deleteAttachment(
                                      sheetContext,
                                      meta.id,
                                    ),
                                  ),
                                ],
                              ),
                            );
                          },
                        ),
                      ),
                  ],
                ),
              );
            },
          ),
        );
      },
    );
  }

  Future<void> _addAttachment(BuildContext sheetContext) async {
    final path = await widget.fileActions.pickFileToImport();
    if (path == null) {
      return;
    }
    try {
      await controller.addAttachment(note: _noteName, source: File(path));
      if (mounted) {
        setState(() {});
      }
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Не удалось прикрепить файл: $error')),
        );
      }
    }
  }

  Future<void> _deleteAttachment(BuildContext sheetContext, String id) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Удалить вложение?'),
        content: const Text(
          'Файл будет удалён из заметки и из архива при следующем сохранении.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('Отмена'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('Удалить'),
          ),
        ],
      ),
    );
    if (confirmed == true) {
      await controller.removeAttachment(id);
      if (mounted) {
        setState(() {});
      }
    }
  }

  Future<void> _exportAttachment(BuildContext sheetContext, String id) async {
    final meta = controller.workspace.attachment(id);
    if (meta == null) {
      return;
    }
    final suggested = controller.workspace.suggestExportName(id);
    final noteTitle = NoteName.stem(meta.note);
    final proceed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Сохранить вложение'),
        content: Text(
          'Файл «${meta.name}» из заметки «$noteTitle» будет предложен для '
          'сохранения как «$suggested».\n\n'
          'Внутри архива он хранится как ${meta.id}.${meta.ext}; '
          'переименование при сохранении не меняет архив.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('Отмена'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('Сохранить как…'),
          ),
        ],
      ),
    );
    if (proceed != true) {
      return;
    }
    final tempDir = await Directory.systemTemp.createTemp('notes_export_');
    try {
      final exported = await controller.exportAttachment(
        id: id,
        destinationDir: tempDir,
        desiredName: suggested,
      );
      final savedUri = await widget.fileActions.saveFile(
        suggestedName: AttachmentNames.sanitizeDisplayName(suggested),
        source: exported,
      );
      if (savedUri != null && mounted) {
        ScaffoldMessenger.of(context)
          ..hideCurrentSnackBar()
          ..showSnackBar(SnackBar(content: Text('Сохранено: $savedUri')));
      }
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Не удалось сохранить вложение: $error')),
        );
      }
    } finally {
      if (await tempDir.exists()) {
        await tempDir.delete(recursive: true);
      }
    }
  }

  Widget _buildEditorArea(
    BuildContext context,
    BoxConstraints constraints, {
    required bool showLineNumbers,
    required bool showStripes,
  }) {
    const horizontalMargin = 16.0;
    final contentWidth = (constraints.maxWidth - horizontalMargin * 2)
        .clamp(40.0, constraints.maxWidth)
        .toDouble();
    final lines = _textController.text.split('\n');
    final lineCount = lines.isEmpty ? 1 : lines.length;
    final textScaler = MediaQuery.textScalerOf(context);
    // TextField merges the provided style with Theme.textTheme.bodyLarge.
    // Use the exact same effective style for TextPainter measurements, so
    // letterSpacing/fontFamily from the theme are accounted for when text wraps
    // on narrow screens.
    final baseInputStyle =
        Theme.of(context).textTheme.bodyLarge ?? const TextStyle();
    final editorStyle = baseInputStyle.merge(
      const TextStyle(fontSize: 16, height: 1.5),
    );
    final lineHeight = textScaler.scale(16) * 1.5;
    final numberStyle = TextStyle(
      fontSize: 13,
      height: lineHeight / textScaler.scale(13),
      color: const Color(0xFF9A9A9A),
      fontFeatures: const [FontFeature.tabularFigures()],
    );

    var gutterWidth = 0.0;
    var gap = 0.0;
    if (showLineNumbers) {
      final digits = lineCount.toString().length;
      final numberPainter = TextPainter(
        text: TextSpan(text: '9' * digits, style: numberStyle),
        textDirection: TextDirection.ltr,
        textScaler: textScaler,
      )..layout();
      // Compact gutter: 4 px padding on each side.
      gutterWidth = numberPainter.width.ceilToDouble() + 8;
      gap = 6;
    }

    // RenderEditable reserves caret gap (1 px) + cursor width (2 px).
    const caretMargin = 3.0;
    final editorWidth = (contentWidth - gutterWidth - gap)
        .clamp(40.0, contentWidth)
        .toDouble();
    final textWidth = (editorWidth - caretMargin)
        .clamp(40.0, editorWidth)
        .toDouble();
    const strutStyle = StrutStyle(
      fontSize: 16,
      height: 1.5,
      forceStrutHeight: true,
    );
    final lineHeights = <double>[];
    for (final line in lines) {
      final painter = TextPainter(
        text: TextSpan(text: line.isEmpty ? ' ' : line, style: editorStyle),
        textDirection: TextDirection.ltr,
        textScaler: textScaler,
        strutStyle: strutStyle,
      )..layout(maxWidth: textWidth);
      lineHeights.add(
        painter.height < lineHeight ? lineHeight : painter.height,
      );
    }

    final editorTextField = TextField(
      controller: _textController,
      autofocus: false,
      maxLines: null,
      cursorWidth: 2.0,
      textAlignVertical: TextAlignVertical.top,
      keyboardType: TextInputType.multiline,
      style: editorStyle,
      strutStyle: strutStyle,
      decoration: const InputDecoration(
        hintText: 'Текст заметки…',
        border: InputBorder.none,
        enabledBorder: InputBorder.none,
        focusedBorder: InputBorder.none,
        filled: false,
        isDense: true,
        contentPadding: EdgeInsets.zero,
      ),
      onChanged: _onChanged,
    );

    Widget? gutter;
    if (showLineNumbers) {
      final gutterLines = <Widget>[];
      for (var i = 0; i < lines.length; i++) {
        gutterLines.add(
          SizedBox(
            height: lineHeights[i],
            child: Align(
              alignment: Alignment.topRight,
              child: Text(
                '${i + 1}',
                style: numberStyle,
                maxLines: 1,
                softWrap: false,
                overflow: TextOverflow.visible,
              ),
            ),
          ),
        );
      }
      gutter = Container(
        width: gutterWidth,
        decoration: BoxDecoration(
          color: showStripes
              ? const Color(0x00000000)
              : const Color(0xFFF6F6F6),
          border: const Border(right: BorderSide(color: Color(0xFFE6E6E6))),
        ),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 4),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: gutterLines,
          ),
        ),
      );
    }

    Widget? stripes;
    if (showStripes) {
      const alternateLineColor = Color(0xFFF0F2F5);
      final stripeBoxes = <Widget>[];
      for (var i = 0; i < lines.length; i++) {
        stripeBoxes.add(
          SizedBox(
            key: ValueKey('line-background-$i'),
            height: lineHeights[i],
            child: ColoredBox(
              color: i.isOdd ? alternateLineColor : const Color(0x00000000),
            ),
          ),
        );
      }
      stripes = Positioned.fill(
        child: IgnorePointer(
          child: ClipRect(
            child: OverflowBox(
              alignment: Alignment.topLeft,
              minWidth: constraints.maxWidth,
              maxWidth: constraints.maxWidth,
              minHeight: 0,
              maxHeight: double.infinity,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: stripeBoxes,
              ),
            ),
          ),
        ),
      );
    }

    final rowContent = Padding(
      padding: const EdgeInsets.symmetric(horizontal: horizontalMargin),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (showLineNumbers) ...[gutter!, SizedBox(width: gap)],
          Expanded(child: editorTextField),
        ],
      ),
    );

    final content = SizedBox(
      width: constraints.maxWidth,
      child: Stack(children: [if (showStripes) stripes!, rowContent]),
    );

    return SingleChildScrollView(
      controller: _editorScrollController,
      // Leaves breathing room so the last line/number is never flush with the
      // bottom edge of the viewport.
      padding: const EdgeInsets.only(bottom: 16),
      child: content,
    );
  }

  String _formatSize(int bytes) {
    if (bytes < 1024) {
      return '$bytes Б';
    }
    if (bytes < 1024 * 1024) {
      return '${(bytes / 1024).toStringAsFixed(1)} КБ';
    }
    return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} МБ';
  }

  @override
  Widget build(BuildContext context) {
    final attachmentsCount = _loaded
        ? controller.workspace.attachmentsForNote(_noteName).length
        : 0;
    return Scaffold(
      appBar: AppBar(
        title: Text(
          NoteName.stem(_noteName),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
        actions: [
          IconButton(
            tooltip: 'Отменить',
            icon: const Icon(Icons.undo),
            onPressed: _history.canUndo ? _undo : null,
          ),
          IconButton(
            tooltip: 'Повторить',
            icon: const Icon(Icons.redo),
            onPressed: _history.canRedo ? _redo : null,
          ),
          IconButton(
            tooltip: 'Поиск в заметке',
            icon: Icon(_searchVisible ? Icons.search_off : Icons.search),
            onPressed: () {
              setState(() {
                _searchVisible = !_searchVisible;
                if (!_searchVisible) {
                  _searchController.clear();
                }
                _recalculateSearch();
              });
            },
          ),
          IconButton(
            tooltip: 'Сохранить',
            icon: const Icon(Icons.save_outlined),
            onPressed: controller.busy ? null : _save,
          ),
        ],
      ),
      body: Column(
        children: [
          if (_searchVisible)
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 6, 12, 6),
              child: Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _searchController,
                      autofocus: true,
                      decoration: const InputDecoration(
                        hintText: 'Найти в заметке',
                        prefixIcon: Icon(Icons.search),
                        isDense: true,
                      ),
                      onChanged: (_) {
                        _currentMatch = 0;
                        _recalculateSearch();
                        setState(() {});
                      },
                    ),
                  ),
                  const SizedBox(width: 8),
                  Text(
                    _matches.isEmpty
                        ? '0/0'
                        : '${_currentMatch + 1}/${_matches.length}',
                    key: const ValueKey('editor-search-count'),
                    style: const TextStyle(color: Color(0xFF666666)),
                  ),
                  IconButton(
                    tooltip: 'Предыдущее совпадение',
                    icon: const Icon(Icons.keyboard_arrow_up),
                    onPressed: _matches.isEmpty ? null : () => _moveMatch(-1),
                  ),
                  IconButton(
                    tooltip: 'Следующее совпадение',
                    icon: const Icon(Icons.keyboard_arrow_down),
                    onPressed: _matches.isEmpty ? null : () => _moveMatch(1),
                  ),
                ],
              ),
            ),
          Expanded(
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 8),
              child: LayoutBuilder(
                builder: (context, constraints) {
                  return _buildEditorArea(
                    context,
                    constraints,
                    showLineNumbers: controller.settings.showLineNumbers,
                    showStripes: controller.settings.alternateLineBackgrounds,
                  );
                },
              ),
            ),
          ),
          const Divider(height: 1),
          SafeArea(
            top: false,
            child: Row(
              children: [
                const SizedBox(width: 12),
                const Icon(
                  Icons.attach_file,
                  size: 18,
                  color: Color(0xFF777777),
                ),
                const SizedBox(width: 8),
                Text(
                  attachmentsCount == 0
                      ? 'Нет вложений'
                      : 'Вложения: $attachmentsCount',
                  style: const TextStyle(color: Color(0xFF666666)),
                ),
                const Spacer(),
                TextButton(
                  onPressed: _openAttachments,
                  child: const Text('Управлять'),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
