import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../app/app_controller.dart';
import '../core/books/book_models.dart';
import '../core/books/book_paginator.dart';
import '../core/books/book_parser.dart';
import '../core/books/book_render.dart';
import '../core/state/book_meta.dart';

class _ReaderPalette {
  const _ReaderPalette({
    required this.background,
    required this.text,
    required this.secondary,
    required this.panel,
  });

  final Color background;
  final Color text;
  final Color secondary;
  final Color panel;
}

const _palettes = <String, _ReaderPalette>{
  'day': _ReaderPalette(
    background: Color(0xFFFFFFFF),
    text: Color(0xFF1F1F1F),
    secondary: Color(0xFF777777),
    panel: Color(0xFFF4F4F4),
  ),
  'sepia': _ReaderPalette(
    background: Color(0xFFF6EEDC),
    text: Color(0xFF3B2F22),
    secondary: Color(0xFF7A6A55),
    panel: Color(0xFFEADFC8),
  ),
  'night': _ReaderPalette(
    background: Color(0xFF121212),
    text: Color(0xFFD8D8D8),
    secondary: Color(0xFF999999),
    panel: Color(0xFF1E1E1E),
  ),
};

class ReaderScreen extends StatefulWidget {
  const ReaderScreen({super.key, required this.controller, required this.meta});

  final AppController controller;
  final BookMeta meta;

  @override
  State<ReaderScreen> createState() => _ReaderScreenState();
}

class _ReaderScreenState extends State<ReaderScreen> {
  late final PageController _pageController;
  ParsedBook? _book;
  String? _error;
  bool _loading = true;
  bool _uiVisible = true;
  bool _closing = false;
  BookPagination? _pagination;
  String? _layoutKey;
  int _currentPage = 0;
  int _requestedPage = 0;
  int? _pendingJumpPage;
  double? _sliderDragValue;
  double _paginationProgress = 0;
  bool _paginating = false;
  BookPosition _position = const BookPosition();
  double _positionPercent = 0;
  Timer? _saveTimer;
  Future<void> _saveChain = Future<void>.value();

  AppController get controller => widget.controller;
  BookMeta get meta => widget.meta;

  @override
  void initState() {
    super.initState();
    _pageController = PageController();
    HardwareKeyboard.instance.addHandler(_handleKeyEvent);
    final saved = meta.progress;
    _position = BookPosition(
      chapter: saved.chapter,
      block: saved.block,
      offset: saved.offset,
    );
    _positionPercent = saved.percent;
    _loadBook();
  }

  @override
  void dispose() {
    HardwareKeyboard.instance.removeHandler(_handleKeyEvent);
    _saveTimer?.cancel();
    if (!_closing) {
      unawaited(_persistProgress());
    }
    _pageController.dispose();
    super.dispose();
  }

