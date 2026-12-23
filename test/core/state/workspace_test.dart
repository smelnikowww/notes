import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notes/core/state/book_meta.dart';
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
      contains('"schemaVersion": 3'),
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

  test('reports invalid config and restores missing README', () async {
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
    final restored = await NotesWorkspace.load(root);
    expect(restored.readme, defaultArchiveReadme);
    expect(
      File('${root.path}/README.md').readAsStringSync(),
      defaultArchiveReadme,
    );
  });

  group('README synchronization', () {
    Future<Directory> makeState(String name) async {
      final root = Directory('${tempDir.path}/$name');
      await NotesWorkspace.createEmpty(root);
      await File('${root.path}/Заметка.txt').writeAsString('текст заметки');
      File('${root.path}/config.json').writeAsStringSync(
        '{"schemaVersion":1,"order":["Заметка.txt"],"attachments":{}}',
      );
      return root;
    }

    test(
      'replaces outdated or arbitrary README and keeps notes/config',
      () async {
        final root = await makeState('replace-old');
        File('${root.path}/README.md')
            .writeAsStringSync('# Старый README\nстарый текст');
        final ws = await NotesWorkspace.load(root);
        expect(ws.readme, defaultArchiveReadme);
        expect(ws.readNote('Заметка.txt'), 'текст заметки');
        expect(ws.orderedNotes, ['Заметка.txt']);
        expect(
          File('${root.path}/README.md').readAsStringSync(),
          defaultArchiveReadme,
        );
        final leftovers = root
            .listSync()
            .map((entity) => entity.path.split(Platform.pathSeparator).last)
            .where((name) => name.contains('.tmp-'));
        expect(leftovers, isEmpty);
      },
    );

    test('replaces empty, whitespace-only, CRLF and BOM READMEs', () async {
      final variants = <String, List<int>>{
        'empty': const [],
        'whitespace': '   \n\t \n'.codeUnits,
        'crlf': defaultArchiveReadme.replaceAll('\n', '\r\n').codeUnits,
        'bom': [0xEF, 0xBB, 0xBF, ...defaultArchiveReadme.codeUnits],
        'invalid-utf8': [0xFF, 0xFE, 0x00, 0x01, 0x02],
      };
      var index = 0;
      for (final entry in variants.entries) {
        final root = await makeState('variant-${index++}');
        await File('${root.path}/README.md').writeAsBytes(entry.value);
        final ws = await NotesWorkspace.load(root);
        expect(ws.readme, defaultArchiveReadme, reason: entry.key);
        expect(
          await File('${root.path}/README.md').readAsString(),
          defaultArchiveReadme,
          reason: entry.key,
        );
        expect(ws.readNote('Заметка.txt'), 'текст заметки', reason: entry.key);
      }
    });

    test('replaces very large outdated README', () async {
      final root = await makeState('large-readme');
      final large = 'старый README\n' * 20000;
      File('${root.path}/README.md').writeAsStringSync(large);
      final ws = await NotesWorkspace.load(root);
      expect(ws.readme, defaultArchiveReadme);
      expect(
        File('${root.path}/README.md').readAsStringSync(),
        defaultArchiveReadme,
      );
    });

    test(
      'keeps matching README untouched and does not create temp files',
      () async {
        final root = await makeState('matching');
        final file = File('${root.path}/README.md');
        final before = file.statSync().modified;
        await Future<void>.delayed(const Duration(milliseconds: 20));
        final ws = await NotesWorkspace.load(root);
        expect(ws.readme, defaultArchiveReadme);
        expect(file.readAsStringSync(), defaultArchiveReadme);
        expect(file.statSync().modified, before);
      },
    );

    test('README directory is rejected with clear io error', () async {
      final root = await makeState('readme-dir');
      final readme = File('${root.path}/README.md');
      await readme.delete();
      await Directory(readme.path).create();
      await expectLater(
        NotesWorkspace.load(root),
        throwsA(
          isA<WorkspaceException>().having(
            (e) => e.code,
            'code',
            WorkspaceErrorCode.ioFailure,
          ),
        ),
      );
    });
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

  group('folders', () {
    test('creates folder/subfolder and notes inside them', () async {
      final root = Directory('${tempDir.path}/folders-basic');
      final ws = await NotesWorkspace.createEmpty(root);
      await ws.createFolder('Работа');
      await ws.createFolder('Работа/Проекты');
      await ws.createFolder('Пустая');
      await ws.createNote('План', content: 'план', folder: 'Работа/Проекты');
      await ws.createNote('Корневая', content: 'корень');

      expect(ws.orderedFolders, ['Работа', 'Работа/Проекты', 'Пустая']);
      expect(ws.orderedNotes, ['Работа/Проекты/План.txt', 'Корневая.txt']);
      expect(ws.readNote('Работа/Проекты/План.txt'), 'план');
      expect(
        File('${root.path}/Работа/Проекты/План.txt').readAsStringSync(),
        'план',
      );

      final reloaded = await NotesWorkspace.load(root);
      expect(reloaded.orderedFolders, ['Работа', 'Работа/Проекты', 'Пустая']);
      expect(reloaded.orderedNotes, [
        'Работа/Проекты/План.txt',
        'Корневая.txt',
      ]);
      expect(reloaded.readNote('Работа/Проекты/План.txt'), 'план');
    });

    test('rejects reserved Вложения on the first level only', () async {
      final ws = await NotesWorkspace.createEmpty(
        Directory('${tempDir.path}/folders-reserved'),
      );
      for (final name in [
        'Вложения',
        'вложения',
        'ВЛОЖЕНИЯ',
        'Книги',
        'книги',
      ]) {
        await expectLater(
          ws.createFolder(name),
          throwsA(
            isA<WorkspaceException>().having(
              (e) => e.code,
              'code',
              WorkspaceErrorCode.invalidFolderName,
            ),
          ),
          reason: name,
        );
      }
      await expectLater(
        ws.createNote('Файл', folder: 'Вложения'),
        throwsA(isA<WorkspaceException>()),
      );
      await ws.createFolder('Работа');
      await ws.createFolder('Работа/Вложения');
      await ws.createFolder('Работа/Книги');
      await ws.createNote('Файл', folder: 'Работа/Вложения');
      expect(ws.readNote('Работа/Вложения/Файл.txt'), isEmpty);
      expect(await Directory('${ws.root.path}/Вложения').exists(), isFalse);
    });

    test('rejects invalid folder names and collisions', () async {
      final ws = await NotesWorkspace.createEmpty(
        Directory('${tempDir.path}/folders-validation'),
      );
      for (final name in ['', '..', 'bad:name', 'bad*name', 'a.', 'con']) {
        await expectLater(
          ws.createFolder(name),
          throwsA(
            isA<WorkspaceException>().having(
              (e) => e.code,
              'code',
              anyOf(
                WorkspaceErrorCode.invalidFolderName,
                WorkspaceErrorCode.folderAlreadyExists,
              ),
            ),
          ),
          reason: name,
        );
      }
      await ws.createFolder('Работа');
      await expectLater(
        ws.createFolder('Работа'),
        throwsA(
          isA<WorkspaceException>().having(
            (e) => e.code,
            'code',
            WorkspaceErrorCode.folderAlreadyExists,
          ),
        ),
      );
      await expectLater(
        ws.createFolder('работа'),
        throwsA(
          isA<WorkspaceException>().having(
            (e) => e.code,
            'code',
            WorkspaceErrorCode.folderAlreadyExists,
          ),
        ),
      );
      await ws.createNote('Заметка');
      await expectLater(
        ws.createFolder('Заметка.txt'),
        throwsA(isA<WorkspaceException>()),
      );
    });

    test(
      'moves notes, renames folders and keeps attachments and order',
      () async {
        final root = Directory('${tempDir.path}/folders-move');
        final ws = await NotesWorkspace.createEmpty(root);
        await ws.createFolder('Работа');
        await ws.createFolder('Работа/Проекты');
        await ws.createNote('Заметка', content: 'текст');
        final meta = await ws.addAttachment(
          note: 'Заметка.txt',
          source: File('${tempDir.path}/doc.pdf')..writeAsStringSync('pdf'),
          displayName: 'doc.pdf',
        );

        await ws.moveNote('Заметка.txt', 'Работа/Проекты');
        expect(ws.orderedNotes, ['Работа/Проекты/Заметка.txt']);
        expect(ws.attachment(meta.id)!.note, 'Работа/Проекты/Заметка.txt');
        expect(ws.readNote('Работа/Проекты/Заметка.txt'), 'текст');
        expect(
          File('${root.path}/Работа/Проекты/Заметка.txt').existsSync(),
          isTrue,
        );
        expect(File('${root.path}/Заметка.txt').existsSync(), isFalse);

        await ws.renameFolder('Работа', 'Дела');
        expect(ws.orderedFolders, ['Дела', 'Дела/Проекты']);
        expect(ws.orderedNotes, ['Дела/Проекты/Заметка.txt']);
        expect(ws.attachment(meta.id)!.note, 'Дела/Проекты/Заметка.txt');
        expect(
          File('${root.path}/Дела/Проекты/Заметка.txt').existsSync(),
          isTrue,
        );
        expect(Directory('${root.path}/Работа').existsSync(), isFalse);

        await ws.renameNote('Дела/Проекты/Заметка.txt', 'Новая');
        expect(ws.orderedNotes, ['Дела/Проекты/Новая.txt']);
        expect(ws.attachment(meta.id)!.note, 'Дела/Проекты/Новая.txt');

        await ws.moveNote('Дела/Проекты/Новая.txt', '');
        expect(ws.orderedNotes, ['Новая.txt']);
        expect(ws.attachment(meta.id)!.note, 'Новая.txt');
        expect(File('${root.path}/Новая.txt').existsSync(), isTrue);

        final reloaded = await NotesWorkspace.load(root);
        expect(reloaded.orderedNotes, ['Новая.txt']);
        expect(reloaded.orderedFolders, ['Дела', 'Дела/Проекты']);
        expect(reloaded.attachment(meta.id)!.note, 'Новая.txt');
      },
    );

    test('deletes a folder recursively with notes and attachments', () async {
      final root = Directory('${tempDir.path}/folders-delete');
      final ws = await NotesWorkspace.createEmpty(root);
      await ws.createFolder('Удаляемая');
      await ws.createFolder('Удаляемая/Внутри');
      await ws.createFolder('Остаётся');
      await ws.createNote('Внутри', content: 'x', folder: 'Удаляемая/Внутри');
      await ws.createNote('Остаётся', content: 'y', folder: 'Остаётся');
      final meta = await ws.addAttachment(
        note: 'Удаляемая/Внутри/Внутри.txt',
        source: File('${tempDir.path}/pic.png')..writeAsBytesSync([1, 2]),
        displayName: 'pic.png',
      );
      final attachmentFile = await ws.attachmentFileFor(meta);

      await ws.deleteFolder('Удаляемая');
      expect(ws.orderedNotes, ['Остаётся/Остаётся.txt']);
      expect(ws.orderedFolders, ['Остаётся']);
      expect(ws.attachment(meta.id), isNull);
      expect(attachmentFile.existsSync(), isFalse);
      expect(Directory('${root.path}/Удаляемая').existsSync(), isFalse);
      expect(File('${root.path}/Остаётся/Остаётся.txt').existsSync(), isTrue);
    });

    test('loads nested notes, folders and migrates v1 config', () async {
      final root = Directory('${tempDir.path}/folders-load');
      await root.create(recursive: true);
      await File('${root.path}/README.md').writeAsString(defaultArchiveReadme);
      await File('${root.path}/config.json').writeAsString(
        '{"schemaVersion":1,"order":["Папка/Заметка.txt"],"attachments":{}}',
      );
      await Directory('${root.path}/Папка/Подпапка').create(recursive: true);
      await File('${root.path}/Папка/Заметка.txt').writeAsString('a');
      await File('${root.path}/Папка/Подпапка/Вторая.txt').writeAsString('b');

      final ws = await NotesWorkspace.load(root);
      expect(ws.orderedNotes, [
        'Папка/Заметка.txt',
        'Папка/Подпапка/Вторая.txt',
      ]);
      expect(ws.orderedFolders, ['Папка', 'Папка/Подпапка']);
      expect(ws.readNote('Папка/Подпапка/Вторая.txt'), 'b');
      expect(ws.config.schemaVersion, 3);

      await File('${root.path}/Папка/дубль.txt').writeAsString('1');
      await File('${root.path}/Папка/ДУБЛЬ.txt').writeAsString('2');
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
    });
  });

  group('link resolution', () {
    test('resolves notes by path, folder and unique basename', () async {
      final ws = await NotesWorkspace.createEmpty(
        Directory('${tempDir.path}/links-notes'),
      );
      await ws.createFolder('Работа');
      await ws.createNote('Заметка', folder: 'Работа');
      await ws.createNote('Общая', content: 'x');
      await ws.createFolder('Другая');
      await ws.createNote('Дубль', folder: 'Работа');
      await ws.createNote('Дубль', folder: 'Другая');

      expect(ws.resolveNoteLink('Заметка'), 'Работа/Заметка.txt');
      expect(ws.resolveNoteLink('Работа/Заметка'), 'Работа/Заметка.txt');
      expect(ws.resolveNoteLink('Работа/Заметка.txt'), 'Работа/Заметка.txt');
      expect(ws.resolveNoteLink('Общая.txt'), 'Общая.txt');
      expect(ws.resolveNoteLink('Дубль'), isNull);
      expect(ws.resolveNoteLink('Другая/Дубль'), 'Другая/Дубль.txt');
      expect(ws.resolveNoteLink('Нет такой'), isNull);

      await ws.createNote('Сосед', folder: 'Работа');
      expect(
        ws.resolveNoteLink('Сосед', fromNote: 'Работа/Заметка.txt'),
        'Работа/Сосед.txt',
      );
    });

    test('resolves attachments of the current note only', () async {
      final ws = await NotesWorkspace.createEmpty(
        Directory('${tempDir.path}/links-attachments'),
      );
      await ws.createNote('Первая');
      await ws.createNote('Вторая');
      final file = File('${tempDir.path}/pic.png')..writeAsBytesSync([1, 2, 3]);
      final a1 = await ws.addAttachment(
        note: 'Первая.txt',
        source: file,
        displayName: 'фото.png',
      );
      final a2 = await ws.addAttachment(
        note: 'Первая.txt',
        source: file,
        displayName: 'фото.png',
      );
      final b1 = await ws.addAttachment(
        note: 'Вторая.txt',
        source: file,
        displayName: 'другое.png',
      );

      expect(
        ws.resolveAttachmentLink('фото.png', notePath: 'Первая.txt'),
        isNull,
      );
      expect(
        ws.resolveAttachmentLink(a1.id, notePath: 'Первая.txt')!.id,
        a1.id,
      );
      expect(
        ws.resolveAttachmentLink('${a2.id}.png', notePath: 'Первая.txt')!.id,
        a2.id,
      );
      expect(
        ws.resolveAttachmentLink('другое.png', notePath: 'Первая.txt'),
        isNull,
      );
      expect(
        ws.resolveAttachmentLink('другое.png', notePath: 'Вторая.txt')!.id,
        b1.id,
      );
    });
  });

  test('reorders folders and persists folder order', () async {
    final root = Directory('${tempDir.path}/folders-order');
    final ws = await NotesWorkspace.createEmpty(root);
    await ws.createFolder('Первая');
    await ws.createFolder('Вторая');
    await ws.createFolder('Первая/Вложенная');

    expect(ws.orderedFolders, ['Первая', 'Вторая', 'Первая/Вложенная']);
    await ws.reorderFolders(['Вторая', 'Первая', 'Первая/Вложенная']);
    expect(ws.orderedFolders, ['Вторая', 'Первая', 'Первая/Вложенная']);

    final reloaded = await NotesWorkspace.load(root);
    expect(reloaded.orderedFolders, ['Вторая', 'Первая', 'Первая/Вложенная']);

    await expectLater(
      ws.reorderFolders(['Первая']),
      throwsA(
        isA<WorkspaceException>().having(
          (e) => e.code,
          'code',
          WorkspaceErrorCode.invalidFolderName,
        ),
      ),
    );
    await expectLater(
      ws.reorderFolders(['Вторая', 'Вторая', 'Первая/Вложенная']),
      throwsA(isA<WorkspaceException>()),
    );
  });

  test('keeps unified mixed order of folders and notes', () async {
    final root = Directory('${tempDir.path}/items-order');
    final ws = await NotesWorkspace.createEmpty(root);
    await ws.createFolder('Папка A');
    await ws.createNote('Заметка 1', content: '1');
    await ws.createFolder('Папка B');
    await ws.createNote('Заметка 2', content: '2');
    expect(ws.orderedItems, [
      'Папка A',
      'Заметка 1.txt',
      'Папка B',
      'Заметка 2.txt',
    ]);

    await ws.reorderItems([
      'Заметка 2.txt',
      'Папка B',
      'Заметка 1.txt',
      'Папка A',
    ]);
    expect(ws.orderedItems, [
      'Заметка 2.txt',
      'Папка B',
      'Заметка 1.txt',
      'Папка A',
    ]);
    expect(ws.orderedNotes, ['Заметка 2.txt', 'Заметка 1.txt']);
    expect(ws.orderedFolders, ['Папка B', 'Папка A']);

    final reloaded = await NotesWorkspace.load(root);
    expect(reloaded.orderedItems, [
      'Заметка 2.txt',
      'Папка B',
      'Заметка 1.txt',
      'Папка A',
    ]);
    expect(reloaded.orderedNotes, ['Заметка 2.txt', 'Заметка 1.txt']);
    expect(reloaded.orderedFolders, ['Папка B', 'Папка A']);
    expect(
      File('${root.path}/config.json').readAsStringSync(),
      contains('"items"'),
    );

    await expectLater(
      ws.reorderItems(['Заметка 1.txt']),
      throwsA(isA<WorkspaceException>()),
    );
    await expectLater(
      ws.reorderItems(['Заметка 1.txt', 'Заметка 1.txt', 'Папка A', 'Папка B']),
      throwsA(isA<WorkspaceException>()),
    );
  });

  test('loads legacy v2 config without items as folders then notes', () async {
    final root = Directory('${tempDir.path}/items-legacy-v2');
    await root.create(recursive: true);
    await File('${root.path}/README.md').writeAsString(defaultArchiveReadme);
    await Directory('${root.path}/Папка').create();
    await File('${root.path}/Папка/Вложенная.txt').writeAsString('nested');
    await File('${root.path}/Заметка.txt').writeAsString('root');
    await File('${root.path}/config.json').writeAsString(
      '{"schemaVersion":2,"order":["Заметка.txt","Папка/Вложенная.txt"],"folders":["Папка"],"attachments":{}}',
    );
    final ws = await NotesWorkspace.load(root);
    expect(ws.orderedItems, ['Папка', 'Заметка.txt', 'Папка/Вложенная.txt']);
    expect(ws.orderedFolders, ['Папка']);
    expect(ws.orderedNotes, ['Заметка.txt', 'Папка/Вложенная.txt']);
  });

  test('renaming folder and moving note keep mixed item order', () async {
    final root = Directory('${tempDir.path}/items-mutations');
    final ws = await NotesWorkspace.createEmpty(root);
    await ws.createFolder('A');
    await ws.createNote('Note', content: 'x');
    await ws.createFolder('B');
    await ws.reorderItems(['A', 'Note.txt', 'B']);
    await ws.renameFolder('A', 'A2');
    expect(ws.orderedItems, ['A2', 'Note.txt', 'B']);
    await ws.moveNote('Note.txt', 'A2');
    expect(ws.orderedItems, ['A2', 'A2/Note.txt', 'B']);
    await ws.deleteFolder('B');
    expect(ws.orderedItems, ['A2', 'A2/Note.txt']);
    final reloaded = await NotesWorkspace.load(root);
    expect(reloaded.orderedItems, ['A2', 'A2/Note.txt']);
  });

  group('books', () {
    test('adds, reads, updates progress, resets and removes book', () async {
      final root = Directory('${tempDir.path}/books-basic');
      final ws = await NotesWorkspace.createEmpty(root);
      final source = File('${tempDir.path}/sample.fb2')
        ..writeAsStringSync('<FictionBook/>');
      final coverBytes = Uint8List.fromList([1, 2, 3, 4]);
      final meta = await ws.addBook(
        source: source,
        ext: 'fb2',
        format: 'fb2',
        title: 'Тестовая книга',
        author: 'Автор',
        displayName: 'sample.fb2',
        coverBytes: coverBytes,
        coverExt: '.JPG',
      );
      expect(ws.books, hasLength(1));
      expect(meta.title, 'Тестовая книга');
      expect(meta.author, 'Автор');
      expect(meta.ext, 'fb2');
      expect(meta.coverExt, 'jpg');
      expect(meta.progress.percent, 0);
      expect(
        File('${root.path}/Книги/${meta.id}.fb2').readAsStringSync(),
        '<FictionBook/>',
      );
      final cover = await ws.coverFileFor(meta);
      expect(cover!.readAsBytesSync(), coverBytes);

      await ws.saveBookProgress(
        meta.id,
        const BookProgress(chapter: 2, block: 3, offset: 4, percent: 0.42),
      );
      expect(ws.book(meta.id)!.progress.chapter, 2);
      expect(ws.book(meta.id)!.progress.percent, 0.42);

      final reloaded = await NotesWorkspace.load(root);
      expect(reloaded.book(meta.id)!.progress.percent, 0.42);
      expect(await reloaded.readBookBytes(meta.id), source.readAsBytesSync());

      await reloaded.resetBookProgress(meta.id);
      expect(reloaded.book(meta.id)!.progress.percent, 0);
      expect(reloaded.book(meta.id)!.progress.chapter, 0);

      await reloaded.removeBook(meta.id);
      expect(reloaded.books, isEmpty);
      expect(File('${root.path}/Книги/${meta.id}.fb2').existsSync(), isFalse);
      expect(cover.existsSync(), isFalse);
      expect(reloaded.book(meta.id), isNull);
    });

    test('rejects unsupported book formats and missing books', () async {
      final ws = await NotesWorkspace.createEmpty(
        Directory('${tempDir.path}/books-errors'),
      );
      final source = File('${tempDir.path}/book.pdf')..writeAsStringSync('x');
      await expectLater(
        ws.addBook(
          source: source,
          ext: 'pdf',
          format: 'pdf',
          title: 'x',
          author: '',
        ),
        throwsA(
          isA<WorkspaceException>().having(
            (e) => e.code,
            'code',
            WorkspaceErrorCode.invalidBookFormat,
          ),
        ),
      );
      await expectLater(
        ws.readBookBytes('missing'),
        throwsA(
          isA<WorkspaceException>().having(
            (e) => e.code,
            'code',
            WorkspaceErrorCode.bookNotFound,
          ),
        ),
      );
      await expectLater(
        ws.saveBookProgress('missing', const BookProgress()),
        throwsA(isA<WorkspaceException>()),
      );
    });
  });

  test(
    'migrates legacy note folder named Книги without losing notes',
    () async {
      final root = Directory('${tempDir.path}/legacy-books-folder');
      await root.create(recursive: true);
      await File('${root.path}/README.md').writeAsString(defaultArchiveReadme);
      await Directory('${root.path}/Книги').create(recursive: true);
      await File('${root.path}/Книги/Заметка.txt').writeAsString('legacy note');
      await Directory('${root.path}/Вложения').create(recursive: true);
      File('${root.path}/Вложения/att-1.pdf').writeAsBytesSync([1, 2, 3]);
      await File('${root.path}/config.json').writeAsString(
        '{"schemaVersion":2,"order":["Книги/Заметка.txt"],"folders":["Книги"],"items":["Книги","Книги/Заметка.txt"],"attachments":{"att-1":{"note":"Книги/Заметка.txt","name":"doc.pdf","ext":"pdf","size":3,"sha256":"x"}}}',
      );
      final ws = await NotesWorkspace.load(root);
      expect(ws.orderedNotes, ['Книги-заметки/Заметка.txt']);
      expect(ws.orderedFolders, ['Книги-заметки']);
      expect(ws.orderedItems, ['Книги-заметки', 'Книги-заметки/Заметка.txt']);
      expect(ws.readNote('Книги-заметки/Заметка.txt'), 'legacy note');
      expect(ws.attachment('att-1')!.note, 'Книги-заметки/Заметка.txt');
      expect(Directory('${root.path}/Книги').existsSync(), isFalse);
      expect(
        File('${root.path}/Книги-заметки/Заметка.txt').readAsStringSync(),
        'legacy note',
      );
      final savedConfig = File('${root.path}/config.json').readAsStringSync();
      expect(savedConfig, contains('Книги-заметки/Заметка.txt'));
      expect(savedConfig, isNot(contains('"Книги/Заметка.txt"')));

      // The books directory can now be created without touching the migrated notes.
      final bookSource = File('${tempDir.path}/new.fb2')
        ..writeAsStringSync('<FictionBook/>');
      await ws.addBook(
        source: bookSource,
        ext: 'fb2',
        format: 'fb2',
        title: 'Новая книга',
        author: '',
      );
      final reloaded = await NotesWorkspace.load(root);
      expect(reloaded.readNote('Книги-заметки/Заметка.txt'), 'legacy note');
      expect(reloaded.books.single.title, 'Новая книга');
    },
  );
}
