import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:notes/core/editor/markdown_text_controller.dart';

String plainText(List<InlineSpan> spans) {
  final buffer = StringBuffer();
  void visit(InlineSpan span) {
    if (span is TextSpan) {
      buffer.write(span.text ?? '');
      for (final child in span.children ?? const <InlineSpan>[]) {
        visit(child);
      }
    }
  }

  for (final span in spans) {
    visit(span);
  }
  return buffer.toString();
}

List<TextSpan> flatten(List<InlineSpan> spans) {
  final result = <TextSpan>[];
  void visit(InlineSpan span) {
    if (span is TextSpan) {
      result.add(span);
      for (final child in span.children ?? const <InlineSpan>[]) {
        visit(child);
      }
    }
  }

  for (final span in spans) {
    visit(span);
  }
  return result;
}

void main() {
  const base = TextStyle(fontSize: 16, height: 1.5);

  test('bold markers are hidden and content is bold', () {
    final spans = buildMarkdownLineSpans('**Задачи**', base);
    expect(plainText(spans), '**Задачи**');
    final flat = flatten(spans);
    final markers = flat.where((s) => s.text == '**').toList();
    expect(markers, hasLength(2));
    expect(markers.every((s) => s.style!.fontSize == 0.1), isTrue);
    final content = flat.firstWhere((s) => s.text == 'Задачи');
    expect(content.style!.fontWeight, FontWeight.w700);
  });

  test('italic underline and strikethrough are parsed', () {
    final italic = flatten(buildMarkdownLineSpans('*курсив*', base))
        .firstWhere((s) => s.text == 'курсив');
    expect(italic.style!.fontStyle, FontStyle.italic);

    final underline = flatten(
      buildMarkdownLineSpans('<u>подчёркнуто</u>', base),
    ).firstWhere((s) => s.text == 'подчёркнуто');
    expect(underline.style!.decoration, TextDecoration.underline);

    final strike = flatten(buildMarkdownLineSpans('~~зачёркнуто~~', base))
        .firstWhere((s) => s.text == 'зачёркнуто');
    expect(strike.style!.decoration, TextDecoration.lineThrough);
  });

  test('headings hide prefixes and style text larger', () {
    final h1 = flatten(buildMarkdownLineSpans('# Заголовок', base));
    expect(h1.firstWhere((s) => s.text == '# ').style!.fontSize, 0.1);
    expect(h1.firstWhere((s) => s.text == 'Заголовок').style!.fontSize, 20);

    final h2 = flatten(buildMarkdownLineSpans('## Подзаголовок', base));
    expect(h2.firstWhere((s) => s.text == '## ').style!.fontSize, 0.1);
    expect(h2.firstWhere((s) => s.text == 'Подзаголовок').style!.fontSize, 18);
  });

  test('horizontal rule is detected and rendered as hidden text', () {
    expect(isMarkdownHorizontalRule('---'), isTrue);
    expect(isMarkdownHorizontalRule('  ---  '), isTrue);
    expect(isMarkdownHorizontalRule('--- text'), isFalse);
    final spans = buildMarkdownLineSpans('---', base);
    expect(plainText(spans), '---');
    expect(flatten(spans).single.style!.fontSize, 0.1);
  });

  test('full text spans preserve raw text including newlines', () {
    const raw = '# H1\n**bold** and *italic*\n---\n- item';
    final spans = buildMarkdownSpans(raw, base);
    expect(plainText(spans), raw);
  });

  test('list prefix is transparent and preserves content width', () {
    final spans = buildMarkdownLineSpans('- один', base);
    expect(plainText(spans), '- один');
    final flat = flatten(spans);
    final marker = flat.firstWhere((s) => s.text == '- ');
    expect(marker.style!.color, const Color(0x00000000));
    expect(marker.style!.fontSize, 16);
    final content = flat.firstWhere((s) => s.text == 'один');
    expect(content.style!.fontSize, 16);
    expect(isMarkdownListItem('- один'), isTrue);
    expect(isMarkdownListItem('один'), isFalse);
  });

  test('list item and heading prefixes combine correctly', () {
    final spans = buildMarkdownLineSpans('- ## Заголовок', base);
    expect(plainText(spans), '- ## Заголовок');
    final flat = flatten(spans);
    expect(
      flat.any(
        (s) => s.text == '- ' && s.style!.color == const Color(0x00000000),
      ),
      isTrue,
    );
    expect(
      flat.any((s) => s.text == '## ' && s.style!.fontSize == 0.1),
      isTrue,
    );
    final content = flat.firstWhere((s) => s.text == 'Заголовок');
    expect(content.style!.fontSize, 18);
    expect(content.style!.fontWeight, FontWeight.w700);
  });

  test('multiline inline state carries across newlines', () {
    final spans = buildMarkdownSpans('**один\nдва**', base);
    expect(plainText(spans), '**один\nдва**');
    final flat = flatten(spans);
    final one = flat.firstWhere((s) => s.text == 'один');
    final two = flat.firstWhere((s) => s.text == 'два');
    expect(one.style!.fontWeight, FontWeight.w700);
    expect(two.style!.fontWeight, FontWeight.w700);
  });

  test('all four nested effects style content and hide all markers', () {
    const raw = '***<u>~~text~~</u>***';
    final spans = buildMarkdownSpans(raw, base);
    expect(plainText(spans), raw);
    final content = flatten(spans).firstWhere((s) => s.text == 'text');
    expect(content.style!.fontWeight, FontWeight.w700);
    expect(content.style!.fontStyle, FontStyle.italic);
    expect(
      content.style!.decoration!.contains(TextDecoration.underline),
      isTrue,
    );
    expect(
      content.style!.decoration!.contains(TextDecoration.lineThrough),
      isTrue,
    );
    final hidden = flatten(spans)
        .where((s) => s.text != null && s.text!.contains('*'));
    expect(hidden, isNotEmpty);
    expect(hidden.every((s) => s.style!.fontSize == 0.1), isTrue);
  });

  test(
    'multiline heading and list render prefixes hidden/transparent per line',
    () {
      const raw = '# H1\n## H2\n- item\n---';
      final spans = buildMarkdownSpans(raw, base);
      expect(plainText(spans), raw);
      final flat = flatten(spans);
      expect(flat.firstWhere((s) => s.text == 'H1').style!.fontSize, 20);
      expect(flat.firstWhere((s) => s.text == 'H2').style!.fontSize, 18);
      expect(flat.firstWhere((s) => s.text == 'item').style!.fontSize, 16);
      expect(
        flat.any(
          (s) => s.text == '- ' && s.style!.color == const Color(0x00000000),
        ),
        isTrue,
      );
      expect(
        flat.any((s) => s.text == '---' && s.style!.fontSize == 0.1),
        isTrue,
      );
    },
  );

  test('notePreviewLine strips formatting and skips horizontal rules', () {
    expect(notePreviewLine('## Задачи'), 'Задачи');
    expect(notePreviewLine('# Заголовок'), 'Заголовок');
    expect(notePreviewLine('- пункт списка'), 'пункт списка');
    expect(notePreviewLine('**Жирный** и *курсив*'), 'Жирный и курсив');
    expect(
      notePreviewLine('~~зачёркнуто~~ <u>подчёркнуто</u>'),
      'зачёркнуто подчёркнуто',
    );
    expect(notePreviewLine('---\n## Настоящая строка'), 'Настоящая строка');
    expect(notePreviewLine('---\n\n**Вторая** строка'), 'Вторая строка');
    expect(notePreviewLine('- ## Список с заголовком'), 'Список с заголовком');
    expect(notePreviewLine(''), '');
  });
}
