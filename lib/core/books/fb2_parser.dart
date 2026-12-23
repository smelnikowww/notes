import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:xml/xml.dart';

import 'book_models.dart';
import 'book_utils.dart';

/// Parser for FB2 and zipped FB2 (`*.fb2.zip`) books.
class Fb2Parser {
  Fb2Parser._();

  static ParsedBook parse(Uint8List rawBytes, {String? fileName}) {
    var bytes = rawBytes;
    var ext = 'fb2';
    final lowerName = (fileName ?? '').toLowerCase();
    final isZip =
        lowerName.endsWith('.zip') ||
        (bytes.length >= 4 && bytes[0] == 0x50 && bytes[1] == 0x4B);
    if (isZip) {
      try {
        final archive = ZipDecoder().decodeBytes(bytes);
        ArchiveFile? fb2File;
        for (final file in archive.files) {
          if (!file.isFile) continue;
          if (file.name.toLowerCase().endsWith('.fb2')) {
            fb2File = file;
            break;
          }
        }
        if (fb2File == null) {
          throw const BookParseException('В ZIP-архиве нет файла FB2.');
        }
        if (fb2File.size > 200 * 1024 * 1024) {
          throw const BookParseException('Файл FB2 слишком большой.');
        }
        bytes = Uint8List.fromList(List<int>.from(fb2File.content as List));
        ext = 'fb2.zip';
      } on BookParseException {
        rethrow;
      } catch (_) {
        throw const BookParseException('Не удалось открыть FB2.ZIP.');
      }
    }

    final String xmlText;
    try {
      xmlText = decodeXmlBytes(bytes);
    } catch (_) {
      throw const BookParseException('Не удалось определить кодировку FB2.');
    }

    final XmlDocument document;
    try {
      document = XmlDocument.parse(xmlText);
    } catch (_) {
      throw const BookParseException('FB2 содержит некорректный XML.');
    }
    final root = document.rootElement;
    if (root.name.local.toLowerCase() != 'fictionbook') {
      throw const BookParseException('Файл не является FB2.');
    }

    final binaries = <String, Uint8List>{};
    for (final element in _elements(root, 'binary')) {
      final id = _attr(element, 'id');
      if (id == null || id.isEmpty) continue;
      final content = _allText(element).replaceAll(RegExp(r'\s+'), '');
      if (content.isEmpty) continue;
      try {
        binaries[id] = Uint8List.fromList(base64Decode(content));
      } catch (_) {
        // Ignore malformed binary resources; text remains readable.
      }
    }

    final description = _first(root, 'description');
    final titleInfo = description == null
        ? null
        : _first(description, 'title-info');
    final title = titleInfo == null
        ? ''
        : _elementText(_first(titleInfo, 'book-title')).trim();
    final authorParts = <String>[];
    if (titleInfo != null) {
      for (final author in _elements(titleInfo, 'author')) {
        final parts = <String>[
          _elementText(_first(author, 'first-name')).trim(),
          _elementText(_first(author, 'middle-name')).trim(),
          _elementText(_first(author, 'last-name')).trim(),
        ].where((part) => part.isNotEmpty).toList();
        if (parts.isNotEmpty) {
          authorParts.add(parts.join(' '));
        } else {
          final nickname = _elementText(_first(author, 'nickname')).trim();
          if (nickname.isNotEmpty) authorParts.add(nickname);
        }
      }
    }
    final language = titleInfo == null
        ? ''
        : _elementText(_first(titleInfo, 'lang')).trim();

    Uint8List? coverBytes;
    if (titleInfo != null) {
      final coverpage = _first(titleInfo, 'coverpage');
      if (coverpage != null) {
        final image = _first(coverpage, 'image');
        final href = image == null ? null : _attr(image, 'href');
        if (href != null) {
          final id = href.startsWith('#') ? href.substring(1) : href;
          coverBytes = binaries[id];
        }
      }
    }
    String? coverExt;
    if (coverBytes != null && coverBytes.isNotEmpty) {
      final mime = detectImageMime(coverBytes);
      if (mime.startsWith('image/')) {
        coverExt = imageExtForMime(mime);
      } else {
        coverBytes = null;
      }
    } else {
      coverBytes = null;
    }

    final chapters = <BookChapter>[];
    final bodies = root.childElements
        .where((element) => element.name.local.toLowerCase() == 'body')
        .toList();
    for (final body in bodies) {
      final isNotes = (_attr(body, 'name') ?? '').toLowerCase() == 'notes';
      final sections = body.childElements
          .where((element) => element.name.local.toLowerCase() == 'section')
          .toList();
      if (sections.isEmpty) {
        final blocks = _parseBlocks(body, binaries);
        if (blocks.isNotEmpty) {
          chapters.add(
            BookChapter(
              title: isNotes ? 'Примечания' : 'Текст',
              blocks: blocks,
            ),
          );
        }
        continue;
      }
      for (final section in sections) {
        _parseSection(section, binaries, chapters, isNotes: isNotes);
      }
    }
    final nonEmptyChapters = chapters
        .where((chapter) => chapter.blocks.isNotEmpty)
        .toList();
    if (nonEmptyChapters.isEmpty) {
      throw const BookParseException('В книге FB2 не найден текст.');
    }
    final fallbackTitle = (fileName ?? '')
        .replaceAll(RegExp(r'\.fb2(\.zip)?$', caseSensitive: false), '')
        .trim();
    return ParsedBook(
      format: 'fb2',
      ext: ext,
      title: title.isNotEmpty
          ? title
          : (fallbackTitle.isNotEmpty ? fallbackTitle : 'Без названия'),
      author: authorParts.join(', '),
      language: language,
      chapters: nonEmptyChapters,
      coverBytes: coverBytes,
      coverExt: coverExt,
    );
  }

