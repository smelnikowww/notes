import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:notes/core/archive/archive_errors.dart';
import 'package:notes/core/archive/archive_layout.dart';
import 'package:notes/core/archive/archive_service.dart';
import 'package:notes/core/archive/seven_zip_locator.dart';
import 'package:notes/core/archive/seven_zip.dart';
import 'package:notes/core/state/book_meta.dart';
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
    await workspace.createFolder('Работа');
    await workspace.createFolder('Работа/Проекты');
    await workspace.createFolder('Пустая');
    await workspace.createNote(
      'Вложенная',
      content: 'Текст вложенной заметки\n',
      folder: 'Работа/Проекты',
    );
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

    final bookSource = File('${tempDir.path}/book.fb2')
      ..writeAsStringSync('<FictionBook/>');
    final book = await workspace.addBook(
      source: bookSource,
      ext: 'fb2',
      format: 'fb2',
      title: 'Книга в архиве',
      author: 'Автор',
      displayName: 'book.fb2',
      coverBytes: attFile.readAsBytesSync(),
      coverExt: 'jpg',
    );
    await workspace.saveBookProgress(
      book.id,
      const BookProgress(chapter: 1, block: 2, offset: 3, percent: 0.5),
    );
    await workspace.reorderItems([
      'Работа',
      'Первая.txt',
      'Пустая',
      'Работа/Проекты',
      'Вторая.txt',
      'Работа/Проекты/Вложенная.txt',
    ]);
    final archiveService = ArchiveService(SevenZipService(executable: exe));
    final backend = SevenZipService(executable: exe);
    final archive = File('${tempDir.path}/Заметки.7z');
    await workspace.saveToArchive(
      archiveService,
      archive,
      'Roundtrip-Password-2026!',
    );
    final createdListing = await backend.inspectArchive(
      archive: archive,
      password: 'Roundtrip-Password-2026!',
    );
    expect(
      createdListing.entries.every(
        (entry) =>
            entry.path == ArchiveLayout.notesRootDirName ||
            entry.path.startsWith('${ArchiveLayout.notesRootDirName}/'),
      ),
      isTrue,
    );
    expect(
      createdListing.entries.map((entry) => entry.path),
      contains(
        '${ArchiveLayout.notesRootDirName}/${ArchiveLayout.configFileName}',
      ),
    );
    expect(
      createdListing.entries.map((entry) => entry.path),
      contains(
        '${ArchiveLayout.notesRootDirName}/${ArchiveLayout.readmeFileName}',
      ),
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

    expect(extracted.orderedNotes, [
      'Первая.txt',
      'Вторая.txt',
      'Работа/Проекты/Вложенная.txt',
    ]);
    expect(extracted.orderedFolders, ['Работа', 'Пустая', 'Работа/Проекты']);
    expect(extracted.orderedItems, [
      'Работа',
      'Первая.txt',
      'Пустая',
      'Работа/Проекты',
      'Вторая.txt',
      'Работа/Проекты/Вложенная.txt',
    ]);
    expect(extracted.readNote('Первая.txt'), 'Текст первой заметки\n');
    expect(extracted.readNote('Вторая.txt'), 'Текст второй заметки\n');
    expect(
      extracted.readNote('Работа/Проекты/Вложенная.txt'),
      'Текст вложенной заметки\n',
    );
    expect(
      createdListing.entries.map((entry) => entry.path),
      contains(
        '${ArchiveLayout.notesRootDirName}/Работа/Проекты/Вложенная.txt',
      ),
    );
    expect(
      createdListing.entries.map((entry) => entry.path),
      contains('${ArchiveLayout.notesRootDirName}/Пустая'),
    );
    expect(extracted.readme, workspace.readme);
    expect(extracted.allAttachments, hasLength(2));
    final copy = await extracted.exportAttachment(
      id: meta.id,
      destinationDir: Directory('${tempDir.path}/out'),
    );
    expect(copy.readAsBytesSync(), attFile.readAsBytesSync());
    final extractedBook = extracted.book(book.id)!;
    expect(extractedBook.title, 'Книга в архиве');
    expect(extractedBook.author, 'Автор');
    expect(extractedBook.progress.chapter, 1);
    expect(extractedBook.progress.percent, 0.5);
    expect(
      await extracted.readBookBytes(book.id),
      bookSource.readAsBytesSync(),
    );
    final cover = await extracted.coverFileFor(extractedBook);
    expect(cover!.readAsBytesSync(), attFile.readAsBytesSync());
    expect(
      createdListing.entries.map((entry) => entry.path),
      contains('${ArchiveLayout.notesRootDirName}/Книги/${book.id}.fb2'),
    );
  });

  test(
    'reads legacy flat archive and writes only the wrapped layout',
    () async {
      final exe = sevenZip;
      if (exe == null) {
        markTestSkipped('7z is not installed');
        return;
      }
      final tempDir = await Directory.systemTemp.createTemp('notes_ws_legacy_');
      addTearDown(() => tempDir.delete(recursive: true));
      final staging = Directory('${tempDir.path}/staging');
      await staging.create(recursive: true);
      await File('${staging.path}/README.md')
          .writeAsString(defaultArchiveReadme);
      await File('${staging.path}/config.json').writeAsString(
        '{"schemaVersion":1,"order":["Старая.txt"],"attachments":{}}\n',
      );
      await File('${staging.path}/Старая.txt').writeAsString('legacy text');
      final backend = SevenZipService(executable: exe);
      final archiveService = ArchiveService(backend);
      final legacyArchive = File('${tempDir.path}/legacy.7z');
      await archiveService.createVerifiedArchive(
        sourceDir: staging,
        targetFile: legacyArchive,
        password: 'Legacy-Password-2026!',
      );

      final extracted = await NotesWorkspace.loadFromArchive(
        archiveService,
        archive: legacyArchive,
        destination: Directory('${tempDir.path}/state'),
        password: 'Legacy-Password-2026!',
      );
      expect(extracted.readNote('Старая.txt'), 'legacy text');

      final resaved = File('${tempDir.path}/new.7z');
      await extracted.saveToArchive(
        archiveService,
        resaved,
        'Legacy-Password-2026!',
      );
      final listing = await backend.inspectArchive(
        archive: resaved,
        password: 'Legacy-Password-2026!',
      );
      expect(
        listing.entries.every(
          (entry) =>
              entry.path == ArchiveLayout.notesRootDirName ||
              entry.path.startsWith('${ArchiveLayout.notesRootDirName}/'),
        ),
        isTrue,
      );
      final reextracted = await NotesWorkspace.loadFromArchive(
        archiveService,
        archive: resaved,
        destination: Directory('${tempDir.path}/state2'),
        password: 'Legacy-Password-2026!',
      );
      expect(reextracted.readNote('Старая.txt'), 'legacy text');
    },
  );
}
