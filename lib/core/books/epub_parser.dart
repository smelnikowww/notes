import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:html/dom.dart' as dom;
import 'package:html/parser.dart' as html_parser;
import 'package:xml/xml.dart';

import 'book_models.dart';
import 'book_utils.dart';

class _EpubResource {
  _EpubResource(this.files);
  final Map<String, Uint8List> files;
  final Map<String, String> _lowerIndex = {};

  Uint8List? read(String path) {
    final normalized = normalizeZipPath(path);
    final exact = files[normalized];
    if (exact != null) return exact;
    if (_lowerIndex.isEmpty) {
      for (final key in files.keys) {
        _lowerIndex[key.toLowerCase()] = key;
      }
    }
    final found = _lowerIndex[normalized.toLowerCase()];
    return found == null ? null : files[found];
  }
}

/// Parser for EPUB 2/3 books (basic XHTML content + images).
class EpubParser {
  EpubParser._();

  static const int _maxEntryBytes = 100 * 1024 * 1024;
  static const int _maxTotalBytes = 400 * 1024 * 1024;

  static ParsedBook parse(Uint8List bytes, {String? fileName}) {
    final Archive archive;
    try {
      archive = ZipDecoder().decodeBytes(bytes, verify: true);
    } catch (_) {
      throw const BookParseException('Не удалось открыть EPUB как ZIP-архив.');
    }
    final files = <String, Uint8List>{};
    var total = 0;
    for (final file in archive.files) {
      if (!file.isFile) continue;
      final normalized = normalizeZipPath(file.name);
      if (normalized.isEmpty) continue;
      if (file.size > _maxEntryBytes) {
        throw const BookParseException('Ресурс EPUB слишком большой.');
      }
      total += file.size;
      if (total > _maxTotalBytes) {
        throw const BookParseException('EPUB слишком большой для чтения.');
      }
      try {
        files[normalized] = Uint8List.fromList(
          List<int>.from(file.content as List),
        );
      } catch (_) {
        continue;
      }
    }
    final resources = _EpubResource(files);
    final mimetype = resources.read('mimetype');
    if (mimetype != null) {
      final type = decodeTextBytes(mimetype).trim();
      if (type.isNotEmpty && type != 'application/epub+zip') {
        throw const BookParseException('Файл не является EPUB.');
      }
    }

    final containerBytes = resources.read('META-INF/container.xml');
    if (containerBytes == null) {
      throw const BookParseException(
        'В EPUB отсутствует META-INF/container.xml.',
      );
    }
    final XmlDocument container;
    try {
      container = XmlDocument.parse(decodeXmlBytes(containerBytes));
    } catch (_) {
      throw const BookParseException('Повреждён container.xml в EPUB.');
    }
    String? opfPath;
    for (final element in container.descendantElements) {
      if (element.name.local.toLowerCase() == 'rootfile') {
        opfPath = _attr(element, 'full-path');
        if (opfPath != null && opfPath.isNotEmpty) break;
      }
    }
    if (opfPath == null || opfPath.isEmpty) {
      opfPath = 'OEBPS/content.opf';
    }
    opfPath = normalizeZipPath(opfPath);
    final opfBytes = resources.read(opfPath);
    if (opfBytes == null) {
      throw const BookParseException('В EPUB отсутствует OPF-файл.');
    }
    final XmlDocument opf;
    try {
      opf = XmlDocument.parse(decodeXmlBytes(opfBytes));
    } catch (_) {
      throw const BookParseException('Повреждён OPF-файл EPUB.');
    }
    final metadata = _firstNamed(opf.rootElement, 'metadata');
    final title = metadata == null
        ? ''
        : _firstDescendantText(metadata, 'title').trim();
    final authors = <String>[];
    if (metadata != null) {
      for (final element in metadata.descendantElements) {
        if (element.name.local.toLowerCase() == 'creator') {
          final value = _elementText(element).trim();
          if (value.isNotEmpty) authors.add(value);
        }
      }
    }
    final language = metadata == null
        ? ''
        : _firstDescendantText(metadata, 'language').trim();

    final manifest =
        <String, ({String href, String mediaType, String properties})>{};
    final manifestEl = _firstNamed(opf.rootElement, 'manifest');
    if (manifestEl != null) {
      for (final item in manifestEl.childElements) {
        if (item.name.local.toLowerCase() != 'item') continue;
        final id = _attr(item, 'id');
        final href = _attr(item, 'href');
        if (id == null || href == null) continue;
        manifest[id] = (
          href: href,
          mediaType: _attr(item, 'media-type') ?? '',
          properties: _attr(item, 'properties') ?? '',
        );
      }
    }

    Uint8List? coverBytes;
    String? coverExt;
    String? coverId;
    if (metadata != null) {
      for (final meta in metadata.descendantElements) {
        if (meta.name.local.toLowerCase() == 'meta' &&
            (_attr(meta, 'name') ?? '').toLowerCase() == 'cover') {
          coverId = _attr(meta, 'content');
        }
      }
    }
    String? coverHref;
    if (coverId != null && manifest.containsKey(coverId)) {
      coverHref = manifest[coverId]!.href;
    } else {
      for (final entry in manifest.values) {
        if (entry.properties.split(RegExp(r'\s+')).contains('cover-image')) {
          coverHref = entry.href;
          break;
        }
      }
    }
    if (coverHref != null) {
      final path = resolveZipRelative(opfPath, coverHref);
      final data = resources.read(path);
      if (data != null) {
        final mime = detectImageMime(data, fallbackName: coverHref);
        if (mime.startsWith('image/')) {
          coverBytes = data;
          coverExt = imageExtForMime(mime);
        }
      }
    }

    final spine = _firstNamed(opf.rootElement, 'spine');
    final spineItems = <String>[];
    if (spine != null) {
      for (final itemRef in spine.childElements) {
        if (itemRef.name.local.toLowerCase() != 'itemref') continue;
        final idref = _attr(itemRef, 'idref');
        if (idref != null && manifest.containsKey(idref)) {
          spineItems.add(idref);
        }
      }
    }
    if (spineItems.isEmpty) {
      throw const BookParseException('В EPUB не найден список глав (spine).');
    }

    final chapters = <BookChapter>[];
    for (final idref in spineItems) {
      final item = manifest[idref];
      if (item == null) continue;
      final mediaType = item.mediaType.toLowerCase();
      if (!mediaType.contains('html') && !mediaType.contains('xml')) {
        // Skip non-XHTML spine entries (images, nav docs, etc.) only if they
        // do not contain readable markup; try parsing anything that ends in
        // .xhtml/.html regardless of declared media type.
        if (!item.href.toLowerCase().endsWith('.xhtml') &&
            !item.href.toLowerCase().endsWith('.html')) {
          continue;
        }
      }
      final path = resolveZipRelative(opfPath, item.href);
      final data = resources.read(path);
      if (data == null) continue;
      final htmlText = decodeTextBytes(data);
      final dom.Document doc;
      try {
        doc = html_parser.parse(htmlText);
      } catch (_) {
        continue;
      }
      final body = doc.body;
      if (body == null) continue;
      final blocks = <BookBlock>[];
      _parseHtmlChildren(
        body,
        resources,
        path,
        blocks,
        defaultType: BookBlockType.paragraph,
      );
      if (blocks.isEmpty) continue;
      String title = '';
      for (final block in blocks) {
        if (block.type == BookBlockType.heading &&
            block.text.trim().isNotEmpty) {
          title = block.text.trim();
          break;
        }
      }
      if (title.isEmpty) {
        title = 'Глава ${chapters.length + 1}';
      }
      chapters.add(BookChapter(title: title, blocks: blocks));
    }
    if (chapters.isEmpty) {
      throw const BookParseException('В EPUB не найден читаемый текст.');
    }
    final fallbackTitle = (fileName ?? '')
        .replaceAll(RegExp(r'\.epub$', caseSensitive: false), '')
        .trim();
    return ParsedBook(
      format: 'epub',
      ext: 'epub',
      title: title.isNotEmpty
          ? title
          : (fallbackTitle.isNotEmpty ? fallbackTitle : 'Без названия'),
      author: authors.join(', '),
      language: language,
      chapters: chapters,
      coverBytes: coverBytes,
      coverExt: coverExt,
    );
  }