  static void _parseSection(
    XmlElement section,
    Map<String, Uint8List> binaries,
    List<BookChapter> chapters, {
    required bool isNotes,
    int depth = 0,
  }) {
    final titleEl = section.childElements
        .where((element) => element.name.local.toLowerCase() == 'title')
        .firstOrNull;
    final titleData = titleEl == null ? null : _parseTitle(titleEl);
    final title = titleData?.text ?? '';
    final blocks = _parseBlocks(section, binaries, skipTitle: true);
    if (title.isNotEmpty || blocks.isNotEmpty) {
      final chapterTitle = title.isNotEmpty
          ? (isNotes ? 'Примечания: $title' : title)
          : (isNotes
                ? 'Примечания ${chapters.length + 1}'
                : 'Глава ${chapters.length + 1}');
      final blocksWithTitle = <BookBlock>[
        if (title.isNotEmpty &&
            !(blocks.isNotEmpty &&
                blocks.first.type == BookBlockType.heading &&
                blocks.first.text.trim() == title.trim()))
          BookBlock(
            type: BookBlockType.heading,
            text: title,
            styles: titleData!.styles,
            links: titleData.links,
            level: 1,
          ),
        ...blocks,
      ];
      chapters.add(
        BookChapter(
          title: chapterTitle,
          blocks: blocksWithTitle,
          anchor: _attr(section, 'id'),
        ),
      );
    }
    for (final child in section.childElements) {
      if (child.name.local.toLowerCase() == 'section' && depth < 16) {
        _parseSection(
          child,
          binaries,
          chapters,
          isNotes: isNotes,
          depth: depth + 1,
        );
      }
    }
  }

  static ({
    String text,
    List<BookInlineStyleRange> styles,
    List<BookLinkRange> links,
  })
  _parseTitle(XmlElement titleEl) {
    final builder = InlineTextBuilder();
    final children = titleEl.children;
    for (var i = 0; i < children.length; i++) {
      final child = children[i];
      if (child is XmlText) {
        builder.addText(child.value, BookInlineStyle.none);
      } else if (child is XmlElement) {
        _collectInline(child, const BookInlineStyle(), builder);
        if (i < children.length - 1) {
          builder.addText(' ', BookInlineStyle.none);
        }
      }
    }
    return builder.build();
  }

