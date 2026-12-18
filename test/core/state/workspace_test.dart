import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notes/core/state/default_readme.dart';
import 'package:notes/core/state/workspace.dart';

void main() {
  late Directory tempDir;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('notes_workspace_');
  });

  tearDown(() async {
    await tempDir.delete(recursive: true);
  });

  test('creates empty workspace in archive layout', () async {
    final root = Directory('${tempDir.path}/state');
    final ws = await NotesWorkspace.createEmpty(root);

    expect(
      File('${root.path}/README.md').readAsStringSync(),
      defaultArchiveReadme,
    );
    expect(File('${root.path}/config.json').existsSync(), isTrue);
    expect(ws.orderedNotes, isEmpty);
    expect(ws.readme, defaultArchiveReadme);
    expect(
      File('${root.path}/config.json').readAsStringSync(),
      contains('"schemaVersion": 1'),
    );
  });

  test('note CRUD, unique names and order', () async {
    final ws = await NotesWorkspace.createEmpty(
      Directory('${tempDir.path}/state'),
    );
    await ws.createNote('Первая', content: 'раз');
    await ws.createNote('Вторая', content: 'два');
    expect(ws.orderedNotes, ['Первая.txt', 'Вторая.txt']);
    expect(ws.readNote('Первая.txt'), 'раз');

    await expectLater(
      ws.createNote('первая', content: 'dup'),
      throwsA(
        isA<WorkspaceException>().having(
          (e) => e.code,
          'code',
          WorkspaceErrorCode.noteAlreadyExists,
        ),
      ),
    );
    await expectLater(
      ws.createNote('bad/name'),
      throwsA(
        isA<WorkspaceException>().having(
          (e) => e.code,
          'code',
          WorkspaceErrorCode.invalidNoteName,
        ),
      ),
    );

    await ws.saveNote('Вторая.txt', 'два!');
    expect(ws.readNote('Вторая.txt'), 'два!');

    await ws.reorderNotes(['Вторая.txt', 'Первая.txt']);
    expect(ws.orderedNotes, ['Вторая.txt', 'Первая.txt']);

    await ws.renameNote('Первая.txt', 'Новая');
    expect(ws.orderedNotes, ['Вторая.txt', 'Новая.txt']);
    expect(File('${ws.root.path}/Новая.txt').readAsStringSync(), 'раз');
    expect(File('${ws.root.path}/Первая.txt').existsSync(), isFalse);

    await ws.deleteNote('Вторая.txt');
    expect(ws.orderedNotes, ['Новая.txt']);
    expect(File('${ws.root.path}/Вторая.txt').existsSync(), isFalse);

    final reloaded = await NotesWorkspace.load(ws.root);
    expect(reloaded.orderedNotes, ['Новая.txt']);
    expect(reloaded.readNote('Новая.txt'), 'раз');
    expect(reloaded.readme, defaultArchiveReadme);
  });

  test(
    'attachments: duplicate names, hashes, export naming and deletion',
    () async {
      final ws = await NotesWorkspace.createEmpty(
        Directory('${tempDir.path}/state'),
      );
      await ws.createNote('Заметка');

      final src1 = File('${tempDir.path}/doc.pdf')
        ..writeAsBytesSync([1, 2, 3, 4]);
      final src2 = File('${tempDir.path}/other.bin')
        ..writeAsBytesSync([5, 6, 7]);
      final meta1 = await ws.addAttachment(
        note: 'Заметка.txt',
        source: src1,
        displayName: 'договор.pdf',
      );
      final meta2 = await ws.addAttachment(
        note: 'Заметка.txt',
        source: src2,
        displayName: 'договор.pdf',
      );

      expect(meta1.id, isNot(meta2.id));
      expect(meta1.name, 'договор.pdf');
      expect(meta1.ext, 'pdf');
      expect(meta1.size, 4);
      expect(meta1.sha256, sha256.convert([1, 2, 3, 4]).toString());
      final storage1 = await ws.attachmentFileFor(meta1);
      final storage2 = await ws.attachmentFileFor(meta2);
      expect(storage1.path, endsWith('/Вложения/${meta1.id}.pdf'));
      expect(
        storage2.path,
        endsWith(
          '/Вложения/${meta2.id}.doc'.replaceAll('.doc', '.${meta2.ext}'),
        ),
      );
      expect(storage1.readAsBytesSync(), [1, 2, 3, 4]);
      expect(storage2.readAsBytesSync(), [5, 6, 7]);

      expect(ws.suggestExportName(meta1.id), 'договор.pdf');
      expect(ws.suggestExportName(meta2.id), 'договор (2).pdf');

      final exportDir = Directory('${tempDir.path}/export');
      final exported1 = await ws.exportAttachment(
        id: meta1.id,
        destinationDir: exportDir,
      );
      expect(exported1.path, endsWith('/договор.pdf'));
      expect(exported1.readAsBytesSync(), [1, 2, 3, 4]);

      final exported2 = await ws.exportAttachment(
        id: meta2.id,
        destinationDir: exportDir,
      );
      expect(exported2.path, endsWith('/договор (2).pdf'));
      expect(exported2.readAsBytesSync(), [5, 6, 7]);

      await expectLater(
        ws.exportAttachment(
          id: meta2.id,
          destinationDir: exportDir,
          desiredName: 'договор.pdf',
        ),
        throwsA(
          isA<WorkspaceException>().having(
            (e) => e.code,
            'code',
            WorkspaceErrorCode.attachmentExists,
          ),
        ),
      );

      final overwritten = await ws.exportAttachment(
        id: meta2.id,
        destinationDir: exportDir,
        desiredName: 'договор.pdf',
        overwrite: true,
      );
      expect(overwritten.readAsBytesSync(), [5, 6, 7]);

      await ws.renameNote('Заметка.txt', 'Переименована');
      expect(ws.attachment(meta1.id)!.note, 'Переименована.txt');

      await ws.deleteNote('Переименована.txt');
      expect(ws.attachment(meta1.id), isNull);
      expect(storage1.existsSync(), isFalse);
      expect(storage2.existsSync(), isFalse);
      expect(ws.allAttachments, isEmpty);
    },
  );

  test(
    'load reconciles order for manual edits and rejects duplicates',
    () async {
      final root = Directory('${tempDir.path}/state');
      await NotesWorkspace.createEmpty(root);
      await File('${root.path}/Новая.txt').writeAsString('новая');
      await File('${root.path}/Ещё.txt').writeAsString('ещё');
      await File('${root.path}/config.json').writeAsString(
        '{"schemaVersion":1,"order":["Новая.txt","Пропавшая.txt"],"attachments":{}}',
      );

      final ws = await NotesWorkspace.load(root);
      expect(ws.orderedNotes, ['Новая.txt', 'Ещё.txt']);
      expect(ws.readme, defaultArchiveReadme);

      await File('${root.path}/НОВАЯ.txt').writeAsString('дубль');
      await expectLater(
        NotesWorkspace.load(root),
        throwsA(
          isA<WorkspaceException>().having(
            (e) => e.code,
            'code',
            WorkspaceErrorCode.noteAlreadyExists,
          ),
        ),
      );
    },
  );

  test('reports missing README and invalid config', () async {
    final root = Directory('${tempDir.path}/state');
    await NotesWorkspace.createEmpty(root);
    File('${root.path}/config.json').writeAsStringSync('{bad json');
    await expectLater(
      NotesWorkspace.load(root),
      throwsA(
        isA<WorkspaceException>().having(
          (e) => e.code,
          'code',
          WorkspaceErrorCode.invalidConfig,
        ),
      ),
    );

    File('${root.path}/config.json')
        .writeAsStringSync('{"schemaVersion":1,"order":[],"attachments":{}}');
    File('${root.path}/README.md').deleteSync();
    await expectLater(
      NotesWorkspace.load(root),
      throwsA(
        isA<WorkspaceException>().having(
          (e) => e.code,
          'code',
          WorkspaceErrorCode.readmeMissing,
        ),
      ),
    );
  });

  test(
    'normalizes config attachment extension and preserves unknown fields',
    () async {
      final root = Directory('${tempDir.path}/state');
      await NotesWorkspace.createEmpty(root);
      File('${root.path}/Заметка.txt').writeAsStringSync('x');
      File('${root.path}/config.json').writeAsStringSync(
        jsonEncode({
          'schemaVersion': 1,
          'order': ['Заметка.txt'],
          'attachments': {
            'abc-1': {
              'note': 'Заметка.txt',
              'name': 'FILE.PDF',
              'ext': '.PDF',
              'size': 0,
              'sha256': 'x',
              'unknown': 123,
            },
          },
          'extraTop': true,
        }),
      );
      final ws = await NotesWorkspace.load(root);
      expect(ws.attachment('abc-1')!.ext, 'pdf');
      expect(ws.attachment('abc-1')!.extra['unknown'], 123);
      expect(ws.config.extra['extraTop'], true);
    },
  );
}