  static void _parseHtmlChildren(
    dom.Element parent,
    _EpubResource resources,
    String basePath,
    List<BookBlock> out, {
    required BookBlockType defaultType,
    int listLevel = 0,
    int quoteLevel = 0,
  }) {
    for (final node in parent.nodes) {
      if (node is dom.Text) {
        final text = node.data.trim();
        if (text.isNotEmpty) {
          _addInlineBlock(
            node.data,
            BookInlineStyle.none,
            out,
            defaultType,
            quoteLevel,
          );
        }
        continue;
      }
      if (node is! dom.Element) continue;
      final tag = node.localName?.toLowerCase() ?? '';
      switch (tag) {
        case 'h1':
        case 'h2':
        case 'h3':
        case 'h4':
        case 'h5':
        case 'h6':
          final level = int.parse(tag.substring(1));
          final builder = InlineTextBuilder();
          _collectHtmlInline(node, const BookInlineStyle(), builder);
          final built = builder.build();
          if (built.text.isNotEmpty) {
            out.add(
              BookBlock(
                type: BookBlockType.heading,
                text: built.text,
                styles: built.styles,
                links: built.links,
                level: level,
                anchor: node.attributes['id'],
              ),
            );
          }
        case 'p':
          final builder = InlineTextBuilder();
          _collectHtmlInline(node, const BookInlineStyle(), builder);
          final built = builder.build();
          if (built.text.isNotEmpty) {
            out.add(
              BookBlock(
                type: defaultType,
                text: built.text,
                styles: built.styles,
                links: built.links,
                level: defaultType == BookBlockType.quote ? quoteLevel : 0,
                anchor: node.attributes['id'],
              ),
            );
          }
          for (final image in node.children.where(
            (el) => el.localName?.toLowerCase() == 'img',
          )) {
            final block = _imageBlockFromHtml(image, resources, basePath);
            if (block != null) out.add(block);
          }
        case 'div':
        case 'section':
        case 'article':
        case 'main':
        case 'header':
        case 'footer':
          final hasBlockChildren = node.nodes.any(
            (child) =>
                child is dom.Element &&
                _isBlockTag(child.localName?.toLowerCase() ?? ''),
          );
          if (hasBlockChildren) {
            _parseHtmlChildren(
              node,
              resources,
              basePath,
              out,
              defaultType: defaultType,
              listLevel: listLevel,
              quoteLevel: quoteLevel,
            );
          } else {
            final builder = InlineTextBuilder();
            _collectHtmlInline(node, const BookInlineStyle(), builder);
            final built = builder.build();
            if (built.text.isNotEmpty) {
              out.add(
                BookBlock(
                  type: defaultType,
                  text: built.text,
                  styles: built.styles,
                  level: defaultType == BookBlockType.quote ? quoteLevel : 0,
                ),
              );
            }
          }
        case 'blockquote':
          _parseHtmlChildren(
            node,
            resources,
            basePath,
            out,
            defaultType: BookBlockType.quote,
            listLevel: listLevel,
            quoteLevel: quoteLevel + 1,
          );
        case 'ul':
        case 'ol':
          var index = 1;
          for (final li in node.children.where(
            (el) => el.localName?.toLowerCase() == 'li',
          )) {
            final builder = InlineTextBuilder();
            _collectHtmlInline(li, const BookInlineStyle(), builder);
            final built = builder.build();
            if (built.text.isNotEmpty) {
              out.add(
                BookBlock(
                  type: BookBlockType.listItem,
                  text: built.text,
                  styles: built.styles,
                  level: listLevel,
                  marker: tag == 'ol' ? '$index.' : '•',
                ),
              );
            }
            index++;
            for (final child in li.children) {
              final childTag = child.localName?.toLowerCase() ?? '';
              if (childTag == 'ul' || childTag == 'ol') {
                _parseHtmlChildren(
                  li,
                  resources,
                  basePath,
                  out,
                  defaultType: defaultType,
                  listLevel: listLevel + 1,
                  quoteLevel: quoteLevel,
                );
              }
            }
          }
        case 'hr':
          out.add(const BookBlock(type: BookBlockType.separator));
        case 'br':
          out.add(const BookBlock(type: BookBlockType.spacer));
        case 'img':
          final block = _imageBlockFromHtml(node, resources, basePath);
          if (block != null) out.add(block);
        case 'pre':
          final builder = InlineTextBuilder();
          _collectHtmlInline(node, const BookInlineStyle(code: true), builder);
          final built = builder.build();
          if (built.text.isNotEmpty) {
            out.add(
              BookBlock(
                type: BookBlockType.paragraph,
                text: built.text,
                styles: built.styles,
              ),
            );
          }
        case 'table':
          for (final row in node.querySelectorAll('tr')) {
            for (final cell in row.children) {
              final cellTag = cell.localName?.toLowerCase() ?? '';
              if (cellTag == 'td' || cellTag == 'th') {
                final builder = InlineTextBuilder();
                _collectHtmlInline(cell, const BookInlineStyle(), builder);
                final built = builder.build();
                if (built.text.isNotEmpty) {
                  out.add(
                    BookBlock(
                      type: BookBlockType.paragraph,
                      text: built.text,
                      styles: built.styles,
                    ),
                  );
                }
              }
            }
          }
        default:
          if (_isBlockTag(tag)) {
            _parseHtmlChildren(
              node,
              resources,
              basePath,
              out,
              defaultType: defaultType,
              listLevel: listLevel,
              quoteLevel: quoteLevel,
            );
          } else {
            final builder = InlineTextBuilder();
            _collectHtmlInline(node, const BookInlineStyle(), builder);
            final built = builder.build();
            if (built.text.isNotEmpty) {
              out.add(
                BookBlock(
                  type: defaultType,
                  text: built.text,
                  styles: built.styles,
                  level: defaultType == BookBlockType.quote ? quoteLevel : 0,
                ),
              );
            }
          }
      }
    }
  }

