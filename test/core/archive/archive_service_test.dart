import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:notes/core/archive/archive_errors.dart';
import 'package:notes/core/archive/archive_service.dart';
import 'package:notes/core/archive/seven_zip.dart';

import '../../helpers/fake_process_runner.dart';

const _password = 'Very-Strong-Password-For-Tests';
const _listing = '''
Path = /tmp/x.7z
Type = 7z
Method = LZMA2:12 7zAES

----------

Path = note.txt
Size = 5
Encrypted = +
Method = LZMA2:12 7zAES:19
''';

void main() {
  late Directory tempDir;
  late Directory sourceDir;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('notes_service_');
    sourceDir = Directory('${tempDir.path}/source')..createSync();
    File('${sourceDir.path}/note.txt').writeAsStringSync('hello');
  });

  tearDown(() async {
    await tempDir.delete(recursive: true);
  });

  test(
    'createVerifiedArchive publishes only after verification succeeds',
    () async {
      final target = File('${tempDir.path}/Заметки.7z');
      final runner = FakeProcessRunner((call) async {
        if (call.args.first == 'a') {
          final outPath = call.args[call.args.length - 2];
          File(outPath).writeAsStringSync('new-encrypted-archive');
          return okOutput();
        }
        if (call.args.first == 't') {
          return okOutput();
        }
        if (call.args.first == 'l' && call.stdinText == null) {
          return failOutput();
        }
        return okOutput(_listing);
      });
      final service = ArchiveService(
        SevenZipService(executable: '7z', runner: runner),
      );

      final report = await service.createVerifiedArchive(
        sourceDir: sourceDir,
        targetFile: target,
        password: _password,
      );

      expect(report.archivePath, target.absolute.path);
      expect(target.readAsStringSync(), 'new-encrypted-archive');
      final leftovers = tempDir
          .listSync()
          .map((entity) => entity.path.split(Platform.pathSeparator).last)
          .where((name) => name.contains('.tmp-'));
      expect(leftovers, isEmpty);
      expect(runner.calls.map((call) => call.args.first).toList(), [
        'a',
        't',
        'l',
        'l',
      ]);
    },
  );

  test('createVerifiedArchive keeps previous target and removes temp on verification failure', () async {
    final target = File('${tempDir.path}/Заметки.7z')
      ..writeAsStringSync('old-good-archive');
    final runner = FakeProcessRunner((call) async {
      if (call.args.first == 'a') {
        final outPath = call.args[call.args.length - 2];
        File(outPath).writeAsStringSync('broken-archive');
        return okOutput();
      }
      return failOutput(stderr: 'corrupt');
    });
    final service = ArchiveService(
      SevenZipService(executable: '7z', runner: runner),
    );

    await expectLater(
      service.createVerifiedArchive(
        sourceDir: sourceDir,
        targetFile: target,
        password: _password,
      ),
      throwsA(isA<ArchiveException>()),
    );

    expect(target.readAsStringSync(), 'old-good-archive');
    final leftovers = tempDir
        .listSync()
        .map((entity) => entity.path.split(Platform.pathSeparator).last)
        .where((name) => name.contains('.tmp-'));
    expect(leftovers, isEmpty);
  });
}
