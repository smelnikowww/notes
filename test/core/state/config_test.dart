import 'package:flutter_test/flutter_test.dart';
import 'package:notes/core/state/config.dart';

void main() {
  test('round-trips config and preserves unknown fields', () {
    const text = '''
{
  "schemaVersion": 1,
  "order": ["Первая.txt", "Вторая.txt"],
  "attachments": {
    "550e8400-e29b-41d4-a716-446655440000": {
      "note": "Первая.txt",
      "name": "doc.pdf",
      "ext": "pdf",
      "size": 42,
      "sha256": "abc",
      "createdAt": "2026-12-18T10:00:00.000Z",
      "futureField": {"keep": true}
    }
  },
  "futureTopLevel": [1, 2, 3]
}
''';
    final config = NotesConfig.parse(text);
    expect(config.schemaVersion, 3);
    expect(config.order, ['Первая.txt', 'Вторая.txt']);
    final meta = config.attachments['550e8400-e29b-41d4-a716-446655440000']!;
    expect(meta.name, 'doc.pdf');
    expect(meta.size, 42);
    expect(meta.extra['futureField'], {'keep': true});
    expect(config.extra['futureTopLevel'], [1, 2, 3]);

    final reparsed = NotesConfig.parse(config.toPrettyJson());
    expect(reparsed.schemaVersion, 3);
    expect(reparsed.order, config.order);
    expect(reparsed.folders, isEmpty);
    expect(reparsed.attachments.keys, config.attachments.keys);
    expect(reparsed.extra['futureTopLevel'], [1, 2, 3]);
    expect(
      reparsed.attachments['550e8400-e29b-41d4-a716-446655440000']!.extra,
      {
        'futureField': {'keep': true},
      },
    );
  });

  test('parses unified items order and rejects duplicates', () {
    final config = NotesConfig.parse('''
{
  "schemaVersion": 2,
  "order": ["Заметка.txt"],
  "folders": ["Папка"],
  "items": ["Папка", "Заметка.txt"],
  "attachments": {}
}
''');
    expect(config.items, ['Папка', 'Заметка.txt']);
    expect(config.toJson()['items'], ['Папка', 'Заметка.txt']);
    expect(
      () => NotesConfig.parse(
        '{"schemaVersion":2,"order":[],"folders":[],"items":["a","A"],"attachments":{}}',
      ),
      throwsA(isA<ConfigException>()),
    );
    expect(
      () => NotesConfig.parse(
        '{"schemaVersion":2,"order":[],"folders":[],"items":[1],"attachments":{}}',
      ),
      throwsA(isA<ConfigException>()),
    );
  });

  test('accepts v1 config and migrates to v3, rejects unknown versions', () {
    final migrated = NotesConfig.parse(
      '{"schemaVersion":1,"order":["a.txt"],"attachments":{}}',
    );
    expect(migrated.schemaVersion, 3);
    expect(migrated.order, ['a.txt']);
    expect(migrated.folders, isEmpty);
    expect(migrated.toJson()['schemaVersion'], 3);
    expect(migrated.toJson()['folders'], isEmpty);

    expect(
      () =>
          NotesConfig.parse('{"schemaVersion":4,"order":[],"attachments":{}}'),
      throwsA(isA<ConfigException>()),
    );
    expect(
      () =>
          NotesConfig.parse('{"schemaVersion":0,"order":[],"attachments":{}}'),
      throwsA(isA<ConfigException>()),
    );
  });

  test('parses books metadata and progress with validation', () {
    const booksJson =
        '{"schemaVersion":3,"order":[],"items":[],"folders":[],"attachments":{},"books":{"book-1":{"name":"Дюна.fb2.zip","ext":"fb2.zip","format":"fb2","title":"Дюна","author":"Фрэнк Герберт","size":3333919,"sha256":"abc","coverExt":"jpg","progress":{"chapter":1,"block":2,"offset":10,"percent":0.25,"updatedAt":"2026-12-20T10:00:00.000Z"},"futureBookField":42}}}';
    final config = NotesConfig.parse(booksJson);
    expect(config.books, hasLength(1));
    final book = config.books['book-1']!;
    expect(book.title, 'Дюна');
    expect(book.author, 'Фрэнк Герберт');
    expect(book.ext, 'fb2.zip');
    expect(book.progress.chapter, 1);
    expect(book.progress.block, 2);
    expect(book.progress.offset, 10);
    expect(book.progress.percent, 0.25);
    expect(book.extra['futureBookField'], 42);
    final reparsed = NotesConfig.parse(config.toPrettyJson());
    expect(reparsed.books['book-1']!.title, 'Дюна');
    expect(reparsed.books['book-1']!.progress.percent, 0.25);
    expect(reparsed.books['book-1']!.extra['futureBookField'], 42);

    expect(
      () => NotesConfig.parse(
        '{"schemaVersion":3,"order":[],"attachments":{},"books":{"b":{"name":"x","ext":"pdf","format":"fb2","title":"t","author":"a","size":1,"sha256":"x"}}}',
      ),
      throwsA(isA<ConfigException>()),
    );
    expect(
      () => NotesConfig.parse(
        '{"schemaVersion":3,"order":[],"attachments":{},"books":{"b":{"name":"x","ext":"fb2","format":"fb2","title":"t","author":"a","size":1,"sha256":"x","progress":{"chapter":-1}}}}',
      ),
      throwsA(isA<ConfigException>()),
    );
  });

  test('parses nested paths and folders with validation', () {
    final config = NotesConfig.parse('''
{
  "schemaVersion": 2,
  "order": ["Работа/План.txt", "Работа/Проекты/Идея.txt"],
  "folders": ["Работа", "Работа/Проекты", "Пустая"],
  "attachments": {
    "550e8400-e29b-41d4-a716-446655440000": {
      "note": "Работа/План.txt",
      "name": "pic.png",
      "ext": "png",
      "size": 1,
      "sha256": "x"
    }
  }
}
''');
    expect(config.folders, ['Работа', 'Работа/Проекты', 'Пустая']);
    expect(config.order, ['Работа/План.txt', 'Работа/Проекты/Идея.txt']);
    expect(config.items, [
      'Работа',
      'Работа/Проекты',
      'Пустая',
      'Работа/План.txt',
      'Работа/Проекты/Идея.txt',
    ]);
    expect(
      config.attachments['550e8400-e29b-41d4-a716-446655440000']!.note,
      'Работа/План.txt',
    );
    expect(
      () => NotesConfig.parse(
        '{"schemaVersion":2,"order":[],"folders":["Вложения"],"attachments":{}}',
      ),
      throwsA(isA<ConfigException>()),
    );
    expect(
      () => NotesConfig.parse(
        '{"schemaVersion":2,"order":["Вложения/a.txt"],"folders":[],"attachments":{}}',
      ),
      throwsA(isA<ConfigException>()),
    );
  });

  test('rejects malformed config', () {
    expect(
      () => NotesConfig.parse('not json'),
      throwsA(isA<ConfigException>()),
    );
    expect(() => NotesConfig.parse('[]'), throwsA(isA<ConfigException>()));
    expect(
      () =>
          NotesConfig.parse('{"schemaVersion":1,"order":"x","attachments":{}}'),
      throwsA(isA<ConfigException>()),
    );
    expect(
      () => NotesConfig.parse(
        '{"schemaVersion":1,"order":["a.txt","A.TXT"],"attachments":{}}',
      ),
      throwsA(isA<ConfigException>()),
    );
    expect(
      () => NotesConfig.parse(
        '{"schemaVersion":1,"order":[],"attachments":{"../evil":{"note":"a.txt","name":"x","ext":"txt","size":1,"sha256":"x"}}}',
      ),
      throwsA(isA<ConfigException>()),
    );
    expect(
      () => NotesConfig.parse(
        '{"schemaVersion":1,"order":[],"attachments":{"id1":{"note":"a.txt","name":"x","ext":"txt","size":-1,"sha256":"x"}}}',
      ),
      throwsA(isA<ConfigException>()),
    );
  });
}