  static List<BookBlock> _parseBlocks(
    XmlElement container,
    Map<String, Uint8List> binaries, {
    bool skipTitle = false,
  }) {
    final blocks = <BookBlock>[];
    for (final child in container.childElements) {
      final tag = child.name.local.toLowerCase();
      if (skipTitle && tag == 'title') continue;
      switch (tag) {
        case 'p':
          final parsed = _parseParagraph(
            child,
            BookInlineStyle.none,
            anchor: _attr(child, 'id'),
          );
          if (parsed != null) blocks.add(parsed);
        case 'subtitle':
          final parsed = _parseParagraph(
            child,
            const BookInlineStyle(bold: true),
            anchor: _attr(child, 'id'),
          );
          if (parsed != null) {
            blocks.add(
              BookBlock(
                type: BookBlockType.heading,
                text: parsed.text,
                styles: parsed.styles,
                links: parsed.links,
                level: 2,
                anchor: parsed.anchor,
              ),
            );
          }
        case 'empty-line':
          blocks.add(const BookBlock(type: BookBlockType.spacer));
        case 'poem':
          for (final stanza in child.childElements) {
            final stanzaTag = stanza.name.local.toLowerCase();
            if (stanzaTag == 'v') {
              final parsed = _parseParagraph(stanza, BookInlineStyle.none);
              if (parsed != null) blocks.add(parsed);
            } else if (stanzaTag == 'stanza' ||
                stanzaTag == 'title' ||
                stanzaTag == 'subtitle') {
              for (final v in stanza.childElements) {
                if (v.name.local.toLowerCase() == 'v') {
                  final parsed = _parseParagraph(v, BookInlineStyle.none);
                  if (parsed != null) blocks.add(parsed);
                } else if (v.name.local.toLowerCase() == 'p') {
                  final parsed = _parseParagraph(v, BookInlineStyle.none);
                  if (parsed != null) blocks.add(parsed);
                }
              }
            }
          }
        case 'cite':
        case 'epigraph':
          for (final el in child.childElements) {
            final t = el.name.local.toLowerCase();
            if (t == 'p') {
              final parsed = _parseParagraph(
                el,
                const BookInlineStyle(italic: true),
              );
              if (parsed != null) {
                blocks.add(
                  BookBlock(
                    type: BookBlockType.quote,
                    text: parsed.text,
                    styles: parsed.styles,
                    links: parsed.links,
                    level: 1,
                  ),
                );
              }
            } else if (t == 'v') {
              final parsed = _parseParagraph(
                el,
                const BookInlineStyle(italic: true),
              );
              if (parsed != null) {
                blocks.add(
                  BookBlock(
                    type: BookBlockType.quote,
                    text: parsed.text,
                    styles: parsed.styles,
                    links: parsed.links,
                    level: 1,
                  ),
                );
              }
            }
          }
        case 'image':
          final href = _attr(child, 'href');
          if (href != null && href.isNotEmpty) {
            final id = href.startsWith('#') ? href.substring(1) : href;
            final bytes = binaries[id];
            if (bytes != null) {
              final block = imageBlockFromBytes(bytes, fallbackName: id);
              if (block != null) blocks.add(block);
            }
          }
        case 'table':
          for (final tr in _elements(child, 'tr')) {
            for (final cell in tr.childElements) {
              final cellTag = cell.name.local.toLowerCase();
              if (cellTag == 'td' || cellTag == 'th') {
                final parsed = _parseParagraph(cell, BookInlineStyle.none);
                if (parsed != null) blocks.add(parsed);
              }
            }
          }
        default:
          if (tag == 'section') continue;
      }
    }
    return blocks;
  }

  static BookBlock? _parseParagraph(
    XmlElement element,
    BookInlineStyle baseStyle, {
    String? anchor,
  }) {
    final builder = InlineTextBuilder();
    _collectInline(element, baseStyle, builder);
    final built = builder.build();
    if (built.text.isEmpty) return null;
    return BookBlock(
      type: BookBlockType.paragraph,
      text: built.text,
      styles: built.styles,
      links: built.links,
      anchor: anchor,
    );
  }

  static void _collectInline(
    XmlElement element,
    BookInlineStyle style,
    InlineTextBuilder builder, {
    String? link,
  }) {
    for (final child in element.children) {
      if (child is XmlText) {
        builder.addText(child.value, style, link: link);
      } else if (child is XmlElement) {
        final tag = child.name.local.toLowerCase();
        var nextStyle = style;
        var nextLink = link;
        switch (tag) {
          case 'emphasis':
          case 'i':
            nextStyle = style.merge(const BookInlineStyle(italic: true));
          case 'strong':
          case 'b':
            nextStyle = style.merge(const BookInlineStyle(bold: true));
          case 'strikethrough':
          case 's':
          case 'strike':
            nextStyle = style.merge(const BookInlineStyle(strikethrough: true));
          case 'u':
          case 'underline':
            nextStyle = style.merge(const BookInlineStyle(underline: true));
          case 'code':
            nextStyle = style.merge(const BookInlineStyle(code: true));
          case 'a':
            final href = _attr(child, 'href');
            if (href != null && href.trim().isNotEmpty) {
              nextLink = href.trim();
            }
          case 'image':
            continue;
        }
        _collectInline(child, nextStyle, builder, link: nextLink);
      }
    }
  }

  static Iterable<XmlElement> _elements(XmlElement root, String name) {
    final lower = name.toLowerCase();
    return root.descendantElements.where(
      (element) => element.name.local.toLowerCase() == lower,
    );
  }

  static XmlElement? _first(XmlElement root, String name) {
    final lower = name.toLowerCase();
    for (final element in root.childElements) {
      if (element.name.local.toLowerCase() == lower) return element;
    }
    return null;
  }

  static String? _attr(XmlElement element, String localName) {
    final lower = localName.toLowerCase();
    for (final attr in element.attributes) {
      if (attr.name.local.toLowerCase() == lower) return attr.value;
    }
    return null;
  }

  static String _allText(XmlElement element) {
    final buffer = StringBuffer();
    void visit(XmlNode node) {
      if (node is XmlText) {
        buffer.write(node.value);
      } else if (node is XmlElement) {
        for (final child in node.children) {
          visit(child);
        }
      }
    }

    for (final child in element.children) {
      visit(child);
    }
    return buffer.toString();
  }

  static String _elementText(XmlElement? element) {
    if (element == null) return '';
    return _allText(element).replaceAll(RegExp(r'\s+'), ' ').trim();
  }
}
