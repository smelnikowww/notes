import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:notes/core/editor/markdown_text_controller.dart';
import 'package:notes/core/editor/note_links.dart';

void main() {
  test('parses note links, aliases, paths and attachments', () {
    const text =
        'См. [[Заметка]] и [[Папка/Вторая|подпись]], файл [[фото.png]], '
        'явно [[Вложение:документ.pdf|Документ]].';
    final links = parseTextLinks(text);
    expect(links, hasLength(4));
    expect(links[0].target, 'Заметка');
    expect(links[0].displayText, 'Заметка');
    expect(links[0].explicitAttachment, isFalse);
    expect(links[0].rawText(text), '[[Заметка]]');

    expect(links[1].target, 'Папка/Вторая');
    expect(links[1].alias, 'подпись');
    expect(links[1].displayText, 'подпись');
    expect(links[1].rawText(text), '[[Папка/Вторая|подпись]]');

    expect(links[2].target, 'фото.png');
    expect(links[2].explicitAttachment, isFalse);

    expect(links[3].target, 'документ.pdf');
    expect(links[3].explicitAttachment, isTrue);
    expect(links[3].displayText, 'Документ');
  });

  test('ignores malformed or empty links', () {
    const text = '[[ ]] [[не закрыт [[|x]] [[норм]] текст';
    final links = parseTextLinks(text);
    expect(links, hasLength(1));
    expect(links.single.target, 'норм');
  });

  test('finds link at raw offset and strips markup for previews', () {
    const text = 'Начало [[Заметка|тут]] конец';
    final links = parseTextLinks(text);
    expect(linkAtOffset(text, links.first.start), isNotNull);
    expect(linkAtOffset(text, links.first.end), isNotNull);
    expect(linkAtOffset(text, 0), isNull);
    expect(linkAtOffset(text, text.length), isNull);
    expect(stripLinkMarkup(text), 'Начало тут конец');
    expect(notePreviewLine('[[Заметка|тут]]\nвторая'), 'тут');
  });

  test('renderer preserves raw length and styles visible link text', () {
    const line = 'См. [[Заметка|тут]] и [[фото.png]]';
    final spans = buildMarkdownLineSpans(line, const TextStyle(fontSize: 16));
    final combined = TextSpan(children: spans);
    expect(combined.toPlainText(), line);
    final visible = <TextSpan>[];
    void collect(InlineSpan span) {
      if (span is TextSpan) {
        if (span.text != null && span.text!.isNotEmpty) {
          visible.add(span);
        }
        for (final child in span.children ?? const <InlineSpan>[]) {
          collect(child);
        }
      }
    }

    for (final span in spans) {
      collect(span);
    }
    final linkSpan = visible.firstWhere((span) => span.text == 'тут');
    expect(linkSpan.style?.color, const Color(0xFF1A6FC4));
    expect(linkSpan.style?.decoration, TextDecoration.underline);
    expect(
      visible.any(
        (span) =>
            span.text == 'фото.png' &&
            span.style?.color == const Color(0xFF1A6FC4),
      ),
      isTrue,
    );
    expect(
      visible.any(
        (span) =>
            span.text!.contains('[[') &&
            span.style?.color != const Color(0x00000000),
      ),
      isFalse,
    );
    expect(
      visible.any(
        (span) =>
            span.text == '[[' && span.style?.color == const Color(0x00000000),
      ),
      isTrue,
    );
  });
}

extension on TextLink {
  String rawText(String source) => source.substring(start, end);
}