  bool _handleKeyEvent(KeyEvent event) {
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
      return false;
    }
    if (!mounted || _closing || _loading || _error != null) return false;
    if (ModalRoute.of(context)?.isCurrent != true) return false;
    final key = event.logicalKey;
    if (key == LogicalKeyboardKey.arrowLeft) {
      _turnPage(-1);
      return true;
    }
    if (key == LogicalKeyboardKey.arrowRight) {
      _turnPage(1);
      return true;
    }
    return false;
  }

  Future<void> _loadBook() async {
    try {
      final bytes = await controller.workspace.readBookBytes(meta.id);
      final parsed = BookParser.parse(bytes, fileName: meta.name);
      if (!mounted) return;
      setState(() {
        _book = parsed;
        _paginationProgress = 0;
      });
    } on BookParseException catch (error) {
      if (!mounted) return;
      setState(() {
        _error = error.message;
        _loading = false;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _error = 'Не удалось открыть книгу: $error';
        _loading = false;
      });
    }
  }

  _ReaderPalette get _palette =>
      _palettes[controller.settings.readerTheme] ?? _palettes['day']!;

  TextStyle _baseStyle(_ReaderPalette palette) {
    return TextStyle(
      fontSize: controller.settings.readerFontSize,
      height: 1.45,
      color: palette.text,
    );
  }

  String _layoutKeyFor(double width, double height, double fontSize) =>
      '${width.toStringAsFixed(1)}x${height.toStringAsFixed(1)}@$fontSize';

  void _applyPagination({
    required BookPagination pagination,
    required String key,
    bool rebuildAfterFrame = true,
  }) {
    final book = _book;
    if (book == null) return;
    _layoutKey = key;
    _pagination = pagination;
    _paginating = false;
    if (pagination.pages.isEmpty) {
      _currentPage = 0;
      _requestedPage = 0;
      _sliderDragValue = null;
      return;
    }
    var target = pagination.pageForPosition(_position);
    target = target.clamp(0, pagination.pages.length - 1);
    _currentPage = target;
    _requestedPage = target;
    _pendingJumpPage = target;
    _sliderDragValue = null;
    _position = pagination.pages[target].start;
    _positionPercent = BookMetrics.percentFor(
      book.chapters,
      _position,
      pagination.totalWeight,
    );
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (rebuildAfterFrame) setState(() {});
      if (_pendingJumpPage != target) return;
      if (_pageController.hasClients &&
          _pageController.page?.round() != target) {
        _pageController.jumpToPage(target);
      }
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (_pendingJumpPage == target) {
          _pendingJumpPage = null;
        }
      });
    });
  }

  void _recomputeLayout({
    required double width,
    required double height,
    required _ReaderPalette palette,
  }) {
    final book = _book;
    if (book == null || width <= 40 || height <= 40) return;
    final fontSize = controller.settings.readerFontSize;
    final key = _layoutKeyFor(width, height, fontSize);
    if (_layoutKey == key) return;
    final pagination = BookPaginator.paginate(
      chapters: book.chapters,
      pageWidth: width,
      pageHeight: height,
      baseStyle: _baseStyle(palette),
    );
    _applyPagination(pagination: pagination, key: key);
  }

  void _startInitialPagination({
    required double width,
    required double height,
  }) {
    final book = _book;
    if (book == null || _paginating || _pagination != null) return;
    if (width <= 40 || height <= 40) return;
    _paginating = true;
    final palette = _palette;
    final fontSize = controller.settings.readerFontSize;
    final key = _layoutKeyFor(width, height, fontSize);
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (!mounted) return;
      try {
        final pagination = await BookPaginator.paginateIncremental(
          chapters: book.chapters,
          pageWidth: width,
          pageHeight: height,
          baseStyle: _baseStyle(palette),
          onProgress: (processed, total) {
            if (!mounted) return;
            setState(() {
              _paginationProgress = total <= 0 ? 0 : processed / total;
            });
          },
          shouldCancel: () => !mounted,
        );
        if (!mounted) return;
        setState(() {
          _paginationProgress = 1;
          _loading = false;
          _applyPagination(
            pagination: pagination,
            key: key,
            rebuildAfterFrame: false,
          );
        });
      } catch (error) {
        if (!mounted) return;
        setState(() {
          _paginating = false;
          _loading = false;
          _error = 'Не удалось подготовить книгу: $error';
        });
      }
    });
  }

  void _onPageChanged(int index) {
    final pagination = _pagination;
    final book = _book;
    if (pagination == null || book == null || pagination.pages.isEmpty) {
      return;
    }
    final pending = _pendingJumpPage;
    if (pending != null && index != pending) {
      return;
    }
    if (pending == index) {
      _pendingJumpPage = null;
    }
    final safeIndex = index.clamp(0, pagination.pages.length - 1);
    final page = pagination.pages[safeIndex];
    final position = page.start;
    setState(() {
      _currentPage = safeIndex;
      _requestedPage = safeIndex;
      _sliderDragValue = null;
      _position = position;
      _positionPercent = BookMetrics.percentFor(
        book.chapters,
        position,
        pagination.totalWeight,
      );
    });
    _scheduleProgressSave();
  }

  void _scheduleProgressSave() {
    _saveTimer?.cancel();
    _saveTimer = Timer(const Duration(milliseconds: 600), () {
      unawaited(_persistProgress());
    });
  }

  Future<void> _persistProgress() async {
    _saveTimer?.cancel();
    if (_book == null) return;
    final progress = BookProgress(
      chapter: _position.chapter,
      block: _position.block,
      offset: _position.offset,
      percent: _positionPercent,
      updatedAt: DateTime.now().toUtc(),
    );
    _saveChain = _saveChain.catchError((_) {}).then((_) async {
      try {
        await controller.saveBookProgress(meta.id, progress);
      } catch (_) {
        // Reading must not be interrupted by a progress save error.
      }
    });
    await _saveChain;
  }

  Future<void> _close() async {
    if (_closing) return;
    _closing = true;
    _saveTimer?.cancel();
    await _persistProgress();
    if (mounted) {
      Navigator.of(context).pop();
    }
  }

  void _goToPage(int page) {
    final pagination = _pagination;
    if (pagination == null || pagination.pages.isEmpty) return;
    final target = page.clamp(0, pagination.pages.length - 1);
    if (target == _requestedPage &&
        _pageController.hasClients &&
        _pageController.page?.round() == target) {
      return;
    }
    _requestedPage = target;
    _pageController.animateToPage(
      target,
      duration: const Duration(milliseconds: 220),
      curve: Curves.easeOut,
    );
  }

  void _turnPage(int delta) {
    _goToPage(_requestedPage + delta);
  }

  void _seekToPage(int page) {
    final pagination = _pagination;
    if (pagination == null || pagination.pages.isEmpty) return;
    final target = page.clamp(0, pagination.pages.length - 1);
    _pendingJumpPage = null;
    _requestedPage = target;
    if (_pageController.hasClients) {
      _pageController.jumpToPage(target);
    }
    _onPageChanged(target);
  }

  void _handleTap(TapUpDetails details, double pageWidth) {
    _handleTapAtX(details.localPosition.dx, pageWidth);
  }

  void _handleTapAtX(double x, double pageWidth) {
    final pagination = _pagination;
    if (pagination == null || pagination.pages.isEmpty) return;
    if (x < pageWidth * 0.28) {
      _turnPage(-1);
    } else if (x > pageWidth * 0.72) {
      _turnPage(1);
    } else {
      setState(() => _uiVisible = !_uiVisible);
    }
  }

  void _handleBookLink(String rawTarget) {
    final book = _book;
    final pagination = _pagination;
    if (book == null || pagination == null) return;
    final target = rawTarget.trim();
    if (target.isEmpty) return;
    if (target.startsWith('http://') || target.startsWith('https://')) {
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text('Внешняя ссылка: $target')));
      return;
    }
    var anchor = target.startsWith('#') ? target.substring(1) : target;
    final hash = anchor.lastIndexOf('#');
    if (hash != -1) {
      anchor = anchor.substring(hash + 1);
    }
    if (anchor.isEmpty) return;
    int? chapterIndex;
    int? blockIndex;
    for (var c = 0; c < book.chapters.length; c++) {
      final chapter = book.chapters[c];
      if (chapter.anchor == anchor) {
        chapterIndex = c;
        break;
      }
    }
    if (chapterIndex == null) {
      for (var c = 0; c < book.chapters.length && chapterIndex == null; c++) {
        final blocks = book.chapters[c].blocks;
        for (var b = 0; b < blocks.length; b++) {
          if (blocks[b].anchor == anchor) {
            chapterIndex = c;
            blockIndex = b;
            break;
          }
        }
      }
    }
    if (chapterIndex == null) {
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text('Ссылка не найдена: $target')));
      return;
    }
    var pageIndex = -1;
    if (blockIndex != null) {
      pageIndex = pagination.pages.indexWhere(
        (page) =>
            page.chapterIndex == chapterIndex &&
            page.items.any((item) => item.blockIndex == blockIndex),
      );
    }
    if (pageIndex == -1) {
      pageIndex = pagination.pages.indexWhere(
        (page) => page.chapterIndex == chapterIndex,
      );
    }
    if (pageIndex == -1) {
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text('Ссылка не найдена: $target')));
      return;
    }
    _goToPage(pageIndex);
  }

  Future<void> _showToc() async {
    final book = _book;
    final pagination = _pagination;
    if (book == null || pagination == null) return;
    final palette = _palette;
    await showModalBottomSheet<void>(
      context: context,
      backgroundColor: palette.panel,
      builder: (sheetContext) {
        return SafeArea(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Padding(
                padding: const EdgeInsets.all(16),
                child: Text(
                  'Оглавление',
                  style: TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.w700,
                    color: palette.text,
                  ),
                ),
              ),
              Flexible(
                child: ListView.builder(
                  shrinkWrap: true,
                  itemCount: book.chapters.length,
                  itemBuilder: (context, index) {
                    return ListTile(
                      title: Text(
                        book.chapters[index].title.isEmpty
                            ? 'Глава ${index + 1}'
                            : book.chapters[index].title,
                        style: TextStyle(color: palette.text),
                      ),
                      onTap: () {
                        Navigator.of(sheetContext).pop();
                        final pageIndex = pagination.pages.indexWhere(
                          (page) => page.chapterIndex == index,
                        );
                        if (pageIndex != -1) {
                          _goToPage(pageIndex);
                        }
                      },
                    );
                  },
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  Future<void> _showSettings() async {
    final palette = _palette;
    await showModalBottomSheet<void>(
      context: context,
      backgroundColor: palette.panel,
      builder: (sheetContext) {
        return StatefulBuilder(
          builder: (context, setSheetState) {
            final settings = controller.settings;
            return SafeArea(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(20, 16, 20, 20),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(
                      'Настройки чтения',
                      style: TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.w700,
                        color: palette.text,
                      ),
                    ),
                    const SizedBox(height: 12),
                    Text(
                      'Размер шрифта: ${settings.readerFontSize.round()}',
                      style: TextStyle(color: palette.text),
                    ),
                    Slider(
                      value: settings.readerFontSize.clamp(12, 36),
                      min: 12,
                      max: 36,
                      divisions: 24,
                      label: '${settings.readerFontSize.round()}',
                      onChanged: (value) async {
                        await controller.setReaderFontSize(
                          value.roundToDouble(),
                        );
                        if (!sheetContext.mounted) return;
                        setSheetState(() {});
                        if (mounted) setState(() {});
                      },
                    ),
                    const SizedBox(height: 4),
                    Text('Тема', style: TextStyle(color: palette.text)),
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 8,
                      children: [
                        for (final entry in const {
                          'day': 'День',
                          'sepia': 'Сепия',
                          'night': 'Ночь',
                        }.entries)
                          ChoiceChip(
                            label: Text(entry.value),
                            selected: settings.readerTheme == entry.key,
                            onSelected: (_) async {
                              await controller.setReaderTheme(entry.key);
                              if (!sheetContext.mounted) return;
                              setSheetState(() {});
                              if (mounted) setState(() {});
                            },
                          ),
                      ],
                    ),
                  ],
                ),
              ),
            );
          },
        );
      },
    );
  }

  Widget _buildPage({
    required BookPage page,
    required _ReaderPalette palette,
    required double contentWidth,
    required double contentHeight,
    required double pageWidth,
  }) {
    final fontSize = controller.settings.readerFontSize;
    final base = _baseStyle(palette);
    final spacing = fontSize * 0.6;
    final children = <Widget>[];
    for (var i = 0; i < page.items.length; i++) {
      if (i > 0) children.add(SizedBox(height: spacing));
      final item = page.items[i];
      final block = item.block;
      switch (block.type) {
        case BookBlockType.spacer:
          children.add(SizedBox(height: item.height ?? spacing));
        case BookBlockType.separator:
          children.add(
            SizedBox(
              height: item.height ?? spacing * 1.6,
              child: Center(
                child: Container(
                  height: 1,
                  width: 120,
                  color: palette.secondary.withValues(alpha: 0.45),
                ),
              ),
            ),
          );
        case BookBlockType.image:
          final bytes = block.imageBytes;
          children.add(
            Center(
              child: SizedBox(
                width: item.width,
                height: item.height,
                child: bytes == null || bytes.isEmpty
                    ? Icon(
                        Icons.broken_image_outlined,
                        color: palette.secondary,
                      )
                    : Image.memory(bytes, fit: BoxFit.contain),
              ),
            ),
          );
        case BookBlockType.heading:
        case BookBlockType.paragraph:
        case BookBlockType.quote:
        case BookBlockType.listItem:
          final textIndent =
              block.type == BookBlockType.listItem ||
                  block.type == BookBlockType.quote
              ? bookBlockIndent(block, 18)
              : 0.0;
          final textWidget = _BookTextWidget(
            block: block,
            style: base,
            onLinkTap: _handleBookLink,
            onNonLinkTap: (localX) =>
                _handleTapAtX(24 + textIndent + localX, pageWidth),
          );
          if (block.type == BookBlockType.listItem) {
            final indent = bookBlockIndent(block, 18);
            children.add(
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SizedBox(
                    width: indent,
                    child: Text(
                      item.marker ?? '•',
                      style: base.copyWith(color: palette.secondary),
                      textScaler: TextScaler.noScaling,
                    ),
                  ),
                  Expanded(child: textWidget),
                ],
              ),
            );
          } else if (block.type == BookBlockType.quote) {
            final indent = bookBlockIndent(block, 18);
            children.add(
              Container(
                decoration: BoxDecoration(
                  border: Border(
                    left: BorderSide(
                      width: 2,
                      color: palette.secondary.withValues(alpha: 0.35),
                    ),
                  ),
                ),
                padding: EdgeInsets.only(left: math.max(indent - 2, 0)),
                child: textWidget,
              ),
            );
          } else {
            children.add(textWidget);
          }
      }
    }
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTapUp: (details) => _handleTap(details, pageWidth),
      child: Container(
        color: palette.background,
        padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 32),
        child: SizedBox(
          width: contentWidth,
          height: contentHeight,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: children,
          ),
        ),
      ),
    );
  }

  Widget _buildTopBar(_ReaderPalette palette) {
    final book = _book;
    final pagination = _pagination;
    final chapterTitle =
        book != null &&
            pagination != null &&
            pagination.pages.isNotEmpty &&
            _currentPage < pagination.pages.length
        ? book.chapters[pagination.pages[_currentPage].chapterIndex].title
        : '';
    return Container(
      color: palette.panel,
      padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 4),
      child: Row(
        children: [
          IconButton(
            tooltip: 'Назад',
            icon: Icon(Icons.arrow_back, color: palette.text),
            onPressed: _close,
          ),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  meta.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontWeight: FontWeight.w600,
                    color: palette.text,
                  ),
                ),
                if (chapterTitle.isNotEmpty)
                  Text(
                    chapterTitle,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 12, color: palette.secondary),
                  ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.only(right: 12),
            child: Text(
              '${(_positionPercent * 100).clamp(0, 100).toStringAsFixed(0)}%',
              style: TextStyle(color: palette.secondary, fontSize: 13),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildBottomBar(_ReaderPalette palette) {
    final pagination = _pagination;
    final pageCount = pagination?.pages.length ?? 0;
    var shownPage = _currentPage;
    if (_sliderDragValue != null && pageCount > 1) {
      shownPage = (_sliderDragValue! * (pageCount - 1)).round();
    }
    return Container(
      color: palette.panel,
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      child: Row(
        children: [
          const SizedBox(width: 8),
          Text(
            pagination == null || pagination.pages.isEmpty
                ? '0 / 0'
                : '${shownPage + 1} / $pageCount',
            style: TextStyle(color: palette.secondary, fontSize: 13),
          ),
          const Spacer(),
          IconButton(
            tooltip: 'Оглавление',
            icon: Icon(Icons.list, color: palette.text),
            onPressed: _showToc,
          ),
          IconButton(
            tooltip: 'Настройки чтения',
            icon: Icon(Icons.text_fields, color: palette.text),
            onPressed: _showSettings,
          ),
        ],
      ),
    );
  }

  Widget _buildProgressBar(_ReaderPalette palette) {
    final pagination = _pagination;
    final pageCount = pagination?.pages.length ?? 0;
    final denom = pageCount <= 1 ? 1 : pageCount - 1;
    final value = (pagination == null || pagination.pages.isEmpty)
        ? 0.0
        : ((_sliderDragValue ?? (_currentPage / denom)) as num)
              .toDouble()
              .clamp(0.0, 1.0);
    return Container(
      color: palette.panel,
      child: SizedBox(
        height: 34,
        child: SliderTheme(
          data: SliderTheme.of(context).copyWith(
            trackHeight: 2.5,
            thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 6),
            overlayShape: const RoundSliderOverlayShape(overlayRadius: 12),
            activeTrackColor: palette.text.withValues(alpha: 0.55),
            inactiveTrackColor: palette.secondary.withValues(alpha: 0.25),
            thumbColor: palette.text.withValues(alpha: 0.85),
            overlayColor: palette.text.withValues(alpha: 0.12),
          ),
          child: Slider(
            key: const ValueKey('reader-progress'),
            value: value,
            min: 0,
            max: 1,
            onChanged: pageCount <= 1
                ? null
                : (next) {
                    setState(() => _sliderDragValue = next);
                  },
            onChangeEnd: (next) {
              if (pageCount <= 1) return;
              final target = (next * (pageCount - 1)).round().clamp(
                0,
                pageCount - 1,
              );
              setState(() => _sliderDragValue = null);
              _seekToPage(target);
            },
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final palette = _palette;
    return PopScope<void>(
      canPop: true,
      onPopInvokedWithResult: (didPop, result) {
        if (didPop && !_closing) {
          unawaited(_persistProgress());
        }
      },
      child: Scaffold(
        backgroundColor: palette.background,
        body: SafeArea(
          child: _loading
              ? (_book == null
                    ? Center(
                        key: const ValueKey('reader-loading'),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            CircularProgressIndicator(color: palette.text),
                            const SizedBox(height: 16),
                            Text(
                              'Загрузка книги…',
                              style: TextStyle(color: palette.text),
                            ),
                          ],
                        ),
                      )
                    : LayoutBuilder(
                        builder: (context, constraints) {
                          final width = math.max(
                            40.0,
                            constraints.maxWidth - 48,
                          );
                          final height = math.max(
                            40.0,
                            constraints.maxHeight - 34 - 64,
                          );
                          _startInitialPagination(width: width, height: height);
                          final progress = _paginationProgress.clamp(0.0, 1.0);
                          return Center(
                            key: const ValueKey('reader-loading'),
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                CircularProgressIndicator(color: palette.text),
                                const SizedBox(height: 16),
                                Text(
                                  'Загрузка книги…',
                                  style: TextStyle(color: palette.text),
                                ),
                                const SizedBox(height: 12),
                                SizedBox(
                                  width: 180,
                                  child: LinearProgressIndicator(
                                    value: progress > 0 ? progress : null,
                                    color: palette.text,
                                    backgroundColor: palette.secondary
                                        .withValues(alpha: 0.2),
                                  ),
                                ),
                                if (progress > 0)
                                  Padding(
                                    padding: const EdgeInsets.only(top: 6),
                                    child: Text(
                                      '${(progress * 100).round()}%',
                                      style: TextStyle(
                                        fontSize: 12,
                                        color: palette.secondary,
                                      ),
                                    ),
                                  ),
                              ],
                            ),
                          );
                        },
                      ))
              : _error != null
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          _error!,
                          textAlign: TextAlign.center,
                          style: TextStyle(color: palette.text),
                        ),
                        const SizedBox(height: 16),
                        FilledButton(
                          onPressed: _close,
                          child: const Text('Назад'),
                        ),
                      ],
                    ),
                  ),
                )
              : Column(
                  children: [
                    Expanded(
                      child: LayoutBuilder(
                        builder: (context, constraints) {
                          final contentWidth = math.max(
                            40.0,
                            constraints.maxWidth - 48,
                          );
                          final contentHeight = math.max(
                            40.0,
                            constraints.maxHeight - 64,
                          );
                          _recomputeLayout(
                            width: contentWidth,
                            height: contentHeight,
                            palette: palette,
                          );
                          final pagination = _pagination;
                          if (pagination == null || pagination.pages.isEmpty) {
                            return Center(
                              child: Text(
                                'В книге нет текста',
                                style: TextStyle(color: palette.text),
                              ),
                            );
                          }
                          return Stack(
                            children: [
                              Positioned.fill(
                                child: PageView.builder(
                                  key: const ValueKey('reader-pages'),
                                  controller: _pageController,
                                  itemCount: pagination.pages.length,
                                  onPageChanged: _onPageChanged,
                                  itemBuilder: (context, index) {
                                    return KeyedSubtree(
                                      key: ValueKey('reader-page-$index'),
                                      child: _buildPage(
                                        page: pagination.pages[index],
                                        palette: palette,
                                        contentWidth: contentWidth,
                                        contentHeight: contentHeight,
                                        pageWidth: constraints.maxWidth,
                                      ),
                                    );
                                  },
                                ),
                              ),
                              if (_uiVisible)
                                Positioned(
                                  top: 0,
                                  left: 0,
                                  right: 0,
                                  child: _buildTopBar(palette),
                                ),
                              if (_uiVisible)
                                Positioned(
                                  left: 0,
                                  right: 0,
                                  bottom: 0,
                                  child: _buildBottomBar(palette),
                                ),
                            ],
                          );
                        },
                      ),
                    ),
                    if (_uiVisible)
                      _buildProgressBar(palette)
                    else
                      SizedBox(
                        height: 34,
                        child: ColoredBox(color: palette.background),
                      ),
                  ],
                ),
        ),
      ),
    );
  }
}

