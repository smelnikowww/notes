import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notes/core/archive/android_seven_zip.dart';
import 'package:notes/core/archive/archive_errors.dart';

const _channel = MethodChannel('notes/7z.test');

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  tearDown(() async {
    messenger.setMockMethodCallHandler(_channel, null);
  });

  test(
    'createArchive passes password and working directory through JNI channel',
    () async {
      final tempDir = await Directory.systemTemp.createTemp('android_7z_');
      addTearDown(() => tempDir.delete(recursive: true));
      final source = Directory('${tempDir.path}/stage')..createSync();
      final archive = File('${tempDir.path}/Заметки.7z');
      final calls = <MethodCall>[];
      messenger.setMockMethodCallHandler(_channel, (call) async {
        calls.add(call);
        archive.writeAsStringSync('encrypted');
        return ['0', '', ''];
      });
      final service = AndroidSevenZipService(channel: _channel);

      await service.createArchive(
        sourceDir: source,
        outputFile: archive,
        password: 'Android-Password-2026!',
      );

      expect(calls, hasLength(1));
      final args = Map<String, dynamic>.from(calls.single.arguments as Map);
      expect(args['password'], 'Android-Password-2026!');
      expect(args['workingDirectory'], source.path);
      final argv = (args['args'] as List).cast<String>();
      expect(argv.first, '7zz');
      expect(argv, contains('-mhe=on'));
      expect(argv, contains('-t7z'));
      expect(argv, contains('-p'));
      expect(
        argv.any((arg) => arg.contains('Android-Password-2026!')),
        isFalse,
      );
    },
  );

  test(
    'verifyArchive runs integrity, header probe and AES inspection',
    () async {
      final tempDir = await Directory.systemTemp.createTemp(
        'android_7z_verify_',
      );
      addTearDown(() => tempDir.delete(recursive: true));
      final archive = File('${tempDir.path}/Заметки.7z')
        ..writeAsStringSync('x');
      final calls = <List<String>>[];
      messenger.setMockMethodCallHandler(_channel, (call) async {
        final args = Map<String, dynamic>.from(call.arguments as Map);
        final argv = (args['args'] as List).cast<String>();
        calls.add(argv);
        final password = args['password'] as String?;
        if (argv.contains('t')) {
          return ['0', '', ''];
        }
        if (argv.contains('l') && password == null) {
          return ['2', '', 'password required'];
        }
        return [
          '0',
          'Path = archive.7z\nType = 7z\nMethod = LZMA2:12 7zAES\n\n'
              'Path = note.txt\nSize = 5\nEncrypted = +\nMethod = LZMA2:12 7zAES:19\n',
          '',
        ];
      });
      final service = AndroidSevenZipService(channel: _channel);

      final report = await service.verifyArchive(
        archive: archive,
        password: 'Android-Password-2026!',
      );

      expect(calls.map((argv) => argv[1]).toList(), ['t', 'l', 'l']);
      expect(report.nonEmptyFileCount, 1);
      expect(report.methods.any((m) => m.contains('7zAES')), isTrue);
      expect(calls[1].contains('Android-Password-2026!'), isFalse);
    },
  );

  test('fails when headers are readable without password', () async {
    final tempDir = await Directory.systemTemp.createTemp('android_7z_hdr_');
    addTearDown(() => tempDir.delete(recursive: true));
    final archive = File('${tempDir.path}/plain.7z')..writeAsStringSync('x');
    messenger.setMockMethodCallHandler(_channel, (call) async {
      final args = Map<String, dynamic>.from(call.arguments as Map);
      final argv = (args['args'] as List).cast<String>();
      if (argv.contains('t')) {
        return ['0', '', ''];
      }
      return ['0', 'plain', ''];
    });
    final service = AndroidSevenZipService(channel: _channel);

    await expectLater(
      service.verifyArchive(archive: archive, password: 'password-123456'),
      throwsA(
        isA<ArchiveException>().having(
          (e) => e.code,
          'code',
          ArchiveErrorCode.headersNotEncrypted,
        ),
      ),
    );
  });
}
