/// Rules for note file names. A note is identified by its unique `*.txt` file.
class NoteName {
  NoteName._();

  static const int maxLength = 200;
  static const String extension = '.txt';

  static const Set<String> _reservedWindowsNames = {
    'con',
    'prn',
    'aux',
    'nul',
    'com1',
    'com2',
    'com3',
    'com4',
    'com5',
    'com6',
    'com7',
    'com8',
    'com9',
    'lpt1',
    'lpt2',
    'lpt3',
    'lpt4',
    'lpt5',
    'lpt6',
    'lpt7',
    'lpt8',
    'lpt9',
  };

  static final RegExp _invalidChars = RegExp(r'[<>:"/\\|?*\x00-\x1F]');

  /// Converts a user-visible title into a note file name.
  static String normalize(String rawTitle) {
    var title = rawTitle.trim();
    if (title.toLowerCase().endsWith(extension)) {
      title = title.substring(0, title.length - extension.length).trim();
    }
    return '$title$extension';
  }

  static String stem(String fileName) {
    if (fileName.toLowerCase().endsWith(extension)) {
      return fileName.substring(0, fileName.length - extension.length);
    }
    return fileName;
  }

  /// Returns null when [fileName] is a valid note file name, or an error text.
  static String? validate(String fileName) {
    if (fileName.isEmpty) {
      return 'Имя заметки не может быть пустым.';
    }
    if (!fileName.endsWith(extension)) {
      return 'Файл заметки должен иметь расширение $extension.';
    }
    final stemPart = fileName.substring(0, fileName.length - extension.length);
    if (stemPart.isEmpty) {
      return 'Имя заметки не может быть пустым.';
    }
    if (fileName.length > maxLength) {
      return 'Имя заметки слишком длинное (максимум $maxLength символов).';
    }
    if (stemPart.trim().isEmpty) {
      return 'Имя заметки не может состоять из пробелов.';
    }
    if (stemPart != stemPart.trim()) {
      return 'Имя заметки не должно начинаться или заканчиваться пробелом.';
    }
    if (stemPart.startsWith('.') || stemPart.endsWith('.')) {
      return 'Имя заметки не должно начинаться или заканчиваться точкой.';
    }
    if (_invalidChars.hasMatch(stemPart)) {
      return r'Имя заметки содержит запрещённые символы: < > : " / \ | ? *';
    }
    if (_reservedWindowsNames.contains(stemPart.toLowerCase())) {
      return 'Это имя зарезервировано системой Windows.';
    }
    return null;
  }

  static bool sameName(String a, String b) {
    return a.toLowerCase() == b.toLowerCase();
  }

  /// Validates a folder name segment (without separators).
  static String? validateFolderSegment(String name) {
    if (name.isEmpty) {
      return 'Имя папки не может быть пустым.';
    }
    if (name.length > maxLength) {
      return 'Имя папки слишком длинное (максимум $maxLength символов).';
    }
    if (name.trim().isEmpty) {
      return 'Имя папки не может состоять из пробелов.';
    }
    if (name != name.trim()) {
      return 'Имя папки не должно начинаться или заканчиваться пробелом.';
    }
    if (name.startsWith('.') || name.endsWith('.')) {
      return 'Имя папки не должно начинаться или заканчиваться точкой.';
    }
    if (_invalidChars.hasMatch(name)) {
      return r'Имя папки содержит запрещённые символы: < > : " / \ | ? *';
    }
    if (_reservedWindowsNames.contains(name.toLowerCase())) {
      return 'Это имя зарезервировано системой Windows.';
    }
    return null;
  }
}
