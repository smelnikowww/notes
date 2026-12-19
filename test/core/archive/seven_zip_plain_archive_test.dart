import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:notes/core/archive/archive_errors.dart';
import 'package:notes/core/archive/seven_zip.dart';
import 'package:notes/core/archive/seven_zip_locator.dart';

const _password = 'Plain-Archive-Test-Password-2026!';

void main() {
  String? sevenZip;
  try {
    sevenZip = SevenZipLocator(environment: Platform.environment).locate();
  } on ArchiveException {
    sevenZip = null;
  }

  test('creates and verifies plain archive from files and folders', () async {
    if (sevenZip == null) {
      markTestSkipped('7z is not installed');
      return;
    }
    final temp = await Directory.systemTemp.createTemp('notes_plain_');
    addTearDown(() => temp.delete(recursive: true));
    final file1 = File('${temp.path}/one.txt')..writeAsStringSync('one');
    final dir = Directory('${temp.path}/folder')..createSync();
    File('${dir.path}/two.txt').writeAsStringSync('two');
    final archive = File('${temp.path}/plain.7z');
    final service = SevenZipService(executable: sevenZip!);

    await service.createArchiveFromPaths(
      sourcePaths: [file1.path, dir.path],
      outputFile: archive,
      password: null,
    );

    expect(await service.archiveNeedsPassword(archive: archive), isFalse);
    final report = await service.verifyPlainArchive(archive: archive);
    expect(report.nonEmptyFileCount, 2);
    final listing = await service.inspectArchive(
      archive: archive,
      password: null,
    );
    final paths = listing.entries.map((e) => e.path).toSet();
    expect(paths, containsAll(['one.txt', 'folder', 'folder/two.txt']));
    // Plain archive must not pass the encrypted-notes pipeline.
    await expectLater(
      service.verifyArchive(archive: archive, password: _password),
      throwsA(isA<ArchiveException>()),
    );
  });

  test(
    'creates encrypted archive from paths and detects password requirement',
    () async {
      if (sevenZip == null) {
        markTestSkipped('7z is not installed');
        return;
      }
      final temp = await Directory.systemTemp.createTemp('notes_plain_enc_');
      addTearDown(() => temp.delete(recursive: true));
      final file1 = File('${temp.path}/one.txt')..writeAsStringSync('one');
      final file2 = File('${temp.path}/two.txt')..writeAsStringSync('two');
      final archive = File('${temp.path}/enc.7z');
      final service = SevenZipService(executable: sevenZip!);

      await service.createArchiveFromPaths(
        sourcePaths: [file1.path, file2.path],
        outputFile: archive,
        password: _password,
      );

      expect(await service.archiveNeedsPassword(archive: archive), isTrue);
      final report = await service.verifyArchive(
        archive: archive,
        password: _password,
      );
      expect(report.nonEmptyFileCount, 2);
      await expectLater(
        service.testArchive(archive: archive, password: 'wrong'),
        throwsA(
          isA<ArchiveException>().having(
            (e) => e.code,
            'code',
            ArchiveErrorCode.wrongPasswordOrCorrupt,
          ),
        ),
      );
      await expectLater(
        service.testArchive(archive: archive, password: null),
        throwsA(isA<ArchiveException>()),
      );
    },
  );

  test(
    'extracts plain archive without password and encrypted with password',
    () async {
      if (sevenZip == null) {
        markTestSkipped('7z is not installed');
        return;
      }
      final temp = await Directory.systemTemp.createTemp(
        'notes_plain_extract_',
      );
      addTearDown(() => temp.delete(recursive: true));
      final source = Directory('${temp.path}/source')..createSync();
      File('${source.path}/a.txt').writeAsStringSync('alpha');
      File('${source.path}/b.txt').writeAsStringSync('beta');
      final service = SevenZipService(executable: sevenZip!);

      final plain = File('${temp.path}/plain.7z');
      await service.createArchiveFromPaths(
        sourcePaths: [source.path],
        outputFile: plain,
      );
      final outPlain = Directory('${temp.path}/out_plain');
      await service.extractArchive(
        archive: plain,
        destination: outPlain,
        password: null,
      );
      expect(File('${outPlain.path}/source/a.txt').readAsStringSync(), 'alpha');

      final encrypted = File('${temp.path}/encrypted.7z');
      await service.createArchiveFromPaths(
        sourcePaths: [source.path],
        outputFile: encrypted,
        password: _password,
      );
      final outEnc = Directory('${temp.path}/out_enc');
      await expectLater(
        service.extractArchive(
          archive: encrypted,
          destination: outEnc,
          password: 'wrong',
        ),
        throwsA(isA<ArchiveException>()),
      );
      await service.extractArchive(
        archive: encrypted,
        destination: outEnc,
        password: _password,
      );
      expect(File('${outEnc.path}/source/b.txt').readAsStringSync(), 'beta');
    },
  );

  test('rejects empty password and missing source paths', () async {
    if (sevenZip == null) {
      markTestSkipped('7z is not installed');
      return;
    }
    final temp = await Directory.systemTemp.createTemp('notes_plain_bad_');
    addTearDown(() => temp.delete(recursive: true));
    final service = SevenZipService(executable: sevenZip!);
    final out = File('${temp.path}/out.7z');

    await expectLater(
      service.createArchiveFromPaths(
        sourcePaths: ['${temp.path}/missing'],
        outputFile: out,
      ),
      throwsA(
        isA<ArchiveException>().having(
          (e) => e.code,
          'code',
          ArchiveErrorCode.ioFailure,
        ),
      ),
    );
    final existing = File('${temp.path}/exists.txt')..writeAsStringSync('x');
    await expectLater(
      service.createArchiveFromPaths(
        sourcePaths: [existing.path],
        outputFile: out,
        password: '',
      ),
      throwsA(
        isA<ArchiveException>().having(
          (e) => e.code,
          'code',
          ArchiveErrorCode.invalidPassword,
        ),
      ),
    );
  });
}
