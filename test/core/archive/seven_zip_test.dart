import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:notes/core/archive/archive_errors.dart';
import 'package:notes/core/archive/process_runner.dart';
import 'package:notes/core/archive/seven_zip.dart';

import '../../helpers/fake_process_runner.dart';

const _password = 'Correct-Horse-Battery-Staple-42';

const _listingSuccess = '''
7-Zip 23.01 (x64) : Copyright (c) 1999-2023 Igor Pavlov

Listing archive: /tmp/notes.7z

--
Path = /tmp/notes.7z
Type = 7z
Physical Size = 512
Headers Size = 300
Method = LZMA2:12 7zAES

----------

Path = config.json
Size = 42
Encrypted = +
Method = LZMA2:12 7zAES:19

Path = Вложения/550e8400-e29b-41d4-a716-446655440000.pdf
Size = 1024
Encrypted = +
Method = LZMA2:12 7zAES:19

Path = empty.txt
Size = 0
Encrypted = +
Method = LZMA2:12 7zAES:19
''';

void main() {
  group('SevenZipService.createArchive', () {
    test(
      'passes password via stdin, never in argv, and enables header encryption',
      () async {
        final tempDir = await Directory.systemTemp.createTemp('notes_create_');
        addTearDown(() async => tempDir.delete(recursive: true));
        final sourceDir = Directory('${tempDir.path}/source')..createSync();
        final output = File('${tempDir.path}/out.7z')..writeAsStringSync('old');

        final runner = FakeProcessRunner((call) async {
          return okOutput();
        });
        final service = SevenZipService(
          executable: '/usr/bin/7z',
          runner: runner,
        );

        await service.createArchive(
          sourceDir: sourceDir,
          outputFile: output,
          password: _password,
        );

        expect(runner.calls, hasLength(1));
        final call = runner.calls.single;
        expect(call.workingDirectory, sourceDir.path);
        expect(call.args, contains('-t7z'));
        expect(call.args, contains('-mhe=on'));
        expect(call.args, contains('-p'));
        expect(call.args, contains('-y'));
        expect(call.args, contains(output.absolute.path));
        expect(call.args.last, '.');
        expect(call.args.any((arg) => arg.contains(_password)), isFalse);
        expect(call.stdinText, '$_password\n');
      },
    );

    test('rejects passwords with newline before starting a process', () async {
      final tempDir = await Directory.systemTemp.createTemp('notes_pw_');
      addTearDown(() async => tempDir.delete(recursive: true));
      final runner = FakeProcessRunner((call) => okOutput());
      final service = SevenZipService(executable: '7z', runner: runner);

      await expectLater(
        service.createArchive(
          sourceDir: tempDir,
          outputFile: File('${tempDir.path}/out.7z'),
          password: 'line1\nline2',
        ),
        throwsA(
          isA<ArchiveException>().having(
            (error) => error.code,
            'code',
            ArchiveErrorCode.invalidPassword,
          ),
        ),
      );
      expect(runner.calls, isEmpty);
    });

    test('maps missing executable to sevenZipNotFound', () async {
      final tempDir = await Directory.systemTemp.createTemp('notes_missing_');
      addTearDown(() async => tempDir.delete(recursive: true));
      final runner = FakeProcessRunner((call) {
        throw const ArchiveProcessStartException('7z', 'not found');
      });
      final service = SevenZipService(executable: '7z', runner: runner);

      await expectLater(
        service.createArchive(
          sourceDir: tempDir,
          outputFile: File('${tempDir.path}/out.7z'),
          password: _password,
        ),
        throwsA(
          isA<ArchiveException>().having(
            (error) => error.code,
            'code',
            ArchiveErrorCode.sevenZipNotFound,
          ),
        ),
      );
    });

    test('does not expose password in failure exception', () async {
      final tempDir = await Directory.systemTemp.createTemp('notes_fail_');
      addTearDown(() async => tempDir.delete(recursive: true));
      final runner = FakeProcessRunner(
        (call) => failOutput(stderr: 'ERROR: access denied'),
      );
      final service = SevenZipService(executable: '7z', runner: runner);

      try {
        await service.createArchive(
          sourceDir: tempDir,
          outputFile: File('${tempDir.path}/out.7z'),
          password: _password,
        );
        fail('expected ArchiveException');
      } on ArchiveException catch (error) {
        expect(error.toString(), isNot(contains(_password)));
      }
    });
  });

  group('SevenZipService.verifyArchive', () {
    late Directory tempDir;
    late File archive;

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp('notes_verify_');
      archive = File('${tempDir.path}/notes.7z')..writeAsStringSync('data');
    });

    tearDown(() async {
      await tempDir.delete(recursive: true);
    });

    test(
      'runs integrity test, header probe and encryption inspection in order',
      () async {
        final runner = FakeProcessRunner((call) async {
          final args = call.args;
          if (args.first == 't') {
            expect(call.stdinText, '$_password\n');
            return okOutput();
          }
          if (args.first == 'l' && call.stdinText == null) {
            return failOutput();
          }
          if (args.first == 'l') {
            return okOutput(_listingSuccess);
          }
          fail('unexpected 7z call: $args');
        });
        final service = SevenZipService(executable: '7z', runner: runner);

        final report = await service.verifyArchive(
          archive: archive,
          password: _password,
        );

        expect(runner.calls.map((call) => call.args.first).toList(), [
          't',
          'l',
          'l',
        ]);
        expect(report.entryCount, 3);
        expect(report.nonEmptyFileCount, 2);
        expect(
          report.methods.any((method) => method.contains('7zAES')),
          isTrue,
        );

        for (final call in runner.calls) {
          expect(call.args.any((arg) => arg.contains(_password)), isFalse);
        }
      },
    );

    test('fails when archive test fails and does not continue', () async {
      final runner = FakeProcessRunner(
        (call) => failOutput(stderr: 'Wrong password'),
      );
      final service = SevenZipService(executable: '7z', runner: runner);

      await expectLater(
        service.verifyArchive(archive: archive, password: _password),
        throwsA(
          isA<ArchiveException>().having(
            (error) => error.code,
            'code',
            ArchiveErrorCode.wrongPasswordOrCorrupt,
          ),
        ),
      );
      expect(runner.calls, hasLength(1));
    });

    test('fails when headers are readable without a password', () async {
      final runner = FakeProcessRunner((call) async {
        if (call.args.first == 't') {
          return okOutput();
        }
        if (call.args.first == 'l' && call.stdinText == null) {
          return okOutput('unencrypted headers');
        }
        fail('header probe must stop the pipeline');
      });
      final service = SevenZipService(executable: '7z', runner: runner);

      await expectLater(
        service.verifyArchive(archive: archive, password: _password),
        throwsA(
          isA<ArchiveException>().having(
            (error) => error.code,
            'code',
            ArchiveErrorCode.headersNotEncrypted,
          ),
        ),
      );
      expect(runner.calls, hasLength(2));
    });

    test('fails when a non-empty entry is not 7zAES encrypted', () async {
      const listing = '''
Path = /tmp/notes.7z
Type = 7z
Method = LZMA2:12 7zAES

----------

Path = secret.txt
Size = 10
Encrypted = -
Method = LZMA2:12
''';
      final runner = FakeProcessRunner((call) async {
        if (call.args.first == 't') {
          return okOutput();
        }
        if (call.args.first == 'l' && call.stdinText == null) {
          return failOutput();
        }
        return okOutput(listing);
      });
      final service = SevenZipService(executable: '7z', runner: runner);

      await expectLater(
        service.verifyArchive(archive: archive, password: _password),
        throwsA(
          isA<ArchiveException>().having(
            (error) => error.code,
            'code',
            ArchiveErrorCode.dataNotEncrypted,
          ),
        ),
      );
    });

    test('fails when no 7zAES method is present', () async {
      const listing = '''
Path = /tmp/notes.7z
Type = 7z
Method = LZMA2:12

----------

Path = empty.txt
Size = 0
Encrypted = +
Method = LZMA2:12
''';
      final runner = FakeProcessRunner((call) async {
        if (call.args.first == 't') {
          return okOutput();
        }
        if (call.args.first == 'l' && call.stdinText == null) {
          return failOutput();
        }
        return okOutput(listing);
      });
      final service = SevenZipService(executable: '7z', runner: runner);

      await expectLater(
        service.verifyArchive(archive: archive, password: _password),
        throwsA(
          isA<ArchiveException>().having(
            (error) => error.code,
            'code',
            ArchiveErrorCode.dataNotEncrypted,
          ),
        ),
      );
    });
  });

  group('SevenZipService.parseListing', () {
    test('parses entries, methods and directories', () {
      const output = '''
7-Zip 23.01

--
Path = /tmp/notes.7z
Type = 7z
Physical Size = 512
Headers Size = 300
Method = LZMA2:12 7zAES

----------

Path = my = strange.txt
Size = 12
Encrypted = +
Method = LZMA2:12 7zAES:19

Path = Вложения
Folder = +
Size = 0
Attributes = D_ drwxrwxr-x
''';
      final service = SevenZipService(executable: '7z');
      final listing = service.parseListing(output);

      expect(listing.archiveMethod, contains('7zAES'));
      expect(listing.entries, hasLength(2));
      expect(listing.entries.first.path, 'my = strange.txt');
      expect(listing.entries.first.size, 12);
      expect(listing.entries.first.isDirectory, isFalse);
      expect(listing.entries.first.hasAesEncryption, isTrue);
      expect(listing.entries.last.isDirectory, isTrue);
      expect(listing.nonEmptyFiles, hasLength(1));
    });
  });

  group('SevenZipService.extractArchive', () {
    test('rejects path traversal from archive listing', () async {
      final tempDir = await Directory.systemTemp.createTemp('notes_extract_');
      addTearDown(() async => tempDir.delete(recursive: true));
      final archive = File('${tempDir.path}/bad.7z')..writeAsStringSync('x');
      const listing = '''
Path = /tmp/bad.7z
Type = 7z
Method = LZMA2:12 7zAES

----------

Path = ../evil.txt
Size = 5
Encrypted = +
Method = LZMA2:12 7zAES:19
''';
      final runner = FakeProcessRunner((call) => okOutput(listing));
      final service = SevenZipService(executable: '7z', runner: runner);

      await expectLater(
        service.extractArchive(
          archive: archive,
          destination: Directory('${tempDir.path}/out'),
          password: _password,
        ),
        throwsA(
          isA<ArchiveException>().having(
            (error) => error.code,
            'code',
            ArchiveErrorCode.unsafeArchivePath,
          ),
        ),
      );
      expect(runner.calls, hasLength(1));
    });
  });
}