  static void _addInlineBlock(
    String text,
    BookInlineStyle style,
    List<BookBlock> out,
    BookBlockType type,
    int quoteLevel,
  ) {
    final builder = InlineTextBuilder()..addText(text, style);
    final built = builder.build();
    if (built.text.isEmpty) return;
    out.add(
      BookBlock(
        type: type,
        text: built.text,
        styles: built.styles,
        links: built.links,
        level: type == BookBlockType.quote ? quoteLevel : 0,
      ),
    );
  }

  static bool _isBlockTag(String tag) => const {
    'h1',
    'h2',
    'h3',
    'h4',
    'h5',
    'h6',
    'p',
    'div',
    'section',
    'article',
    'main',
    'header',
    'footer',
    'blockquote',
    'ul',
    'ol',
    'hr',
    'pre',
    'table',
    'figure',
    'figcaption',
  }.contains(tag);

  static BookBlock? _imageBlockFromHtml(
    dom.Element element,
    _EpubResource resources,
    String basePath,
  ) {
    final src = element.attributes['src']?.trim();
    if (src == null || src.isEmpty) return null;
    final path = resolveZipRelative(basePath, src);
    final bytes = resources.read(path);
    if (bytes == null) return null;
    return imageBlockFromBytes(
      bytes,
      fallbackName: src,
      alt: element.attributes['alt'],
    );
  }

