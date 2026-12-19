import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notes/core/editor/text_formatting.dart';

TextSelection sel(int start, [int? end]) =>
    TextSelection(baseOffset: start, extentOffset: end ?? start);

void main() {
  group('inline formatting', () {
    test('applies and removes bold around selection', () {
      var result = TextFormatting.apply(
        'hello world',
        sel(6, 11),
        TextFormat.bold,
      );
      expect(result.text, 'hello **world**');
      expect(result.selection.start, 8);
      expect(result.selection.end, 13);

      result = TextFormatting.apply(
        result.text,
        result.selection,
        TextFormat.bold,
      );
      expect(result.text, 'hello world');
      expect(result.selection.start, 6);
      expect(result.selection.end, 11);
    });

    test('removes markers when selection includes them', () {
      final result = TextFormatting.apply(
        'hello **world**',
        sel(6, 15),
        TextFormat.bold,
      );
      expect(result.text, 'hello world');
      expect(result.selection.start, 6);
      expect(result.selection.end, 11);
    });

    test('preserves surrounding whitespace when wrapping', () {
      final result = TextFormatting.apply(
        'say hello now',
        sel(3, 10), // " hello "
        TextFormat.italic,
      );
      expect(result.text, 'say *hello* now');
    });

    test('italic does not confuse bold markers', () {
      final result = TextFormatting.apply(
        '**abc**',
        sel(2, 5),
        TextFormat.italic,
      );
      expect(result.text, '***abc***');
      expect(
        TextFormatting.isActive(result.text, sel(3, 6), TextFormat.italic),
        isTrue,
      );
    });

    test('underline and strikethrough markers toggle', () {
      final u = TextFormatting.apply('abc', sel(0, 3), TextFormat.underline);
      expect(u.text, '<u>abc</u>');
      expect(
        TextFormatting.apply(u.text, sel(3, 6), TextFormat.underline).text,
        'abc',
      );

      final t = TextFormatting.apply(
        'abc',
        sel(0, 3),
        TextFormat.strikethrough,
      );
      expect(t.text, '~~abc~~');
      expect(
        TextFormatting.apply(t.text, sel(2, 5), TextFormat.strikethrough).text,
        'abc',
      );
    });

    test('collapsed cursor formats word under cursor', () {
      final result = TextFormatting.apply(
        'one two three',
        sel(5),
        TextFormat.bold,
      );
      expect(result.text, 'one **two** three');
      expect(result.selection.start, 6);
      expect(result.selection.end, 9);
    });

    test(
      'collapsed cursor on whitespace inserts empty markers with cursor inside',
      () {
        final result = TextFormatting.apply('a  b', sel(2), TextFormat.bold);
        expect(result.text, 'a **** b');
        expect(result.selection.baseOffset, 4);
        expect(result.selection.isCollapsed, isTrue);
      },
    );

    test('collapsed cursor on whitespace inserts italic pair correctly', () {
      final result = TextFormatting.apply('a  b', sel(2), TextFormat.italic);
      expect(result.text, 'a ** b');
      expect(result.selection.baseOffset, 3);
    });

    test(
      'isActive detects wrapped selection and no active state elsewhere',
      () {
        expect(
          TextFormatting.isActive('**bold**', sel(2, 6), TextFormat.bold),
          isTrue,
        );
        expect(
          TextFormatting.isActive('**bold**', sel(0, 8), TextFormat.bold),
          isTrue,
        );
        expect(
          TextFormatting.isActive('plain', sel(0, 5), TextFormat.bold),
          isFalse,
        );
      },
    );
  });

  group('line formatting', () {
    test('H1 toggles current line and moves cursor after prefix', () {
      var result = TextFormatting.apply('Title', sel(0), TextFormat.h1);
      expect(result.text, '# Title');
      expect(result.selection.baseOffset, 2);
      expect(
        TextFormatting.isActive(result.text, result.selection, TextFormat.h1),
        isTrue,
      );

      result = TextFormatting.apply(
        result.text,
        result.selection,
        TextFormat.h1,
      );
      expect(result.text, 'Title');
      expect(result.selection.baseOffset, 0);
    });

    test('H2 switches from H1 and back', () {
      var result = TextFormatting.apply('# Title', sel(3), TextFormat.h2);
      expect(result.text, '## Title');
      expect(
        TextFormatting.isActive(result.text, result.selection, TextFormat.h2),
        isTrue,
      );
      expect(
        TextFormatting.isActive(result.text, result.selection, TextFormat.h1),
        isFalse,
      );

      result = TextFormatting.apply(
        result.text,
        result.selection,
        TextFormat.h2,
      );
      expect(result.text, 'Title');
    });

    test('bullet list toggles multiple lines', () {
      final text = 'one\ntwo\nthree';
      var result = TextFormatting.apply(
        text,
        sel(0, text.length),
        TextFormat.bulletList,
      );
      expect(result.text, '- one\n- two\n- three');
      result = TextFormatting.apply(
        result.text,
        result.selection,
        TextFormat.bulletList,
      );
      expect(result.text, 'one\ntwo\nthree');
    });

    test('multi-line heading applies only to intersecting lines', () {
      final text = 'one\ntwo\nthree';
      final result = TextFormatting.apply(
        text,
        sel(5, 6),
        TextFormat.h2,
      ); // line two
      expect(result.text, 'one\n## two\nthree');
    });

    test('selection ending with newline does not format next line', () {
      final text = 'one\ntwo\nthree';
      final result = TextFormatting.apply(text, sel(0, 4), TextFormat.h1);
      expect(result.text, '# one\ntwo\nthree');
    });

    test('empty current line gets list prefix', () {
      final result = TextFormatting.apply('', sel(0), TextFormat.bulletList);
      expect(result.text, '- ');
      expect(result.selection.baseOffset, 2);
    });
  });

  group('nested and multiline formatting', () {
    const formats = [
      TextFormat.bold,
      TextFormat.italic,
      TextFormat.underline,
      TextFormat.strikethrough,
    ];

    test(
      'all inline effects are active together regardless of apply order',
      () {
        for (final order in _permutations(formats)) {
          final result = _applyAll('Задачи', sel(0, 6), order);
          expect(
            result.text.contains('Задачи'),
            isTrue,
            reason: 'order: $order',
          );
          _allInlineActive(result.text, result.selection, true);
          expect(
            TextFormatting.isActive(
              result.text,
              result.selection,
              TextFormat.h1,
            ),
            isFalse,
          );
        }
      },
    );

    test('all removal orders leave plain text and preserve remaining effects', () {
      for (final applyOrder in _permutations(formats)) {
        final initial = _applyAll('Задачи', sel(0, 6), applyOrder);
        for (final removeOrder in _permutations(formats)) {
          var current = initial;
          for (final format in removeOrder) {
            expect(
              TextFormatting.isActive(current.text, current.selection, format),
              isTrue,
              reason: 'apply=$applyOrder remove=$removeOrder format=$format',
            );
            current = TextFormatting.apply(
              current.text,
              current.selection,
              format,
            );
            expect(
              TextFormatting.isActive(current.text, current.selection, format),
              isFalse,
              reason:
                  'after remove apply=$applyOrder remove=$removeOrder format=$format',
            );
          }
          expect(
            current.text,
            'Задачи',
            reason: 'apply=$applyOrder remove=$removeOrder',
          );
        }
      }
    });

    test('four effects display all active and toggle one off at a time', () {
      var result = _applyAll('Задачи', sel(0, 6), formats);
      expect(result.text, '***<u>~~Задачи~~</u>***');
      _allInlineActive(result.text, result.selection, true);

      result = TextFormatting.apply(
        result.text,
        result.selection,
        TextFormat.bold,
      );
      expect(result.text, '*<u>~~Задачи~~</u>*');
      expect(
        TextFormatting.isActive(result.text, result.selection, TextFormat.bold),
        isFalse,
      );
      expect(
        TextFormatting.isActive(
          result.text,
          result.selection,
          TextFormat.italic,
        ),
        isTrue,
      );
      expect(
        TextFormatting.isActive(
          result.text,
          result.selection,
          TextFormat.underline,
        ),
        isTrue,
      );
      expect(
        TextFormatting.isActive(
          result.text,
          result.selection,
          TextFormat.strikethrough,
        ),
        isTrue,
      );

      result = TextFormatting.apply(
        result.text,
        result.selection,
        TextFormat.underline,
      );
      expect(result.text, '*~~Задачи~~*');
      expect(
        TextFormatting.isActive(
          result.text,
          result.selection,
          TextFormat.underline,
        ),
        isFalse,
      );
      expect(
        TextFormatting.isActive(
          result.text,
          result.selection,
          TextFormat.italic,
        ),
        isTrue,
      );
      expect(
        TextFormatting.isActive(
          result.text,
          result.selection,
          TextFormat.strikethrough,
        ),
        isTrue,
      );

      result = TextFormatting.apply(
        result.text,
        result.selection,
        TextFormat.strikethrough,
      );
      expect(result.text, '*Задачи*');
      result = TextFormatting.apply(
        result.text,
        result.selection,
        TextFormat.italic,
      );
      expect(result.text, 'Задачи');
    });

    test('all effects active at collapsed cursor inside formatted word', () {
      final r = _applyAll('Задачи', sel(0, 6), formats);
      final innerPos = r.text.indexOf('Задачи') + 2;
      _allInlineActive(r.text, sel(innerPos), true);
      _allInlineActive(r.text, sel(0), false);
    });

    test('selection including markers is active and toggles off', () {
      const text = '**Задачи**';
      expect(
        TextFormatting.isActive(text, sel(0, 10), TextFormat.bold),
        isTrue,
      );
      final result = TextFormatting.apply(text, sel(0, 10), TextFormat.bold);
      expect(result.text, 'Задачи');
    });

    test('multiline inline effects wrap across lines and stay active', () {
      const text = 'первая\nвторая\nтретья';
      var result = TextFormatting.apply(
        text,
        sel(0, text.length),
        TextFormat.bold,
      );
      expect(result.text, '**первая\nвторая\nтретья**');
      expect(
        TextFormatting.isActive(result.text, result.selection, TextFormat.bold),
        isTrue,
      );

      result = TextFormatting.apply(
        result.text,
        result.selection,
        TextFormat.italic,
      );
      result = TextFormatting.apply(
        result.text,
        result.selection,
        TextFormat.underline,
      );
      result = TextFormatting.apply(
        result.text,
        result.selection,
        TextFormat.strikethrough,
      );
      _allInlineActive(result.text, result.selection, true);

      final secondLinePos = result.text.indexOf('вторая') + 2;
      _allInlineActive(result.text, sel(secondLinePos), true);

      result = TextFormatting.apply(
        result.text,
        result.selection,
        TextFormat.bold,
      );
      expect(
        TextFormatting.isActive(result.text, result.selection, TextFormat.bold),
        isFalse,
      );
      expect(
        TextFormatting.isActive(
          result.text,
          result.selection,
          TextFormat.italic,
        ),
        isTrue,
      );
      expect(
        TextFormatting.isActive(
          result.text,
          result.selection,
          TextFormat.underline,
        ),
        isTrue,
      );
      expect(
        TextFormatting.isActive(
          result.text,
          result.selection,
          TextFormat.strikethrough,
        ),
        isTrue,
      );
    });

    test('selection spanning formatted and plain text is not active', () {
      const text = '**bold** plain';
      expect(
        TextFormatting.isActive(text, sel(0, text.length), TextFormat.bold),
        isFalse,
      );
      // After applying bold to the mixed selection, the whole text becomes bold.
      final result = TextFormatting.apply(
        text,
        sel(0, text.length),
        TextFormat.bold,
      );
      expect(
        TextFormatting.isActive(result.text, result.selection, TextFormat.bold),
        isTrue,
      );
    });

    test('multiline headings normalize mixed lines and toggle off only when all active', () {
      const text = '# One\ntwo\n## Three';
      var result = TextFormatting.apply(
        text,
        sel(0, text.length),
        TextFormat.h1,
      );
      expect(result.text, '# One\n# two\n# Three');
      expect(
        TextFormatting.isActive(result.text, result.selection, TextFormat.h1),
        isTrue,
      );

      result = TextFormatting.apply(
        result.text,
        result.selection,
        TextFormat.h1,
      );
      expect(result.text, 'One\ntwo\nThree');

      result = TextFormatting.apply(
        result.text,
        result.selection,
        TextFormat.h2,
      );
      expect(result.text, '## One\n## two\n## Three');
      result = TextFormatting.apply(
        result.text,
        result.selection,
        TextFormat.h2,
      );
      expect(result.text, 'One\ntwo\nThree');
    });

    test('multiline list normalizes lines with existing list items', () {
      const text = '- one\ntwo\n- three';
      var result = TextFormatting.apply(
        text,
        sel(0, text.length),
        TextFormat.bulletList,
      );
      expect(result.text, '- one\n- two\n- three');
      expect(
        TextFormatting.isActive(
          result.text,
          result.selection,
          TextFormat.bulletList,
        ),
        isTrue,
      );
      result = TextFormatting.apply(
        result.text,
        result.selection,
        TextFormat.bulletList,
      );
      expect(result.text, 'one\ntwo\nthree');
    });

    test('multiline selection of headings and list combined', () {
      const text = 'one\ntwo\nthree';
      var result = TextFormatting.apply(
        text,
        sel(0, text.length),
        TextFormat.h2,
      );
      expect(result.text, '## one\n## two\n## three');
      result = TextFormatting.apply(
        result.text,
        result.selection,
        TextFormat.bulletList,
      );
      expect(result.text, '- ## one\n- ## two\n- ## three');
      expect(
        TextFormatting.isActive(result.text, result.selection, TextFormat.h2),
        isTrue,
      );
      expect(
        TextFormatting.isActive(
          result.text,
          result.selection,
          TextFormat.bulletList,
        ),
        isTrue,
      );
    });

    test('multiline selection partially covering lines formats only intersecting lines', () {
      const text = 'one\ntwo\nthree\nfour';
      final start = text.indexOf('two') + 1;
      final end = text.indexOf('three') + 1;
      final result = TextFormatting.apply(
        text,
        sel(start, end),
        TextFormat.bulletList,
      );
      expect(result.text, 'one\n- two\n- three\nfour');
    });

    test(
      'inline formatting on selected word does not affect neighboring lines',
      () {
        const text = 'первая\nвторая\nтретья';
        final start = text.indexOf('вторая');
        final end = start + 'вторая'.length;
        final result = TextFormatting.apply(
          text,
          sel(start, end),
          TextFormat.bold,
        );
        expect(result.text, 'первая\n**вторая**\nтретья');
        expect(
          TextFormatting.isActive(
            result.text,
            result.selection,
            TextFormat.bold,
          ),
          isTrue,
        );
        expect(
          TextFormatting.isActive(result.text, sel(0), TextFormat.bold),
          isFalse,
        );
      },
    );

    test('horizontal rule and list prefixes remain line-oriented', () {
      const text = '---\n- item\nplain';
      final ruleResult = TextFormatting.apply(text, sel(0, 3), TextFormat.h1);
      expect(ruleResult.text, '# ---\n- item\nplain');
      final listResult = TextFormatting.apply(
        text,
        sel(4, 10),
        TextFormat.bulletList,
      );
      expect(listResult.text, '---\nitem\nplain');
    });
  });
}

List<List<T>> _permutations<T>(List<T> items) {
  if (items.length <= 1) {
    return [items];
  }
  final result = <List<T>>[];
  for (var i = 0; i < items.length; i++) {
    final rest = [...items]..removeAt(i);
    for (final perm in _permutations(rest)) {
      result.add([items[i], ...perm]);
    }
  }
  return result;
}

TextFormattingResult _applyAll(
  String text,
  TextSelection selection,
  List<TextFormat> formats,
) {
  var result = TextFormattingResult(text: text, selection: selection);
  for (final format in formats) {
    result = TextFormatting.apply(result.text, result.selection, format);
  }
  return result;
}

void _allInlineActive(String text, TextSelection selection, bool expected) {
  expect(TextFormatting.isActive(text, selection, TextFormat.bold), expected);
  expect(TextFormatting.isActive(text, selection, TextFormat.italic), expected);
  expect(
    TextFormatting.isActive(text, selection, TextFormat.underline),
    expected,
  );
  expect(
    TextFormatting.isActive(text, selection, TextFormat.strikethrough),
    expected,
  );
}
