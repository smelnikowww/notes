/// Fixed layout of the encrypted notes archive.
///
/// All paths are relative to the archive root. There is no top-level folder.
class ArchiveLayout {
  ArchiveLayout._();

  static const String archiveExtension = '.7z';
  static const String defaultArchiveName = 'Заметки.7z';
  static const String configFileName = 'config.json';
  static const String readmeFileName = 'README.md';
  static const String notesExtension = '.txt';
  static const String attachmentsDirName = 'Вложения';
  static const String attachmentExtensionSeparator = '.';

  static const Set<String> reservedNames = {configFileName, readmeFileName};

  static bool isReserved(String path) => reservedNames.contains(path);

  static bool isNotePath(String path) {
    return !path.contains('/') &&
        !path.contains(r'\') &&
        path.toLowerCase().endsWith(notesExtension) &&
        path.length > notesExtension.length;
  }

  static bool isAttachmentPath(String path) {
    final prefix = '$attachmentsDirName/';
    if (!path.startsWith(prefix)) {
      return false;
    }
    final name = path.substring(prefix.length);
    if (name.isEmpty || name.contains('/') || name.contains(r'\')) {
      return false;
    }
    final dot = name.lastIndexOf(attachmentExtensionSeparator);
    return dot > 0 && dot < name.length - 1;
  }
}
