import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:notes/core/editor/draft_store.dart';

void main() {
  late Directory tempDir;
  late DraftStore store;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('notes_drafts_');
    store = DraftStore(Directory('${tempDir.path}/drafts'));
  });

  tearDown(() async {
    await tempDir.delete(recursive: true);
  });

  test('saves, loads, lists and deletes drafts', () async {
    await store.saveDraft(
      noteName: 'Моя заметка.txt',
      content: 'unsaved',
      savedContent: 'saved',
    );
    final draft = await store.loadDraft('Моя заметка.txt');
    expect(draft, isNotNull);
    expect(draft!.content, 'unsaved');
    expect(draft.noteName, 'Моя заметка.txt');
    expect(draft.baseContentHash, DraftStore.contentHash('saved'));

    final pending = await store.loadPendingDraft(
      noteName: 'Моя заметка.txt',
      savedContent: 'saved',
    );
    expect(pending, isNotNull);

    final all = await store.listDrafts();
    expect(all, hasLength(1));

    await store.deleteDraft('Моя заметка.txt');
    expect(await store.loadDraft('Моя заметка.txt'), isNull);
    expect(await store.listDrafts(), isEmpty);
  });

  test('returns no pending draft when identical or stale', () async {
    await store.saveDraft(
      noteName: 'Заметка.txt',
      content: 'same',
      savedContent: 'same',
    );
    expect(
      await store.loadPendingDraft(
        noteName: 'Заметка.txt',
        savedContent: 'same',
      ),
      isNull,
    );

    await store.saveDraft(
      noteName: 'Заметка.txt',
      content: 'draft based on old',
      savedContent: 'old',
    );
    expect(
      await store.loadPendingDraft(
        noteName: 'Заметка.txt',
        savedContent: 'new',
      ),
      isNull,
    );
  });

  test(
    'survives crash of first instance and ignores corrupted files',
    () async {
      await store.saveDraft(
        noteName: 'A.txt',
        content: 'text',
        savedContent: '',
      );

      final reopened = DraftStore(store.directory);
      expect((await reopened.loadDraft('A.txt'))!.content, 'text');

      Directory(store.directory.path).createSync(recursive: true);
      File('${store.directory.path}/draft-broken.json')
          .writeAsStringSync('{broken');
      expect(await reopened.listDrafts(), hasLength(1));
    },
  );

  test('draft json round-trip keeps unicode', () async {
    await store.saveDraft(
      noteName: 'Заметка с пробелами.txt',
      content: 'Привет\nмир',
      savedContent: '',
    );
    final drafts = await store.listDrafts();
    expect(drafts.single.content, 'Привет\nмир');
    final raw = File(
      '${store.directory.path}/draft-${base64Url.encode(utf8.encode('Заметка с пробелами.txt'))}.json',
    );
    expect(raw.existsSync(), isTrue);
  });
}
