import 'dart:math' as math;

import 'package:flutter/painting.dart';

import 'book_models.dart';
import 'book_render.dart';

class BookPosition implements Comparable<BookPosition> {
  const BookPosition({this.chapter = 0, this.block = 0, this.offset = 0});

  final int chapter;
  final int block;
  final int offset;

  @override
  int compareTo(BookPosition other) {
    if (chapter != other.chapter) return chapter.compareTo(other.chapter);
    if (block != other.block) return block.compareTo(other.block);
    return offset.compareTo(other.offset);
  }

  bool operator <=(BookPosition other) => compareTo(other) <= 0;
  bool operator >=(BookPosition other) => compareTo(other) >= 0;
  bool operator <(BookPosition other) => compareTo(other) < 0;
  bool operator >(BookPosition other) => compareTo(other) > 0;
}

class BookPageItem {
  const BookPageItem({
    required this.block,
    required this.chapterIndex,
    required this.blockIndex,
    required this.startOffset,
    required this.endOffset,
    this.width,
    this.height,
    this.marker,
  });

  final BookBlock block;
  final int chapterIndex;
  final int blockIndex;
  final int startOffset;
  final int endOffset;

  /// For image/spacer/separator items.
  final double? width;
  final double? height;
  final String? marker;

  BookPosition get start => BookPosition(
    chapter: chapterIndex,
    block: blockIndex,
    offset: startOffset,
  );

  BookPosition get end =>
      BookPosition(chapter: chapterIndex, block: blockIndex, offset: endOffset);
}

class BookPage {
  const BookPage({required this.chapterIndex, required this.items});

  final int chapterIndex;
  final List<BookPageItem> items;

  BookPosition get start =>
      items.isEmpty ? BookPosition(chapter: chapterIndex) : items.first.start;

  BookPosition get end =>
      items.isEmpty ? BookPosition(chapter: chapterIndex) : items.last.end;
}

class BookPagination {
  const BookPagination({required this.pages, required this.totalWeight});

  final List<BookPage> pages;
  final double totalWeight;

  int pageForPosition(BookPosition position) {
    if (pages.isEmpty) return 0;
    var result = 0;
    for (var i = 0; i < pages.length; i++) {
      if (pages[i].start <= position) {
        result = i;
      } else {
        break;
      }
    }
    return result;
  }
}

class BookMetrics {
  BookMetrics._();

  static double blockWeight(BookBlock block) {
    if (block.isImage) return 60;
    return math.max(block.text.length, 1).toDouble();
  }

  static double totalWeight(List<BookChapter> chapters) {
    var total = 0.0;
    for (final chapter in chapters) {
      for (final block in chapter.blocks) {
        total += blockWeight(block);
      }
    }
    return total <= 0 ? 1 : total;
  }

  static double percentFor(
    List<BookChapter> chapters,
    BookPosition position,
    double totalWeight,
  ) {
    final safeTotal = totalWeight <= 0 ? 1.0 : totalWeight;
    var weight = 0.0;
    for (var c = 0; c < chapters.length; c++) {
      final blocks = chapters[c].blocks;
      for (var b = 0; b < blocks.length; b++) {
        if (c < position.chapter ||
            (c == position.chapter && b < position.block)) {
          weight += blockWeight(blocks[b]);
        } else if (c == position.chapter && b == position.block) {
          final block = blocks[b];
          if (!block.isImage && block.text.isNotEmpty) {
            weight += position.offset.clamp(0, block.text.length).toDouble();
          }
          return (weight / safeTotal).clamp(0.0, 1.0);
        }
      }
    }
    return 1.0;
  }
}

class _BlockLine {
  const _BlockLine(this.start, this.end, this.height);
  final int start;
  final int end;
  final double height;
}

class BookPaginator {
  BookPaginator._();

  static BookPagination paginate({
    required List<BookChapter> chapters,
    required double pageWidth,
    required double pageHeight,
    required TextStyle baseStyle,
    double blockSpacingFactor = 0.6,
    double indentUnit = 18,
  }) {
    final pages = <BookPage>[];
    if (pageWidth <= 0 || pageHeight <= 0) {
      return BookPagination(
        pages: pages,
        totalWeight: BookMetrics.totalWeight(chapters),
      );
    }
    final paragraphSpacing = (baseStyle.fontSize ?? 18) * blockSpacingFactor;
    for (var chapterIndex = 0; chapterIndex < chapters.length; chapterIndex++) {
      pages.addAll(
        _paginateChapter(
          chapterIndex: chapterIndex,
          chapter: chapters[chapterIndex],
          pageWidth: pageWidth,
          pageHeight: pageHeight,
          baseStyle: baseStyle,
          paragraphSpacing: paragraphSpacing,
          indentUnit: indentUnit,
        ),
      );
    }
    return BookPagination(
      pages: pages,
      totalWeight: BookMetrics.totalWeight(chapters),
    );
  }