  static void _collectHtmlInline(
    dom.Element element,
    BookInlineStyle style,
    InlineTextBuilder builder, {
    String? link,
  }) {
    for (final node in element.nodes) {
      if (node is dom.Text) {
        builder.addText(node.data, style, link: link);
      } else if (node is dom.Element) {
        final tag = node.localName?.toLowerCase() ?? '';
        var nextStyle = style;
        var nextLink = link;
        switch (tag) {
          case 'a':
            final href = node.attributes['href']?.trim();
            if (href != null && href.isNotEmpty) nextLink = href;
          case 'em':
          case 'i':
            nextStyle = style.merge(const BookInlineStyle(italic: true));
          case 'strong':
          case 'b':
            nextStyle = style.merge(const BookInlineStyle(bold: true));
          case 'u':
          case 'ins':
            nextStyle = style.merge(const BookInlineStyle(underline: true));
          case 's':
          case 'strike':
          case 'del':
            nextStyle = style.merge(const BookInlineStyle(strikethrough: true));
          case 'code':
          case 'kbd':
          case 'samp':
            nextStyle = style.merge(const BookInlineStyle(code: true));
          case 'br':
            builder.addText(' ', nextStyle, link: nextLink);
            continue;
          case 'img':
            continue;
        }
        _collectHtmlInline(node, nextStyle, builder, link: nextLink);
      }
    }
  }

  static XmlElement? _firstNamed(XmlElement parent, String name) {
    final lower = name.toLowerCase();
    for (final child in parent.childElements) {
      if (child.name.local.toLowerCase() == lower) return child;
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

  static String _elementText(XmlElement element) {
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

  static String _firstDescendantText(XmlElement root, String localName) {
    final lower = localName.toLowerCase();
    for (final element in root.descendantElements) {
      if (element.name.local.toLowerCase() == lower) {
        return _elementText(element);
      }
    }
    return '';
  }
}
