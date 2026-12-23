import 'dart:typed_data';

enum BookBlockType {
  heading,
  paragraph,
  quote,
  listItem,
  separator,
  spacer,
  image,
}

class BookInlineStyle {
  const BookInlineStyle({
    this.bold = false,
    this.italic = false,
    this.underline = false,
    this.strikethrough = false,
    this.code = false,
  });

  final bool bold;
  final bool italic;
  final bool underline;
  final bool strikethrough;
  final bool code;

  static const none = BookInlineStyle();

  bool get isEmpty => !bold && !italic && !underline && !strikethrough && !code;

  BookInlineStyle merge(BookInlineStyle other) {
    return BookInlineStyle(
      bold: bold || other.bold,
      italic: italic || other.italic,
      underline: underline || other.underline,
      strikethrough: strikethrough || other.strikethrough,
      code: code || other.code,
    );
  }
}

class BookInlineStyleRange {
  const BookInlineStyleRange({
    required this.start,
    required this.end,
    required this.style,
  });

  final int start;
  final int end;
  final BookInlineStyle style;
}

class BookLinkRange {
  const BookLinkRange({
    required this.start,
    required this.end,
    required this.target,
  });

  final int start;
  final int end;
  final String target;
}

class BookBlock {
  const BookBlock({
    required this.type,
    this.text = '',
    this.styles = const [],
    this.links = const [],
    this.level = 0,
    this.marker,
    this.anchor,
    this.imageBytes,
    this.imageMime,
    this.imageWidth,
    this.imageHeight,
    this.alt,
  });

  final BookBlockType type;
  final String text;
  final List<BookInlineStyleRange> styles;
  final List<BookLinkRange> links;

  /// Heading level (1..6), list nesting level, or quote nesting level.
  final int level;
  final String? marker;

  /// Optional FB2/EPUB anchor id attached to this block.
  final String? anchor;
  final Uint8List? imageBytes;
  final String? imageMime;
  final int? imageWidth;
  final int? imageHeight;
  final String? alt;

  bool get isImage => type == BookBlockType.image;

  /// Returns a text block slice `[start, end)` preserving inline styles.
  BookBlock slice(int start, int end) {
    final from = start.clamp(0, text.length);
    final to = end.clamp(from, text.length);
    final slicedText = text.substring(from, to);
    final slicedStyles = <BookInlineStyleRange>[];
    for (final range in styles) {
      final s = range.start.clamp(from, to);
      final e = range.end.clamp(from, to);
      if (e > s) {
        slicedStyles.add(
          BookInlineStyleRange(
            start: s - from,
            end: e - from,
            style: range.style,
          ),
        );
      }
    }
    final slicedLinks = <BookLinkRange>[];
    for (final link in links) {
      final s = link.start.clamp(from, to);
      final e = link.end.clamp(from, to);
      if (e > s) {
        slicedLinks.add(
          BookLinkRange(start: s - from, end: e - from, target: link.target),
        );
      }
    }
    return BookBlock(
      type: type,
      text: slicedText,
      styles: slicedStyles,
      links: slicedLinks,
      level: level,
      marker: marker,
      anchor: anchor,
    );
  }
}

class BookChapter {
  const BookChapter({required this.title, required this.blocks, this.anchor});

  final String title;
  final List<BookBlock> blocks;
  final String? anchor;
}

class ParsedBook {
  const ParsedBook({
    required this.format,
    required this.ext,
    required this.title,
    required this.author,
    required this.language,
    required this.chapters,
    this.coverBytes,
    this.coverExt,
  });

  final String format;
  final String ext;
  final String title;
  final String author;
  final String language;
  final List<BookChapter> chapters;
  final Uint8List? coverBytes;
  final String? coverExt;
}

class BookParseException implements Exception {
  const BookParseException(this.message);
  final String message;

  @override
  String toString() => 'BookParseException: $message';
}

/// Collects inline text runs with styles/links and normalizes whitespace.
class InlineTextBuilder {
  final List<({String text, BookInlineStyle style, String? link})> _chunks = [];

  bool get isEmpty => _chunks.every((chunk) => chunk.text.trim().isEmpty);

  void addText(String text, BookInlineStyle style, {String? link}) {
    if (text.isEmpty) return;
    _chunks.add((text: text, style: style, link: link));
  }

  ({String text, List<BookInlineStyleRange> styles, List<BookLinkRange> links})
  build() {
    final buffer = StringBuffer();
    final styles = <BookInlineStyleRange>[];
    final links = <BookLinkRange>[];
    var hasOutput = false;
    var pendingSpace = false;

    void addStyleRange(int start, int end, BookInlineStyle style) {
      if (style.isEmpty || end <= start) return;
      if (styles.isNotEmpty &&
          styles.last.end == start &&
          _sameStyle(styles.last.style, style)) {
        final last = styles.removeLast();
        styles.add(
          BookInlineStyleRange(start: last.start, end: end, style: last.style),
        );
      } else {
        styles.add(BookInlineStyleRange(start: start, end: end, style: style));
      }
    }

    void addLinkRange(int start, int end, String target) {
      if (target.isEmpty || end <= start) return;
      if (links.isNotEmpty &&
          links.last.end == start &&
          links.last.target == target) {
        final last = links.removeLast();
        links.add(
          BookLinkRange(start: last.start, end: end, target: last.target),
        );
      } else {
        links.add(BookLinkRange(start: start, end: end, target: target));
      }
    }

    for (final chunk in _chunks) {
      final style = chunk.style;
      final link = chunk.link;
      int? chunkStart;
      for (final rune in chunk.text.runes) {
        final char = String.fromCharCode(rune);
        if (char.trim().isEmpty) {
          pendingSpace = hasOutput;
          continue;
        }
        if (pendingSpace) {
          buffer.write(' ');
          hasOutput = true;
          pendingSpace = false;
        }
        chunkStart ??= buffer.length;
        buffer.write(char);
        hasOutput = true;
      }
      if (chunkStart != null) {
        final chunkEnd = buffer.length;
        addStyleRange(chunkStart, chunkEnd, style);
        if (link != null) addLinkRange(chunkStart, chunkEnd, link);
      }
    }
    return (text: buffer.toString(), styles: styles, links: links);
  }
}

bool _sameStyle(BookInlineStyle a, BookInlineStyle b) =>
    a.bold == b.bold &&
    a.italic == b.italic &&
    a.underline == b.underline &&
    a.strikethrough == b.strikethrough &&
    a.code == b.code;
