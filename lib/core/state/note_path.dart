import 'dart:io';

import 'note_name.dart';

/// Rules and helpers for relative note/folder paths inside the workspace.
///
/// Internal paths always use `/` as a separator, regardless of the OS.
class NotePath {
  NotePath._();

  static const int maxPathLength = 500;
  static const int maxFolderDepth = 32;

  static const Set<String> _reservedTopLevelFolders = {
    'вложения',
    'книги',
    'config.json',
    'readme.md',
  };

  static bool isReservedTopLevelFolder(String segment) =>
      _reservedTopLevelFolders.contains(segment.toLowerCase());

  static String parent(String path) {
    final slash = path.lastIndexOf('/');
    return slash == -1 ? '' : path.substring(0, slash);
  }

  static String parentFolder(String path) => parent(path);

  static String baseName(String path) {
    final slash = path.lastIndexOf('/');
    return slash == -1 ? path : path.substring(slash + 1);
  }

  static String join(String folder, String name) =>
      folder.isEmpty ? name : '$folder/$name';

  static String toOsPath(String relativePath) =>
      relativePath.split('/').join(Platform.pathSeparator);

  static String fromOsPath(String relativePath) =>
      relativePath.split(Platform.pathSeparator).join('/');

  static bool isUnderFolder(String notePath, String folder) =>
      folder.isNotEmpty && notePath.startsWith('$folder/');

  static String replaceFolderPrefix(
    String path,
    String oldPrefix,
    String newPrefix,
  ) {
    if (path == oldPrefix) {
      return newPrefix;
    }
    if (path.startsWith('$oldPrefix/')) {
      return '$newPrefix${path.substring(oldPrefix.length)}';
    }
    return path;
  }

  /// Returns null when [path] is a valid folder path; empty means root.
  ///
  /// [allowBooksFolder] is used only while reading legacy archives that may
  /// still contain a user note folder named `Книги`; all mutations keep it
  /// reserved.
  static String? validateFolderPath(
    String path, {
    bool allowBooksFolder = false,
  }) {
    if (path.isEmpty) {
      return null;
    }
    if (path.length > maxPathLength) {
      return 'Путь папки слишком длинный (максимум $maxPathLength символов).';
    }
    if (path.contains(r'\')) {
      return 'Путь папки должен использовать разделитель /.';
    }
    if (path.startsWith('/') || path.endsWith('/')) {
      return 'Путь папки не должен начинаться или заканчиваться /.';
    }
    final parts = path.split('/');
    if (parts.length > maxFolderDepth) {
      return 'Слишком глубокая вложенность папок (максимум $maxFolderDepth).';
    }
    for (var i = 0; i < parts.length; i++) {
      final part = parts[i];
      if (part == '.' || part == '..') {
        return 'Путь папки не должен содержать . или ..';
      }
      final error = NoteName.validateFolderSegment(part);
      if (error != null) {
        return error;
      }
      if (i == 0 &&
          isReservedTopLevelFolder(part) &&
          !(allowBooksFolder && part.toLowerCase() == 'книги')) {
        return 'Имя папки «$part» зарезервировано на первом уровне.';
      }
    }
    return null;
  }

  /// Returns null when [path] is a valid relative note path (`*.txt`).
  static String? validateNotePath(
    String path, {
    bool allowBooksFolder = false,
  }) {
    if (path.isEmpty) {
      return 'Имя заметки не может быть пустым.';
    }
    if (path.length > maxPathLength) {
      return 'Путь заметки слишком длинный (максимум $maxPathLength символов).';
    }
    if (path.contains(r'\')) {
      return 'Путь заметки должен использовать разделитель /.';
    }
    if (path.startsWith('/') || path.endsWith('/')) {
      return 'Путь заметки не должен начинаться или заканчиваться /.';
    }
    final parts = path.split('/');
    if (parts.length - 1 > maxFolderDepth) {
      return 'Слишком глубокая вложенность папок (максимум $maxFolderDepth).';
    }
    for (var i = 0; i < parts.length; i++) {
      final part = parts[i];
      if (part.isEmpty) {
        return 'Путь заметки не должен содержать пустые сегменты.';
      }
      if (i < parts.length - 1) {
        if (part == '.' || part == '..') {
          return 'Путь заметки не должен содержать . или ..';
        }
        final error = NoteName.validateFolderSegment(part);
        if (error != null) {
          return error;
        }
        if (i == 0 &&
            isReservedTopLevelFolder(part) &&
            !(allowBooksFolder && part.toLowerCase() == 'книги')) {
          return 'Папка «$part» зарезервирована на первом уровне.';
        }
      } else {
        final error = NoteName.validate(part);
        if (error != null) {
          return error;
        }
      }
    }
    return null;
  }

  static bool samePath(String a, String b) =>
      a.toLowerCase() == b.toLowerCase();
}
