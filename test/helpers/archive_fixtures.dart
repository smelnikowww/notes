import 'dart:io';

/// Creates a root-level archive layout in [directory] following ArchiveLayout.
Future<void> createSampleStaging(Directory directory) async {
  await directory.create(recursive: true);
  await File('${directory.path}/README.md').writeAsString(
    '# Заметки\n\nМетаинформация и ТЗ-промпт для воссоздания приложения.\n',
  );
  await File('${directory.path}/config.json').writeAsString(
    '{"schema":1,"order":["Первая заметка.txt","empty.txt"],'
    '"attachments":{"550e8400-e29b-41d4-a716-446655440000":'
    '{"note":"Первая заметка.txt","name":"договор.pdf","ext":"pdf",'
    '"size":11,"sha256":"placeholder"}}}\n',
  );
  await File('${directory.path}/Первая заметка.txt')
      .writeAsString('Привет, мир!\nВторая строка.\n');
  await File('${directory.path}/empty.txt').writeAsString('');
  final attachments = Directory('${directory.path}/Вложения');
  await attachments.create(recursive: true);
  await File('${attachments.path}/550e8400-e29b-41d4-a716-446655440000.pdf')
      .writeAsBytes(List<int>.generate(64, (index) => index));
}

/// Creates a plain (unencrypted) archive using the system 7z binary.
Future<void> createUnencryptedArchive({
  required Directory sourceDirectory,
  required File targetFile,
  String sevenZip = '7z',
}) async {
  final result = await Process.run(sevenZip, [
    'a',
    '-t7z',
    '-y',
    targetFile.absolute.path,
    '.',
  ], workingDirectory: sourceDirectory.path);
  if (result.exitCode != 0) {
    throw StateError(
      'Failed to create fixture archive: ${result.stdout}\n${result.stderr}',
    );
  }
}