class _BookTextWidget extends StatefulWidget {
  const _BookTextWidget({
    required this.block,
    required this.style,
    required this.onLinkTap,
    required this.onNonLinkTap,
  });

  final BookBlock block;
  final TextStyle style;
  final ValueChanged<String> onLinkTap;
  final ValueChanged<double> onNonLinkTap;

  @override
  State<_BookTextWidget> createState() => _BookTextWidgetState();
}

class _BookTextWidgetState extends State<_BookTextWidget> {
  final GlobalKey _richKey = GlobalKey();

  String? _linkAtOffset(int offset) {
    for (final link in widget.block.links) {
      if (offset >= link.start && offset < link.end) {
        return link.target;
      }
    }
    if (offset == widget.block.text.length && widget.block.links.isNotEmpty) {
      final last = widget.block.links.last;
      if (last.end == widget.block.text.length) return last.target;
    }
    return null;
  }

  void _handleTapUp(TapUpDetails details) {
    final renderObject = _richKey.currentContext?.findRenderObject();
    if (renderObject is RenderParagraph) {
      final position = renderObject.getPositionForOffset(details.localPosition);
      final target = _linkAtOffset(position.offset);
      if (target != null) {
        widget.onLinkTap(target);
        return;
      }
    }
    widget.onNonLinkTap(details.localPosition.dx);
  }

  @override
  Widget build(BuildContext context) {
    final span = buildBookBlockSpan(widget.block, widget.style);
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTapUp: _handleTapUp,
      child: RichText(
        key: _richKey,
        text: span,
        textScaler: TextScaler.noScaling,
      ),
    );
  }
}
