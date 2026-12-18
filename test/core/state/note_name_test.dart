import 'package:flutter_test/flutter_test.dart';
import 'package:notes/core/state/note_name.dart';

void main() {
  group('NoteName.normalize', () {
    test('trims and appends .txt', () {
      expect(NoteName.normalize('  Идеи  '), 'Идеи.txt');
      expect(NoteName.normalize('Список дел.txt'), 'Список дел.txt');
      expect(NoteName.normalize('UPPER.TXT'), 'UPPER.txt');
    });

    test('stem removes extension', () {
      expect(NoteName.stem('Заметка.txt'), 'Заметка');
      expect(NoteName.stem('other'), 'other');
    });
  });

  group('NoteName.validate', () {
    test('accepts valid names', () {
      expect(NoteName.validate('Заметка.txt'), isNull);
      expect(NoteName.validate('2026-12-18 Планы.txt'), isNull);
      expect(NoteName.validate('a (copy) #1.txt'), isNull);
    });

    test('rejects invalid names', () {
      expect(NoteName.validate(''), isNotNull);
      expect(NoteName.validate('.txt'), isNotNull);
      expect(NoteName.validate('note'), isNotNull);
      expect(NoteName.validate('   .txt'), isNotNull);
      expect(NoteName.validate('bad/name.txt'), isNotNull);
      expect(NoteName.validate(r'bad\name.txt'), isNotNull);
      expect(NoteName.validate('bad:name.txt'), isNotNull);
      expect(NoteName.validate('bad?name.txt'), isNotNull);
      expect(NoteName.validate('trailing .txt'), isNotNull);
      expect(NoteName.validate('.hidden.txt'), isNotNull);
      expect(NoteName.validate('CON.txt'), isNotNull);
      expect(NoteName.validate('lpt1.txt'), isNotNull);
      expect(NoteName.validate('${'a' * 201}.txt'), isNotNull);
    });

    test('sameName compares case-insensitively', () {
      expect(NoteName.sameName('Идеи.txt', 'идеи.txt'), isTrue);
      expect(NoteName.sameName('a.txt', 'b.txt'), isFalse);
    });
  });
}
