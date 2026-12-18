import 'config.dart';

/// Naming rules for attachment export and UUID-based storage.
class AttachmentNames {
  AttachmentNames._();

  static final RegExp _invalidExportChars = RegExp(r'[<>:"/\\|?*\x00-\x1F]');

  static String sanitizeExtension(String raw) {
    var ext = raw.trim().toLowerCase();
    while (ext.startsWith('.')) {
      ext = ext.substring(1);
    }
    ext = ext.replaceAll(RegExp(r'[^a-z0-9_-]'), '');
    if (ext.isEmpty || ext.length > 16) {
      return 'bin';
    }
    return ext;
  }

  static String extensionOf(String fileName) {
    final dot = fileName.lastIndexOf('.');
    if (dot <= 0 || dot == fileName.length - 1) {
      return 'bin';
    }
    return sanitizeExtension(fileName.substring(dot + 1));
  }

  static String baseName(String path) {
    final normalized = path.replaceAll(r'\', '/');
    final slash = normalized.lastIndexOf('/');
    return slash == -1 ? normalized : normalized.substring(slash + 1);
  }

  /// Makes a name safe for saving to any desktop/mobile filesystem.
  static String sanitizeDisplayName(
    String rawName, {
    String fallback = 'attachment',
  }) {
    var name = baseName(rawName).trim();
    name = name.replaceAll(_invalidExportChars, '_');
    while (name.endsWith('.') || name.endsWith(' ')) {
      name = name.substring(0, name.length - 1);
    }
    if (name.isEmpty || name == '.' || name == '..') {
      return fallback;
    }
    if (name.length > 240) {
      final dot = name.lastIndexOf('.');
      final ext = dot > 0 ? name.substring(dot) : '';
      final keep = 240 - ext.length;
      name = '${name.substring(0, keep)}$ext';
    }
    return name;
  }

  static String storageExtension(String displayName, String extFromMeta) {
    if (extFromMeta.trim().isNotEmpty) {
      return sanitizeExtension(extFromMeta);
    }
    return extensionOf(displayName);
  }

  /// Suggests a non-conflicting export name among attachments of one note.
  ///
  /// Duplicate display names get suffixes: `doc.pdf`, `doc (2).pdf`, ...
  static String suggestExportName(
    AttachmentMeta target,
    Iterable<AttachmentMeta> siblings,
  ) {
    final sorted = siblings.toList()
      ..sort((a, b) {
        final aTime = a.createdAt ?? DateTime.fromMillisecondsSinceEpoch(0);
        final bTime = b.createdAt ?? DateTime.fromMillisecondsSinceEpoch(0);
        final byTime = aTime.compareTo(bTime);
        if (byTime != 0) {
          return byTime;
        }
        return a.id.compareTo(b.id);
      });

    String sanitizeFor(AttachmentMeta attachment) {
      final fallback =
          '${attachment.id}.${storageExtension(attachment.name, attachment.ext)}';
      final sanitized = sanitizeDisplayName(
        attachment.name,
        fallback: fallback,
      );
      if (sanitized.contains('.') || attachment.ext.isEmpty) {
        return sanitized;
      }
      return '$sanitized.${sanitizeExtension(attachment.ext)}';
    }

    final used = <String>{};
    for (final sibling in sorted) {
      final base = sanitizeFor(sibling);
      var candidate = base;
      var counter = 2;
      while (used.contains(candidate.toLowerCase())) {
        candidate = _withCounter(base, counter);
        counter++;
      }
      used.add(candidate.toLowerCase());
      if (sibling.id == target.id) {
        return candidate;
      }
    }
    return sanitizeFor(target);
  }

  static String _withCounter(String fileName, int counter) {
    final dot = fileName.lastIndexOf('.');
    if (dot <= 0) {
      return '$fileName ($counter)';
    }
    final stem = fileName.substring(0, dot);
    final ext = fileName.substring(dot);
    return '$stem ($counter)$ext';
  }
}
