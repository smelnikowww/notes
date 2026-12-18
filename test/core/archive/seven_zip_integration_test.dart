import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:notes/core/archive/archive_errors.dart';
import 'package:notes/core/archive/archive_layout.dart';
import 'package:notes/core/archive/archive_service.dart';
import 'package:notes/core/archive/seven_zip.dart';
import 'package:notes/core/archive/seven_zip_locator.dart';

import '../../helpers/archive_fixtures.dart';

const _password = 'Integration-Test-Password-2026!';

Set<String> _findSevenZipCandidates() {
  try {
    final located = SevenZipLocator(environment: Platform.environment).locate();
    return {located};
  } on ArchiveException {
    return const {};
  }
}

void main() {
  final sevenZips = _findSevenZipCandidates();
  final executable = sevenZips.isEmpty ? null : sevenZips.first;

  group('real 7z integration', () {
    late Directory tempDir;
    late Directory staging;
    late Directory workDir;

    setUp(() async {
      if (executable == null) {
        return;
      }
      tempDir = await Directory.systemTemp.createTemp('notes_integration_');
      workDir = Directory('${tempDir.path}/work')..createSync();
      staging = Directory('${tempDir.path}/staging');
      await createSampleStaging(staging);
    });

    tearDown(() async {
      if (executable == null) {
        return;
      }
      if (await tempDir.exists()) {
        await tempDir.delete(recursive: true);
      }
    });

    test('creates root-layout archive, verifies it and extracts identical data', () async {
      if (executable == null) {
        markTestSkipped('7z is not installed');
        return;
      }
      final archive = File('${workDir.path}/Заметки.7z');
      final service = ArchiveService(SevenZipService(executable: executable));

      final report = await service.createVerifiedArchive(
        sourceDir: staging,
        targetFile: archive,
        password: _password,
      );

      expect(await archive.exists(), isTrue);
      expect(report.nonEmptyFileCount, greaterThanOrEqualTo(4));
      expect(report.methods.any((method) => method.contains('7zAES')), isTrue);

      final listing = await SevenZipService(executable: executable)
          .inspectArchive(archive: archive, password: _password);
      final paths = listing.entries.map((entry) => entry.path).toSet();
      expect(paths, contains(ArchiveLayout.readmeFileName));
      expect(paths, contains(ArchiveLayout.configFileName));
      expect(paths, contains('Первая заметка.txt'));
      expect(paths, contains('empty.txt'));
      expect(
        paths,
        contains('Вложения/550e8400-e29b-41d4-a716-446655440000.pdf'),
      );
      expect(paths.any((path) => path.startsWith('./')), isFalse);
      expect(paths.any((path) => path.startsWith('staging/')), isFalse);

      final extractDir = Directory('${tempDir.path}/extracted');
      await service.extractVerifiedArchive(
        archive: archive,
        destination: extractDir,
        password: _password,
      );
      expect(
        File('${extractDir.path}/Первая заметка.txt').readAsStringSync(),
        File('${staging.path}/Первая заметка.txt').readAsStringSync(),
      );
      expect(
        File(
          '${extractDir.path}/Вложения/550e8400-e29b-41d4-a716-446655440000.pdf',
        ).readAsBytesSync(),
        File(
          '${staging.path}/Вложения/550e8400-e29b-41d4-a716-446655440000.pdf',
        ).readAsBytesSync(),
      );

      // External 7z client opens the archive with the same password and rejects an empty one.
      final externalList = await _run7zWithStdin(executable, [
        'l',
        archive.path,
      ], '$_password\n');
      expect(externalList, 0);
      final externalNoPassword = await _run7zWithStdin(executable, [
        'l',
        archive.path,
      ], '');
      expect(externalNoPassword, isNot(0));
    });

    test('rejects wrong password without leaking it', () async {
      if (executable == null) {
        markTestSkipped('7z is not installed');
        return;
      }
      final archive = File('${workDir.path}/Заметки.7z');
      final service = ArchiveService(SevenZipService(executable: executable));
      await service.createVerifiedArchive(
        sourceDir: staging,
        targetFile: archive,
        password: _password,
      );

      final wrong = 'Definitely-Wrong-Password-12345';
      try {
        await SevenZipService(executable: executable)
            .verifyArchive(archive: archive, password: wrong);
        fail('expected failure for wrong password');
      } on ArchiveException catch (error) {
        expect(error.code, ArchiveErrorCode.wrongPasswordOrCorrupt);
        expect(error.toString(), isNot(contains(wrong)));
        expect(error.toString(), isNot(contains(_password)));
      }
    });

    test('rejects corrupted archive', () async {
      if (executable == null) {
        markTestSkipped('7z is not installed');
        return;
      }
      final archive = File('${workDir.path}/Заметки.7z');
      final service = ArchiveService(SevenZipService(executable: executable));
      await service.createVerifiedArchive(
        sourceDir: staging,
        targetFile: archive,
        password: _password,
      );

      final bytes = await archive.readAsBytes();
      bytes[bytes.length ~/ 2] ^= 0xFF;
      await archive.writeAsBytes(bytes);

      await expectLater(
        SevenZipService(executable: executable)
            .verifyArchive(archive: archive, password: _password),
        throwsA(isA<ArchiveException>()),
      );
    });

    test('rejects archive without encrypted headers', () async {
      if (executable == null) {
        markTestSkipped('7z is not installed');
        return;
      }
      final archive = File('${workDir.path}/plain.7z');
      await createUnencryptedArchive(
        sourceDirectory: staging,
        targetFile: archive,
        sevenZip: executable,
      );

      await expectLater(
        SevenZipService(executable: executable)
            .verifyArchive(archive: archive, password: _password),
        throwsA(
          isA<ArchiveException>().having(
            (error) => error.code,
            'code',
            ArchiveErrorCode.headersNotEncrypted,
          ),
        ),
      );
    });
  });

  group('SevenZipLocator', () {
    test('prefers NOTES_7Z_PATH when it points to an existing file', () {
      if (executable == null) {
        markTestSkipped('7z is not installed');
        return;
      }
      final locator = SevenZipLocator(
        environment: {SevenZipLocator.envOverrideName: executable},
      );
      expect(locator.locate(), executable);
    });

    test('reports missing NOTES_7Z_PATH target', () {
      final locator = SevenZipLocator(
        environment: {
          SevenZipLocator.envOverrideName: '/definitely/missing/7z',
        },
      );
      expect(
        locator.locate,
        throwsA(
          isA<ArchiveException>().having(
            (error) => error.code,
            'code',
            ArchiveErrorCode.sevenZipNotFound,
          ),
        ),
      );
    });

    test('finds bundled binary before system PATH', () {
      if (executable == null) {
        markTestSkipped('7z is not installed');
        return;
      }
      final tempDir = Directory.systemTemp.createTempSync('notes_bundle_');
      addTearDown(() => tempDir.deleteSync(recursive: true));
      final name = Platform.isWindows ? '7z.exe' : '7z';
      final bundled = File('${tempDir.path}/$name');
      bundled.writeAsBytesSync(const [1, 2, 3]);
      final locator = SevenZipLocator(
        environment: const {},
        bundledDirectory: tempDir.path,
        systemCandidates: const ['does-not-exist'],
      );
      expect(locator.locate(), bundled.path);
    });

    test('finds binary from PATH', () {
      if (executable == null) {
        markTestSkipped('7z is not installed');
        return;
      }
      final dir = File(executable).parent.path;
      final locator = SevenZipLocator(
        environment: {'PATH': dir},
        systemCandidates: const ['7z'],
      );
      expect(locator.locate(), executable);
    });

    test('throws clear error when nothing is found', () {
      final locator = SevenZipLocator(
        environment: const {'PATH': ''},
        systemCandidates: const ['nope'],
      );
      expect(
        locator.locate,
        throwsA(
          isA<ArchiveException>().having(
            (error) => error.code,
            'code',
            ArchiveErrorCode.sevenZipNotFound,
          ),
        ),
      );
    });
  });
}

Future<int> _run7zWithStdin(
  String executable,
  List<String> args,
  String stdinText,
) async {
  final process = await Process.start(executable, args);
  if (stdinText.isNotEmpty) {
    process.stdin.write(stdinText);
  }
  await process.stdin.close();
  await process.stdout.drain<void>();
  await process.stderr.drain<void>();
  return process.exitCode;
}
