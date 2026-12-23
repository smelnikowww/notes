import 'dart:convert';
import 'dart:typed_data';

import 'package:enough_convert/enough_convert.dart';
import 'package:image/image.dart' as img;

import 'book_models.dart';

String decodeXmlBytes(Uint8List bytes) {
  if (bytes.length >= 3 &&
      bytes[0] == 0xEF &&
      bytes[1] == 0xBB &&
      bytes[2] == 0xBF) {
    return utf8.decode(bytes.sublist(3), allowMalformed: true);
  }
  final head = latin1
      .decode(
        bytes.length > 1024 ? bytes.sublist(0, 1024) : bytes,
        allowInvalid: true,
      )
      .toLowerCase();
  final encMatch =
      RegExp(r'''encoding\s*=\s*["']([^"']+)["']''').firstMatch(head) ??
      RegExp(r'<encoding>\s*([^<\s]+)\s*</encoding>').firstMatch(head);
  final encoding = encMatch?.group(1)?.trim().toLowerCase();
  if (encoding == 'windows-1251' ||
      encoding == 'cp1251' ||
      encoding == 'win-1251') {
    return const Windows1251Codec(allowInvalid: true).decode(bytes);
  }
  if (encoding == 'windows-1252' || encoding == 'cp1252') {
    return const Windows1252Codec(allowInvalid: true).decode(bytes);
  }
  return utf8.decode(bytes, allowMalformed: true);
}

String detectImageMime(Uint8List bytes, {String? fallbackName}) {
  if (bytes.length >= 8 &&
      bytes[0] == 0x89 &&
      bytes[1] == 0x50 &&
      bytes[2] == 0x4E &&
      bytes[3] == 0x47) {
    return 'image/png';
  }
  if (bytes.length >= 3 &&
      bytes[0] == 0xFF &&
      bytes[1] == 0xD8 &&
      bytes[2] == 0xFF) {
    return 'image/jpeg';
  }
  if (bytes.length >= 6 &&
      bytes[0] == 0x47 &&
      bytes[1] == 0x49 &&
      bytes[2] == 0x46) {
    return 'image/gif';
  }
  if (bytes.length >= 12 &&
      bytes[0] == 0x52 &&
      bytes[1] == 0x49 &&
      bytes[2] == 0x46 &&
      bytes[3] == 0x46 &&
      bytes[8] == 0x57 &&
      bytes[9] == 0x45 &&
      bytes[10] == 0x42 &&
      bytes[11] == 0x50) {
    return 'image/webp';
  }
  if (bytes.length >= 2 && bytes[0] == 0x42 && bytes[1] == 0x4D) {
    return 'image/bmp';
  }
  final name = (fallbackName ?? '').toLowerCase();
  if (name.endsWith('.jpg') || name.endsWith('.jpeg')) {
    return 'image/jpeg';
  }
  if (name.endsWith('.png')) return 'image/png';
  if (name.endsWith('.gif')) return 'image/gif';
  if (name.endsWith('.webp')) return 'image/webp';
  return 'application/octet-stream';
}

String imageExtForMime(String mime) {
  switch (mime) {
    case 'image/jpeg':
      return 'jpg';
    case 'image/png':
      return 'png';
    case 'image/gif':
      return 'gif';
    case 'image/webp':
      return 'webp';
    case 'image/bmp':
      return 'bmp';
    default:
      return 'bin';
  }
}

({int width, int height, String mime})? inspectImage(Uint8List bytes) {
  if (bytes.isEmpty) return null;
  final mime = detectImageMime(bytes);
  if (!mime.startsWith('image/')) return null;
  try {
    final decoded = img.decodeImage(bytes);
    if (decoded == null || decoded.width <= 0 || decoded.height <= 0) {
      return null;
    }
    return (width: decoded.width, height: decoded.height, mime: mime);
  } catch (_) {
    return null;
  }
}

BookBlock? imageBlockFromBytes(
  Uint8List bytes, {
  String? fallbackName,
  String? alt,
}) {
  final info = inspectImage(bytes);
  if (info == null) return null;
  return BookBlock(
    type: BookBlockType.image,
    imageBytes: bytes,
    imageMime: info.mime,
    imageWidth: info.width,
    imageHeight: info.height,
    alt: alt,
  );
}

String normalizeZipPath(String path) {
  final normalized = path.replaceAll(r'\', '/');
  final parts = <String>[];
  for (final part in normalized.split('/')) {
    if (part.isEmpty || part == '.') continue;
    if (part == '..') {
      if (parts.isNotEmpty) parts.removeLast();
      continue;
    }
    parts.add(part);
  }
  return parts.join('/');
}

String resolveZipRelative(String baseFile, String href) {
  var clean = href.trim();
  final hash = clean.indexOf('#');
  if (hash != -1) clean = clean.substring(0, hash);
  final query = clean.indexOf('?');
  if (query != -1) clean = clean.substring(0, query);
  try {
    clean = Uri.decodeComponent(clean);
  } catch (_) {
    // Keep raw path if percent-decoding fails.
  }
  if (clean.startsWith('/')) return normalizeZipPath(clean);
  final baseSlash = baseFile.lastIndexOf('/');
  final baseDir = baseSlash == -1 ? '' : baseFile.substring(0, baseSlash);
  return normalizeZipPath(baseDir.isEmpty ? clean : '$baseDir/$clean');
}

String dirnameOf(String path) {
  final slash = path.lastIndexOf('/');
  return slash == -1 ? '' : path.substring(0, slash);
}

String decodeTextBytes(Uint8List bytes) {
  if (bytes.length >= 3 &&
      bytes[0] == 0xEF &&
      bytes[1] == 0xBB &&
      bytes[2] == 0xBF) {
    return utf8.decode(bytes.sublist(3), allowMalformed: true);
  }
  return utf8.decode(bytes, allowMalformed: true);
}

String detectXmlEncoding(Uint8List bytes) {
  final head = latin1
      .decode(
        bytes.length > 512 ? bytes.sublist(0, 512) : bytes,
        allowInvalid: true,
      )
      .toLowerCase();
  final match = RegExp(r'''encoding\s*=\s*["']([^"']+)["']''').firstMatch(head);
  return match?.group(1)?.toLowerCase() ?? 'utf-8';
}
