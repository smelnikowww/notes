import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:notes/core/archive/archive_errors.dart';
import 'package:notes/core/archive/archive_service.dart';
import 'package:notes/core/archive/seven_zip_locator.dart';
import 'package:notes/core/archive/seven_zip.dart';
import 'package:notes/core/state/default_readme.dart';
import 'package:notes/core/state/workspace.dart';

void main() {
  String? sevenZip;
  try {
    sevenZip = SevenZipLocator(environment: Platform.environment).locate();
  } on ArchiveException {
    sevenZip = null;
  }

  test('workspace round-trips through a verified encrypted archive', () async {
    final exe = sevenZip;
    if (exe == null) {
      markTestSkipped('7z is not installed');
      return;
    }
    final tempDir = await Directory.systemTemp.createTemp('notes_ws_archive_');
    addTearDown(() => tempDir.delete(recursive: true));

    final workspace = await NotesWorkspace.createEmpty(
      Directory('${tempDir.path}/state'),
    );
    await workspace.createNote('Первая', content: 'Текст первой заметки\n');
    await workspace.createNote('Вторая', content: 'Текст второй заметки\n');
    final attFile = File('${tempDir.path}/photo.jpg')
      ..writeAsBytesSync(List.generate(128, (i) => i));
    final meta = await workspace.addAttachment(
      note: 'Первая.txt',
      source: attFile,
      displayName: 'фото.jpg',
    );
    await workspace.addAttachment(
      note: 'Первая.txt',
      source: attFile,
      displayName: 'фото.jpg',
    );

    final archiveService = ArchiveService(SevenZipService(executable: exe));
    final archive = File('${tempDir.path}/Заметки.7z');
    await workspace.saveToArchive(
      archiveService,
      archive,
      'Roundtrip-Password-2026!',
    );

    // Simulate an outdated README written externally after load.
    File('${workspace.root.path}/README.md').writeAsStringSync('старый README');
    await workspace.saveToArchive(
      archiveService,
      archive,
      'Roundtrip-Password-2026!',
    );
    final extractedDir = Directory('${tempDir.path}/extracted');
    final extracted = await NotesWorkspace.loadFromArchive(
      archiveService,
      archive: archive,
      destination: extractedDir,
      password: 'Roundtrip-Password-2026!',
    );
    expect(
      File('${extractedDir.path}/README.md').readAsStringSync(),
      defaultArchiveReadme,
    );

    expect(extracted.orderedNotes, ['Первая.txt', 'Вторая.txt']);
    expect(extracted.readNote('Первая.txt'), 'Текст первой заметки\n');
    expect(extracted.readNote('Вторая.txt'), 'Текст второй заметки\n');
    expect(extracted.readme, workspace.readme);
    expect(extracted.allAttachments, hasLength(2));
    final copy = await extracted.exportAttachment(
      id: meta.id,
      destinationDir: Directory('${tempDir.path}/out'),
    );
    expect(copy.readAsBytesSync(), attFile.readAsBytesSync());
  });
}
