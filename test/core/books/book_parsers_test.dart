import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:enough_convert/enough_convert.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:notes/core/books/book_models.dart';
import 'package:notes/core/books/book_parser.dart';
import 'package:notes/core/books/epub_parser.dart';
import 'package:notes/core/books/fb2_parser.dart';

Uint8List _pngBytes({int width = 2, int height = 3}) {
  return Uint8List.fromList(
    img.encodePng(img.Image(width: width, height: height)),
  );
}

Uint8List _zipBytes(
  Map<String, List<int>> files, {
  bool storeMimetype = false,
}) {
  final archive = Archive();
  for (final entry in files.entries) {
    final file = ArchiveFile(
      entry.key,
      entry.value.length,
      Uint8List.fromList(entry.value),
    );
    if (storeMimetype && entry.key == 'mimetype') {
      file.compress = false;
    }
    archive.addFile(file);
  }
  return Uint8List.fromList(ZipEncoder().encode(archive)!);
}

String _fb2({
  required String encoding,
  required String body,
  String? coverBinaryBase64,
}) {
  final cover = coverBinaryBase64 == null
      ? ''
      : '<binary id="cover.jpg" content-type="image/jpeg">$coverBinaryBase64</binary>';
  return '''<?xml version="1.0" encoding="$encoding"?>
<FictionBook xmlns="http://www.gribuser.ru/xml/fictionbook/2.0" xmlns:l="http://www.w3.org/1999/xlink">
<description><title-info>
<genre>sf</genre>
<author><first-name>Фрэнк</first-name><middle-name>Патрик</middle-name><last-name>Герберт</last-name></author>
<book-title>Дюна</book-title><lang>ru</lang>
<coverpage><image l:href="#cover.jpg"/></coverpage>
</title-info></description>
<body>$body</body>
$cover
</FictionBook>''';
}

