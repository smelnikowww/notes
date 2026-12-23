import 'dart:typed_data';

import 'package:archive/archive.dart';

import 'book_models.dart';
import 'epub_parser.dart';
import 'fb2_parser.dart';

/// Facade that selects the FB2/EPUB parser by file name or archive contents.
class BookParser {
  BookParser._();

  static String? normalizedExtForName(String fileName) {
    final lower = fileName.trim().toLowerCase();
    if (lower.endsWith('.fb2.zip')) return 'fb2.zip';
    if (lower.endsWith('.epub')) return 'epub';
    if (lower.endsWith('.fb2')) return 'fb2';
    return null;
  }

  static bool isSupportedName(String fileName) =>
      normalizedExtForName(fileName) != null;

  static ParsedBook parse(Uint8List bytes, {String? fileName}) {
    if (bytes.isEmpty) {
      throw const BookParseException('Файл книги пуст.');
    }
    final ext = normalizedExtForName(fileName ?? '');
    final isZip = bytes.length >= 4 && bytes[0] == 0x50 && bytes[1] == 0x4B;
    if (ext == 'epub') {
      return EpubParser.parse(bytes, fileName: fileName);
    }
    if (ext == 'fb2' || ext == 'fb2.zip') {
      return Fb2Parser.parse(bytes, fileName: fileName);
    }
    if (isZip) {
      try {
        final archive = ZipDecoder().decodeBytes(bytes, verify: true);
        final names = archive.files
            .where((file) => file.isFile)
            .map((file) => file.name.toLowerCase())
            .toList();
        if (names.contains('mimetype') ||
            names.any((name) => name.endsWith('.opf'))) {
          return EpubParser.parse(bytes, fileName: fileName);
        }
        if (names.any((name) => name.endsWith('.fb2'))) {
          return Fb2Parser.parse(bytes, fileName: fileName);
        }
      } catch (_) {
        // Fall through to a clear unsupported error.
      }
    }
    final head = String.fromCharCodes(
      bytes.length > 512 ? bytes.sublist(0, 512) : bytes,
    ).toLowerCase();
    if (head.contains('<fictionbook')) {
      return Fb2Parser.parse(bytes, fileName: fileName);
    }
    throw const BookParseException(
      'Неподдерживаемый формат книги. Поддерживаются FB2, FB2.ZIP и EPUB.',
    );
  }
}