  /// Paginates chapters in batches, yielding to the event loop so the reader
  /// can keep showing a loading indicator on slow/large books.
  static Future<BookPagination> paginateIncremental({
    required List<BookChapter> chapters,
    required double pageWidth,
    required double pageHeight,
    required TextStyle baseStyle,
    double blockSpacingFactor = 0.6,
    double indentUnit = 18,
    int chaptersPerBatch = 4,
    void Function(int processed, int total)? onProgress,
    bool Function()? shouldCancel,
    Duration yieldDuration = const Duration(milliseconds: 1),
  }) async {
    final pages = <BookPage>[];
    final totalWeight = BookMetrics.totalWeight(chapters);
    if (pageWidth <= 0 || pageHeight <= 0) {
      return BookPagination(pages: pages, totalWeight: totalWeight);
    }
    final paragraphSpacing = (baseStyle.fontSize ?? 18) * blockSpacingFactor;
    final batch = chaptersPerBatch < 1 ? 1 : chaptersPerBatch;
    var processed = 0;
    for (var chapterIndex = 0; chapterIndex < chapters.length; chapterIndex++) {
      if (shouldCancel?.call() ?? false) break;
      pages.addAll(
        _paginateChapter(
          chapterIndex: chapterIndex,
          chapter: chapters[chapterIndex],
          pageWidth: pageWidth,
          pageHeight: pageHeight,
          baseStyle: baseStyle,
          paragraphSpacing: paragraphSpacing,
          indentUnit: indentUnit,
        ),
      );
      processed++;
      if (processed % batch == 0 || processed == chapters.length) {
        onProgress?.call(processed, chapters.length);
        await Future<void>.delayed(yieldDuration);
      }
    }
    return BookPagination(pages: pages, totalWeight: totalWeight);
  }