void main() {
  test('parses FB2 UTF-8 book with metadata, inline styles, images and cover', () {
    final png = _pngBytes(width: 4, height: 5);
    final cover = _pngBytes(width: 1, height: 1);
    final xml =
        _fb2(
          encoding: 'utf-8',
          coverBinaryBase64: base64Encode(cover),
          body: '''
<section>
<title><p>Глава первая</p></title>
<p>Текст <emphasis>курсив</emphasis> и <strong>жирный</strong> и <strikethrough>зачёркнутый</strikethrough>.</p>
<image l:href="#pic.png"/>
<empty-line/>
<poem><stanza><v>Первая строка</v><v>Вторая строка</v></stanza></poem>
<section><title><p>Вложенная глава</p></title><p>Вложенный текст</p></section>
</section>
<section><title><p>Глава вторая</p></title><p>Второй текст</p></section>
''',
        ).replaceFirst(
          '</FictionBook>',
          '<binary id="pic.png" content-type="image/png">${base64Encode(png)}</binary></FictionBook>',
        );
    final book = Fb2Parser.parse(Uint8List.fromList(utf8.encode(xml)));
    expect(book.format, 'fb2');
    expect(book.ext, 'fb2');
    expect(book.title, 'Дюна');
    expect(book.author, 'Фрэнк Патрик Герберт');
    expect(book.language, 'ru');
    expect(book.coverBytes, cover);
    expect(book.coverExt, 'png');
    expect(book.chapters, hasLength(3));
    expect(book.chapters[0].title, 'Глава первая');
    expect(book.chapters[1].title, 'Вложенная глава');
    expect(book.chapters[2].title, 'Глава вторая');
    final blocks = book.chapters[0].blocks;
    final para = blocks.firstWhere((b) => b.type == BookBlockType.paragraph);
    expect(para.text, contains('курсив'));
    expect(para.styles.any((s) => s.style.italic), isTrue);
    expect(para.styles.any((s) => s.style.bold), isTrue);
    expect(para.styles.any((s) => s.style.strikethrough), isTrue);
    final image = blocks.firstWhere((b) => b.isImage);
    expect(image.imageWidth, 4);
    expect(image.imageHeight, 5);
    expect(image.imageMime, 'image/png');
    expect(blocks.any((b) => b.type == BookBlockType.spacer), isTrue);
    expect(
      book.chapters[0].blocks.where((b) => b.text.startsWith('Первая строка')),
      isNotEmpty,
    );
  });

  test('parses FB2 in windows-1251 and zipped FB2.ZIP', () {
    final xml = _fb2(
      encoding: 'windows-1251',
      body:
          '<section><title><p>Привет</p></title><p>Русский текст</p></section>',
    );
    final bytes = Uint8List.fromList(
      const Windows1251Codec(allowInvalid: true).encode(xml),
    );
    final book = Fb2Parser.parse(bytes, fileName: 'book.fb2');
    expect(book.title, 'Дюна');
    expect(book.chapters.first.title, 'Привет');
    expect(
      book.chapters.first.blocks
          .firstWhere((b) => b.type == BookBlockType.paragraph)
          .text,
      'Русский текст',
    );

    final zipped = _zipBytes({'book.fb2': bytes});
    final parsedZip = Fb2Parser.parse(zipped, fileName: 'book.fb2.zip');
    expect(parsedZip.ext, 'fb2.zip');
    expect(
      parsedZip.chapters.first.blocks
          .firstWhere((b) => b.type == BookBlockType.paragraph)
          .text,
      'Русский текст',
    );
  });

  test('rejects corrupt FB2 and empty/malformed input', () {
    expect(
      () => Fb2Parser.parse(Uint8List.fromList(utf8.encode('<notfb2/>'))),
      throwsA(isA<BookParseException>()),
    );
    expect(
      () =>
          Fb2Parser.parse(Uint8List.fromList(utf8.encode('<FictionBook><bad'))),
      throwsA(isA<BookParseException>()),
    );
    expect(
      () => BookParser.parse(Uint8List(0), fileName: 'a.fb2'),
      throwsA(isA<BookParseException>()),
    );
  });

  test('parses EPUB book with spine order, metadata, cover and images', () {
    final png = _pngBytes(width: 3, height: 2);
    final cover = _pngBytes(width: 1, height: 1);
    final epub = _zipBytes({
      'mimetype': utf8.encode('application/epub+zip'),
      'META-INF/container.xml': utf8.encode('''
<?xml version="1.0"?>
<container version="1.0" xmlns="urn:oasis:names:tc:opendocument:xmlns:container">
  <rootfiles><rootfile full-path="OEBPS/content.opf" media-type="application/oebps-package+xml"/></rootfiles>
</container>'''),
      'OEBPS/content.opf': utf8.encode('''
<?xml version="1.0" encoding="utf-8"?>
<package xmlns="http://www.idpf.org/2007/opf" version="3.0">
  <metadata xmlns:dc="http://purl.org/dc/elements/1.1/">
    <dc:title>Тестовая EPUB</dc:title>
    <dc:creator>Автор Один</dc:creator>
    <dc:creator>Автор Два</dc:creator>
    <dc:language>ru</dc:language>
    <meta name="cover" content="cover-img"/>
  </metadata>
  <manifest>
    <item id="cover-img" href="images/cover.png" media-type="image/png"/>
    <item id="ch1" href="Text/chapter1.xhtml" media-type="application/xhtml+xml"/>
    <item id="ch2" href="Text/chapter2.xhtml" media-type="application/xhtml+xml"/>
    <item id="pic" href="images/pic.png" media-type="image/png"/>
  </manifest>
  <spine><itemref idref="ch1"/><itemref idref="ch2"/></spine>
</package>'''),
      'OEBPS/images/cover.png': cover,
      'OEBPS/images/pic.png': png,
      'OEBPS/Text/chapter1.xhtml': utf8.encode('''
<?xml version="1.0" encoding="utf-8"?>
<html xmlns="http://www.w3.org/1999/xhtml"><body>
<h1>Первая глава</h1>
<p>Текст <em>курсив</em> и <strong>жирный</strong>.</p>
<blockquote><p>Цитата</p></blockquote>
<ul><li>Пункт один</li><li>Пункт два</li></ul>
<img src="../images/pic.png" alt="картинка"/>
</body></html>'''),
      'OEBPS/Text/chapter2.xhtml': utf8.encode(
        '''
<html><body><h2>Вторая глава</h2><p>Второй текст &amp; сущность</p><hr/></body></html>''',
      ),
    }, storeMimetype: true);
    final book = EpubParser.parse(epub, fileName: 'book.epub');
    expect(book.format, 'epub');
    expect(book.ext, 'epub');
    expect(book.title, 'Тестовая EPUB');
    expect(book.author, 'Автор Один, Автор Два');
    expect(book.language, 'ru');
    expect(book.coverBytes, cover);
    expect(book.coverExt, 'png');
    expect(book.chapters, hasLength(2));
    expect(book.chapters[0].title, 'Первая глава');
    expect(book.chapters[1].title, 'Вторая глава');
    final first = book.chapters[0].blocks;
    expect(
      first.any(
        (b) => b.type == BookBlockType.heading && b.text == 'Первая глава',
      ),
      isTrue,
    );
    final paragraph = first.firstWhere(
      (b) => b.type == BookBlockType.paragraph && b.text.contains('курсив'),
    );
    expect(paragraph.styles.any((s) => s.style.italic), isTrue);
    expect(paragraph.styles.any((s) => s.style.bold), isTrue);
    expect(
      first.any((b) => b.type == BookBlockType.quote && b.text == 'Цитата'),
      isTrue,
    );
    expect(first.where((b) => b.type == BookBlockType.listItem), hasLength(2));
    expect(first.where((b) => b.isImage), hasLength(1));
    final image = first.firstWhere((b) => b.isImage);
    expect(image.imageWidth, 3);
    expect(image.imageHeight, 2);
    expect(
      book.chapters[1].blocks.any((b) => b.text.contains('& сущность')),
      isTrue,
    );
    expect(
      book.chapters[1].blocks.any((b) => b.type == BookBlockType.separator),
      isTrue,
    );
  });

  test('BookParser detects formats and rejects unsupported files', () {
    final png = _pngBytes();
    final fb2 = Uint8List.fromList(
      utf8.encode(
        _fb2(encoding: 'utf-8', body: '<section><p>Текст</p></section>'),
      ),
    );
    expect(BookParser.normalizedExtForName('B.FB2.ZIP'), 'fb2.zip');
    expect(BookParser.isSupportedName('book.epub'), isTrue);
    expect(BookParser.isSupportedName('book.pdf'), isFalse);
    expect(BookParser.parse(fb2, fileName: 'x.fb2').format, 'fb2');
    expect(
      () => BookParser.parse(
        _zipBytes({
          'a.txt': [1, 2],
        }),
        fileName: 'x.zip',
      ),
      throwsA(isA<BookParseException>()),
    );
    expect(
      () => BookParser.parse(
        Uint8List.fromList(utf8.encode('hello')),
        fileName: 'x.epub',
      ),
      throwsA(isA<BookParseException>()),
    );
    expect(
      () => EpubParser.parse(
        _zipBytes({'mimetype': utf8.encode('text/plain')}),
        fileName: 'x.epub',
      ),
      throwsA(isA<BookParseException>()),
    );
    expect(png, isNotEmpty);
  });

  test('keeps FB2 internal note links in headings and paragraphs', () {
    final xml =
        _fb2(
          encoding: 'utf-8',
          body: '''
<section>
<title><p>Песнь первая <a type="note" l:href="#note_1">Комментарии</a></p></title>
<p>Строка песни.</p>
<p><a type="note" l:href="#note_1">Сноска</a></p>
</section>
''',
        ).replaceAll(
          '</FictionBook>',
          '<body name="notes"><title><p>Примечания</p></title><section id="note_1"><title><p>Примечание</p></title><p>Текст примечания.</p></section></body></FictionBook>',
        );
    final book = Fb2Parser.parse(Uint8List.fromList(utf8.encode(xml)));
    expect(book.chapters, hasLength(2));
    final main = book.chapters.first;
    final heading = main.blocks.first;
    expect(heading.type, BookBlockType.heading);
    expect(heading.text, contains('Комментарии'));
    final headingLink = heading.links.single;
    expect(headingLink.target, '#note_1');
    expect(
      heading.text.substring(headingLink.start, headingLink.end),
      'Комментарии',
    );
    final linkedParagraph = main.blocks.firstWhere((b) => b.text == 'Сноска');
    expect(linkedParagraph.links.single.target, '#note_1');
    final notes = book.chapters[1];
    expect(notes.title, contains('Примечания'));
    expect(notes.anchor, 'note_1');
    expect(
      notes.blocks.any((b) => b.text.contains('Текст примечания')),
      isTrue,
    );
  });
}
