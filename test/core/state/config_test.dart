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
    expect(config.schemaVersion, 1);
    expect(config.order, ['Первая.txt', 'Вторая.txt']);
    final meta = config.attachments['550e8400-e29b-41d4-a716-446655440000']!;
    expect(meta.name, 'doc.pdf');
    expect(meta.size, 42);
    expect(meta.extra['futureField'], {'keep': true});
    expect(config.extra['futureTopLevel'], [1, 2, 3]);

    final reparsed = NotesConfig.parse(config.toPrettyJson());
    expect(reparsed.order, config.order);
    expect(reparsed.attachments.keys, config.attachments.keys);
    expect(reparsed.extra['futureTopLevel'], [1, 2, 3]);
    expect(
      reparsed.attachments['550e8400-e29b-41d4-a716-446655440000']!.extra,
      {
        'futureField': {'keep': true},
      },
    );
  });

  test('rejects wrong schema version', () {
    expect(
      () =>
          NotesConfig.parse('{"schemaVersion":2,"order":[],"attachments":{}}'),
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