  static List<BookPage> _paginateChapter({
    required int chapterIndex,
    required BookChapter chapter,
    required double pageWidth,
    required double pageHeight,
    required TextStyle baseStyle,
    required double paragraphSpacing,
    required double indentUnit,
  }) {
    final chapterPages = <BookPage>[];
    var currentItems = <BookPageItem>[];
    var usedHeight = 0.0;

    void flushPage() {
      if (currentItems.isEmpty) return;
      chapterPages.add(
        BookPage(
          chapterIndex: chapterIndex,
          items: List.unmodifiable(currentItems),
        ),
      );
      currentItems = <BookPageItem>[];
      usedHeight = 0.0;
    }

    for (var blockIndex = 0; blockIndex < chapter.blocks.length; blockIndex++) {
      final block = chapter.blocks[blockIndex];
      if (block.type == BookBlockType.spacer) {
        final spacerHeight = paragraphSpacing * 0.8;
        if (usedHeight + spacerHeight > pageHeight && currentItems.isNotEmpty) {
          flushPage();
        }
        currentItems.add(
          BookPageItem(
            block: block,
            chapterIndex: chapterIndex,
            blockIndex: blockIndex,
            startOffset: 0,
            endOffset: 0,
            height: spacerHeight,
          ),
        );
        usedHeight += spacerHeight;
        continue;
      }
      if (block.type == BookBlockType.separator) {
        final separatorHeight = paragraphSpacing * 1.6;
        final spacing = currentItems.isEmpty ? 0.0 : paragraphSpacing;
        if (usedHeight + spacing + separatorHeight > pageHeight &&
            currentItems.isNotEmpty) {
          flushPage();
          usedHeight = 0;
        }
        if (currentItems.isNotEmpty) usedHeight += paragraphSpacing;
        currentItems.add(
          BookPageItem(
            block: block,
            chapterIndex: chapterIndex,
            blockIndex: blockIndex,
            startOffset: 0,
            endOffset: 0,
            height: separatorHeight,
          ),
        );
        usedHeight += separatorHeight;
        continue;
      }
      if (block.isImage) {
        final intrinsicWidth = (block.imageWidth ?? 4).toDouble();
        final intrinsicHeight = (block.imageHeight ?? 3).toDouble();
        final ratio = intrinsicWidth / intrinsicHeight;
        var imageWidth = pageWidth;
        var imageHeight = imageWidth / ratio;
        if (imageHeight > pageHeight * 0.92) {
          imageHeight = pageHeight * 0.92;
          imageWidth = imageHeight * ratio;
        }
        final spacing = currentItems.isEmpty ? 0.0 : paragraphSpacing;
        if (usedHeight + spacing + imageHeight > pageHeight &&
            currentItems.isNotEmpty) {
          flushPage();
          usedHeight = 0;
        }
        if (currentItems.isNotEmpty) usedHeight += paragraphSpacing;
        currentItems.add(
          BookPageItem(
            block: block,
            chapterIndex: chapterIndex,
            blockIndex: blockIndex,
            startOffset: 0,
            endOffset: 0,
            width: imageWidth,
            height: imageHeight,
          ),
        );
        usedHeight += imageHeight;
        continue;
      }

      final indent = bookBlockIndent(block, indentUnit);
      final textWidth = math.max(pageWidth - indent, 40.0);
      final blockStyle = bookBlockStyle(block, baseStyle);
      final lines = _layoutLines(block, blockStyle, textWidth);
      if (lines.isEmpty) continue;
      var lineCursor = 0;
      while (lineCursor < lines.length) {
        final spacing = currentItems.isEmpty ? 0.0 : paragraphSpacing;
        final remaining = pageHeight - usedHeight - spacing;
        if (remaining <= 0 && currentItems.isNotEmpty) {
          flushPage();
          continue;
        }
        // If the remaining part fits on the current page, add it whole.
        var remainingHeight = 0.0;
        for (var i = lineCursor; i < lines.length; i++) {
          remainingHeight += lines[i].height;
        }
        if (remainingHeight <= remaining) {
          final start = lines[lineCursor].start;
          final end = lines[lines.length - 1].end;
          if (currentItems.isNotEmpty) usedHeight += paragraphSpacing;
          currentItems.add(
            BookPageItem(
              block: block.slice(start, end),
              chapterIndex: chapterIndex,
              blockIndex: blockIndex,
              startOffset: start,
              endOffset: end,
              marker: block.type == BookBlockType.listItem
                  ? (block.marker ?? '•')
                  : null,
            ),
          );
          usedHeight += remainingHeight;
          lineCursor = lines.length;
          break;
        }
        // Take as many lines as fit into the remaining height.
        var fitHeight = 0.0;
        var fitLines = 0;
        for (var i = lineCursor; i < lines.length; i++) {
          if (fitHeight + lines[i].height > remaining + 0.01) break;
          fitHeight += lines[i].height;
          fitLines++;
        }
        if (fitLines == 0) {
          if (currentItems.isNotEmpty) {
            flushPage();
            continue;
          }
          // A single line is taller than the page; take it to guarantee progress.
          fitLines = 1;
          fitHeight = lines[lineCursor].height;
        }
        final start = lines[lineCursor].start;
        final end = lines[lineCursor + fitLines - 1].end;
        if (currentItems.isNotEmpty) usedHeight += paragraphSpacing;
        currentItems.add(
          BookPageItem(
            block: block.slice(start, end),
            chapterIndex: chapterIndex,
            blockIndex: blockIndex,
            startOffset: start,
            endOffset: end,
            marker: block.type == BookBlockType.listItem
                ? (block.marker ?? '•')
                : null,
          ),
        );
        usedHeight += fitHeight;
        lineCursor += fitLines;
        if (lineCursor < lines.length) {
          flushPage();
        }
      }
    }
    flushPage();
    return chapterPages;
  }

  static List<_BlockLine> _layoutLines(
    BookBlock block,
    TextStyle style,
    double maxWidth,
  ) {
    final span = buildBookBlockSpan(block, style);
    final painter = TextPainter(
      text: span,
      textDirection: TextDirection.ltr,
      maxLines: null,
    )..layout(maxWidth: maxWidth);
    final lines = <_BlockLine>[];
    final text = block.text;
    var cursor = 0;
    final metrics = painter.computeLineMetrics();
    if (metrics.isEmpty) {
      if (text.isEmpty) {
        return const [];
      }
      return [_BlockLine(0, text.length, painter.height)];
    }
    for (var i = 0; i < metrics.length; i++) {
      final metric = metrics[i];
      if (cursor >= text.length) break;
      final boundary = painter.getLineBoundary(TextPosition(offset: cursor));
      var end = boundary.end.clamp(cursor, text.length);
      // Include trailing newline in the slice so reconstructed lines match.
      if (end == cursor) {
        end = math.min(text.length, cursor + 1);
      }
      if (i == metrics.length - 1) {
        end = text.length;
      }
      lines.add(_BlockLine(cursor, end, metric.height));
      cursor = end;
    }
    if (cursor < text.length) {
      lines.add(_BlockLine(cursor, text.length, metrics.last.height));
    }
    return lines;
  }
}
