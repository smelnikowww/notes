import 'package:flutter_test/flutter_test.dart';
import 'package:notes/core/editor/search.dart';

void main() {
  test('finds case-insensitive non-overlapping matches', () {
    final matches = findMatches('Hello hello HELLO', 'hello');
    expect(matches.length, 3);
    expect(matches.first.start, 0);
    expect(matches.first.end, 5);
    expect(matches.last.start, 12);
  });

  test('works with Cyrillic and returns empty for empty query', () {
    expect(findMatches('Заметка заметка', 'ЗАМЕТКА').length, 2);
    expect(findMatches('text', ''), isEmpty);
    expect(findMatches('text', 'absent'), isEmpty);
  });

  test('searches notes with order and snippet', () {
    final notes = {
      'Вторая.txt': 'Тут есть слово кот.',
      'Первая.txt': 'Кот и ещё кот.',
      'Третья.txt': 'Без совпадений',
    };
    final results = searchNotes(
      notes,
      'кот',
      order: ['Первая.txt', 'Вторая.txt', 'Третья.txt'],
    );
    expect(results.map((result) => result.noteName), [
      'Первая.txt',
      'Вторая.txt',
    ]);
    expect(results.first.matchCount, 2);
    expect(results.first.snippet, contains('Кот'));
    expect(searchNotes(notes, '   '), isEmpty);
  });
}
