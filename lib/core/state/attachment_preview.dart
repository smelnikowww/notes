import 'config.dart';

/// Image detection and MIME helpers for attachment previews.
class AttachmentPreviewSupport {
  AttachmentPreviewSupport._();

  static const Map<String, String> _imageMimeTypes = {
    'png': 'image/png',
    'jpg': 'image/jpeg',
    'jpeg': 'image/jpeg',
    'gif': 'image/gif',
    'webp': 'image/webp',
    'bmp': 'image/bmp',
    'heic': 'image/heic',
    'heif': 'image/heif',
    'avif': 'image/avif',
  };

  static const Map<String, String> _otherMimeTypes = {
    'pdf': 'application/pdf',
    'txt': 'text/plain',
    'md': 'text/markdown',
    'json': 'application/json',
    'zip': 'application/zip',
    '7z': 'application/x-7z-compressed',
    'doc': 'application/msword',
    'docx': 'application/vnd.openxmlformats-officedocument.wordprocessingml.document',
    'xls': 'application/vnd.ms-excel',
    'xlsx': 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
    'mp3': 'audio/mpeg',
    'mp4': 'video/mp4',
    'webm': 'video/webm',
  };

  static String _extension(AttachmentMeta meta) {
    final fromExt = meta.ext.trim().toLowerCase();
    if (fromExt.isNotEmpty) {
      return fromExt;
    }
    final name = meta.name.trim().toLowerCase();
    final dot = name.lastIndexOf('.');
    if (dot <= 0 || dot == name.length - 1) {
      return '';
    }
    return name.substring(dot + 1);
  }

  static String? imageMimeType(AttachmentMeta meta) {
    return _imageMimeTypes[_extension(meta)];
  }

  static bool isImage(AttachmentMeta meta) => imageMimeType(meta) != null;

  static String mimeType(AttachmentMeta meta) {
    final ext = _extension(meta);
    return _imageMimeTypes[ext] ??
        _otherMimeTypes[ext] ??
        'application/octet-stream';
  }
}
