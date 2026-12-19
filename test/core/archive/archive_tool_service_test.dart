import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:notes/core/archive/archive_errors.dart';
import 'package:notes/core/archive/archive_tool_models.dart';
import 'package:notes/core/archive/archive_tool_service.dart';
import 'package:notes/core/archive/seven_zip.dart';
import 'package:notes/core/archive/seven_zip_locator.dart';

const _password = 'Tool-Service-Password-2026!';

void main() {
  String? sevenZip;
  try {
    sevenZip = SevenZipLocator(environment: Platform.environment).locate();
  } on ArchiveException {
    sevenZip = null;
  }

  Future<ArchiveToolService> makeTool(String tempPath) async {
    final tempRoot = Directory('$tempPath/tmp')..createSync(recursive: true);
    return ArchiveToolService(
      backend: SevenZipService(executable: sevenZip!),
      tempRoot: tempRoot,
    );
  }

  test(
    'creates plain archive, verifies it and extracts without password',
    () async {
      if (sevenZip == null) {
        markTestSkipped('7z is not installed');
        return;
      }
      final temp = await Directory.systemTemp.createTemp('notes_tool_plain_');
      addTearDown(() => temp.delete(recursive: true));
      final tool = await makeTool(temp.path);
      final file = File('${temp.path}/note.txt')..writeAsStringSync('hello');
      final folder = Directory('${temp.path}/Docs')..createSync();
      File('${folder.path}/inner.txt').writeAsStringSync('inner');
      final archive = File('${temp.path}/out/plain.7z');

      final result = await tool.createArchive(
        sources: [file, folder],
        outputFile: archive,
        password: null,
      );

      expect(await archive.exists(), isTrue);
      expect(result.report.nonEmptyFileCount, 2);
      expect(await tool.archiveNeedsPassword(archive), isFalse);

      final dest = Directory('${temp.path}/extracted');
      final plan = await tool.planExtraction(
        archive: archive,
        destinationDir: dest,
        password: null,
      );
      expect(plan.needsPassword, isFalse);
      expect(plan.hasConflicts, isFalse);
      final extracted = await tool.extractArchive(
        archive: archive,
        destinationDir: dest,
        password: null,
        policy: ArchiveConflictPolicy.overwrite,
      );
      expect(File('${dest.path}/note.txt').readAsStringSync(), 'hello');
      expect(File('${dest.path}/Docs/inner.txt').readAsStringSync(), 'inner');
      expect(
        extracted.writtenFiles,
        containsAll(['note.txt', 'Docs/inner.txt']),
      );
      // Notes archive is not touched/created.
      expect(File('${temp.path}/Заметки.7z').existsSync(), isFalse);
    },
  );

  test('creates encrypted archive and extracts with password only', () async {
    if (sevenZip == null) {
      markTestSkipped('7z is not installed');
      return;
    }
    final temp = await Directory.systemTemp.createTemp('notes_tool_enc_');
    addTearDown(() => temp.delete(recursive: true));
    final tool = await makeTool(temp.path);
    final file = File('${temp.path}/secret.txt')
      ..writeAsStringSync('top secret');
    final archive = File('${temp.path}/enc.7z');

    await tool.createArchive(
      sources: [file],
      outputFile: archive,
      password: _password,
    );
    expect(await tool.archiveNeedsPassword(archive), isTrue);

    final dest = Directory('${temp.path}/out');
    await expectLater(
      tool.planExtraction(
        archive: archive,
        destinationDir: dest,
        password: null,
      ),
      throwsA(
        isA<ArchiveToolException>().having(
          (e) => e.code,
          'code',
          ArchiveToolErrorCode.passwordRequired,
        ),
      ),
    );
    await expectLater(
      tool.planExtraction(
        archive: archive,
        destinationDir: dest,
        password: 'wrong',
      ),
      throwsA(isA<ArchiveException>()),
    );
    await tool.extractArchive(
      archive: archive,
      destinationDir: dest,
      password: _password,
      policy: ArchiveConflictPolicy.overwrite,
    );
    expect(File('${dest.path}/secret.txt').readAsStringSync(), 'top secret');
  });

  test(
    'rejects duplicate source names, output inside source and empty password',
    () async {
      if (sevenZip == null) {
        markTestSkipped('7z is not installed');
        return;
      }
      final temp = await Directory.systemTemp.createTemp('notes_tool_errors_');
      addTearDown(() => temp.delete(recursive: true));
      final tool = await makeTool(temp.path);
      final d1 = Directory('${temp.path}/a')..createSync();
      final d2 = Directory('${temp.path}/b')..createSync();
      final f1 = File('${d1.path}/same.txt')..writeAsStringSync('1');
      final f2 = File('${d2.path}/same.txt')..writeAsStringSync('2');

      await expectLater(
        tool.createArchive(
          sources: [f1, f2],
          outputFile: File('${temp.path}/x.7z'),
        ),
        throwsA(
          isA<ArchiveToolException>().having(
            (e) => e.code,
            'code',
            ArchiveToolErrorCode.duplicateSourceNames,
          ),
        ),
      );
      await expectLater(
        tool.createArchive(
          sources: [d1],
          outputFile: File('${d1.path}/inside.7z'),
        ),
        throwsA(
          isA<ArchiveToolException>().having(
            (e) => e.code,
            'code',
            ArchiveToolErrorCode.outputInsideSource,
          ),
        ),
      );
      await expectLater(
        tool.createArchive(
          sources: [f1],
          outputFile: File('${temp.path}/x.7z'),
          password: '',
        ),
        throwsA(
          isA<ArchiveToolException>().having(
            (e) => e.code,
            'code',
            ArchiveToolErrorCode.invalidPassword,
          ),
        ),
      );
    },
  );

  test(
    'handles extraction conflicts with overwrite, rename and cancel policies',
    () async {
      if (sevenZip == null) {
        markTestSkipped('7z is not installed');
        return;
      }
      final temp = await Directory.systemTemp.createTemp(
        'notes_tool_conflict_',
      );
      addTearDown(() => temp.delete(recursive: true));
      final tool = await makeTool(temp.path);
      final src = Directory('${temp.path}/src')..createSync();
      File('${src.path}/doc.txt').writeAsStringSync('new content');
      final archive = File('${temp.path}/doc.7z');
      await tool.createArchive(sources: [src], outputFile: archive);

      final dest = Directory('${temp.path}/dest')..createSync();
      Directory('${dest.path}/src').createSync();
      File('${dest.path}/src/doc.txt').writeAsStringSync('old content');

      final plan = await tool.planExtraction(
        archive: archive,
        destinationDir: dest,
        password: null,
      );
      expect(plan.conflicts, contains('src/doc.txt'));

      // Rename policy keeps old file and creates doc (2).txt.
      final renamedResult = await tool.extractArchive(
        archive: archive,
        destinationDir: dest,
        policy: ArchiveConflictPolicy.rename,
      );
      expect(
        File('${dest.path}/src/doc.txt').readAsStringSync(),
        'old content',
      );
      expect(
        File('${dest.path}/src/doc (2).txt').readAsStringSync(),
        'new content',
      );
      expect(renamedResult.renamed['src/doc.txt'], contains('doc (2).txt'));

      // Overwrite policy replaces the file.
      final overwriteResult = await tool.extractArchive(
        archive: archive,
        destinationDir: dest,
        policy: ArchiveConflictPolicy.overwrite,
      );
      expect(
        File('${dest.path}/src/doc.txt').readAsStringSync(),
        'new content',
      );
      expect(overwriteResult.overwritten, contains('src/doc.txt'));

      // Cancel policy refuses to extract.
      await expectLater(
        tool.extractArchive(
          archive: archive,
          destinationDir: dest,
          policy: ArchiveConflictPolicy.cancel,
        ),
        throwsA(
          isA<ArchiveToolException>().having(
            (e) => e.code,
            'code',
            ArchiveToolErrorCode.conflict,
          ),
        ),
      );
    },
  );
}
