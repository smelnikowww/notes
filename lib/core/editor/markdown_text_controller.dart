import 'package:material_ui/material_ui.dart';

import 'note_links.dart';

/// Inline formatting state carried across lines by the lightweight markup
/// renderer (emphasis markers may span line breaks).
class MarkdownInlineState {
  const MarkdownInlineState({
    this.bold = false,
    this.italic = false,
    this.underline = false,
    this.strikethrough = false,
  });

  final bool bold;
  final bool italic;
  final bool underline;
  final bool strikethrough;

  MarkdownInlineState copyWith({
    bool? bold,
    bool? italic,
    bool? underline,
    bool? strikethrough,
  }) {
    return MarkdownInlineState(
      bold: bold ?? this.bold,
      italic: italic ?? this.italic,
      underline: underline ?? this.underline,
      strikethrough: strikethrough ?? this.strikethrough,
    );
  }
}

class MarkdownLineRender {
  const MarkdownLineRender({required this.spans, required this.state});

  final List<InlineSpan> spans;
  final MarkdownInlineState state;
}

/// TextEditingController that renders the lightweight txt markup visually:
/// hidden syntax markers, headings, bold/italic/underline/strikethrough, lists
/// and horizontal rules. The underlying controller text stays raw txt.
class MarkdownTextController extends TextEditingController {
  MarkdownTextController({super.text});

  @override
  TextSpan buildTextSpan({
    required BuildContext context,
    TextStyle? style,
    required bool withComposing,
  }) {
    final baseStyle = style ?? const TextStyle();
    return TextSpan(
      style: baseStyle,
      children: buildMarkdownSpans(text, baseStyle),
    );
  }
}

final RegExp _rulePattern = RegExp(r'^\s*---\s*$');

bool isMarkdownHorizontalRule(String line) => _rulePattern.hasMatch(line);

bool isMarkdownListItem(String line) => line.startsWith('- ');

TextStyle _markerStyle(TextStyle base) {
  return base.copyWith(
    color: const Color(0x00000000),
    fontSize: 0.1,
    height: 1.0,
    letterSpacing: 0,
    decoration: TextDecoration.none,
    fontWeight: FontWeight.normal,
    fontStyle: FontStyle.normal,
  );
}

/// Invisible but keeps the width of "- " so list text stays indented and the
/// editor can draw a bullet overlay at the line start.
TextStyle _listMarkerStyle(TextStyle base) {
  return base.copyWith(
    color: const Color(0x00000000),
    decoration: TextDecoration.none,
    fontWeight: FontWeight.normal,
    fontStyle: FontStyle.normal,
  );
}

List<InlineSpan> buildMarkdownSpans(String text, TextStyle baseStyle) {
  final lines = text.split('\n');
  final spans = <InlineSpan>[];
  var state = const MarkdownInlineState();
  for (var i = 0; i < lines.length; i++) {
    final rendered = buildMarkdownLineSpansWithState(
      lines[i],
      baseStyle,
      state,
    );
    spans.addAll(rendered.spans);
    state = rendered.state;
    if (i != lines.length - 1) {
      spans.add(TextSpan(text: '\n', style: baseStyle));
    }
  }
  return spans;
}

List<InlineSpan> buildMarkdownLineSpans(String line, TextStyle baseStyle) {
  return buildMarkdownLineSpansWithState(
    line,
    baseStyle,
    const MarkdownInlineState(),
  ).spans;
}

MarkdownLineRender buildMarkdownLineSpansWithState(
  String line,
  TextStyle baseStyle,
  MarkdownInlineState initialState,
) {
  if (line.isEmpty) {
    return MarkdownLineRender(
      spans: [TextSpan(text: line, style: baseStyle)],
      state: initialState,
    );
  }
  if (isMarkdownHorizontalRule(line)) {
    return MarkdownLineRender(
      spans: [TextSpan(text: line, style: _markerStyle(baseStyle))],
      state: initialState,
    );
  }

  final markerStyle = _markerStyle(baseStyle);
  var inlineStart = 0;
  var lineStyle = baseStyle;
  final prefixSpans = <InlineSpan>[];
  if (isMarkdownListItem(line)) {
    inlineStart = 2;
    prefixSpans.add(TextSpan(text: '- ', style: _listMarkerStyle(baseStyle)));
  }
  if (line.startsWith('## ', inlineStart)) {
    inlineStart += 3;
    lineStyle = baseStyle.copyWith(fontSize: 18, fontWeight: FontWeight.w700);
    prefixSpans.add(TextSpan(text: '## ', style: markerStyle));
  } else if (line.startsWith('# ', inlineStart)) {
    inlineStart += 2;
    lineStyle = baseStyle.copyWith(fontSize: 20, fontWeight: FontWeight.w800);
    prefixSpans.add(TextSpan(text: '# ', style: markerStyle));
  }

  final spans = <InlineSpan>[...prefixSpans];
  var state = initialState;
  final buffer = StringBuffer();

  TextStyle currentStyle() {
    var style = lineStyle;
    if (state.bold) style = style.copyWith(fontWeight: FontWeight.w700);
    if (state.italic) style = style.copyWith(fontStyle: FontStyle.italic);
    final decorations = <TextDecoration>[
      if (state.underline) TextDecoration.underline,
      if (state.strikethrough) TextDecoration.lineThrough,
    ];
    if (decorations.isNotEmpty) {
      style = style.copyWith(decoration: TextDecoration.combine(decorations));
    }
    return style;
  }

  void flush() {
    if (buffer.isEmpty) {
      return;
    }
    spans.add(TextSpan(text: buffer.toString(), style: currentStyle()));
    buffer.clear();
  }

  var i = inlineStart;
  while (i < line.length) {
    if (line.startsWith('[[', i)) {
      final close = line.indexOf(']]', i + 2);
      if (close != -1) {
        final rawLink = line.substring(i, close + 2);
        final links = parseTextLinks(rawLink);
        if (links.length == 1 &&
            links.first.start == 0 &&
            links.first.end == rawLink.length) {
          final link = links.first;
          flush();
          if (link.visibleStart > 0) {
            spans.add(
              TextSpan(
                text: rawLink.substring(0, link.visibleStart),
                style: markerStyle,
              ),
            );
          }
          final linkStyle = currentStyle().copyWith(
            color: const Color(0xFF1A6FC4),
            decoration: TextDecoration.underline,
          );
          spans.add(
            TextSpan(
              text: rawLink.substring(link.visibleStart, link.visibleEnd),
              style: linkStyle,
            ),
          );
          if (link.visibleEnd < rawLink.length) {
            spans.add(
              TextSpan(
                text: rawLink.substring(link.visibleEnd),
                style: markerStyle,
              ),
            );
          }
          i = close + 2;
          continue;
        }
      }
    }
    if (line.startsWith('</u>', i)) {
      flush();
      spans.add(TextSpan(text: '</u>', style: markerStyle));
      state = state.copyWith(underline: false);
      i += 4;
      continue;
    }
    if (line.startsWith('<u>', i)) {
      flush();
      spans.add(TextSpan(text: '<u>', style: markerStyle));
      state = state.copyWith(underline: true);
      i += 3;
      continue;
    }
    if (line.startsWith('**', i)) {
      flush();
      spans.add(TextSpan(text: '**', style: markerStyle));
      state = state.copyWith(bold: !state.bold);
      i += 2;
      continue;
    }
    if (line.startsWith('~~', i)) {
      flush();
      spans.add(TextSpan(text: '~~', style: markerStyle));
      state = state.copyWith(strikethrough: !state.strikethrough);
      i += 2;
      continue;
    }
    if (line[i] == '*') {
      flush();
      spans.add(TextSpan(text: '*', style: markerStyle));
      state = state.copyWith(italic: !state.italic);
      i += 1;
      continue;
    }
    buffer.write(line[i]);
    i++;
  }
  flush();
  return MarkdownLineRender(spans: spans, state: state);
}

/// Returns the first meaningful line of a note as plain text without markup,
/// suitable for list previews. Markers (`# `, `- `, `**`, `*`, `~~`, `<u>`)
/// are removed; horizontal-rule lines are skipped.
String notePreviewLine(String content) {
  for (final rawLine in content.split('\n')) {
    final trimmed = rawLine.trim();
    if (trimmed.isEmpty || isMarkdownHorizontalRule(rawLine)) {
      continue;
    }
    var plain = trimmed;
    if (plain.startsWith('- ')) {
      plain = plain.substring(2);
    }
    if (plain.startsWith('## ')) {
      plain = plain.substring(3);
    } else if (plain.startsWith('# ')) {
      plain = plain.substring(2);
    }
    plain = stripLinkMarkup(plain);
    plain = plain
        .replaceAll('<u>', '')
        .replaceAll('</u>', '')
        .replaceAll('**', '')
        .replaceAll('~~', '')
        .replaceAll('*', '')
        .trim();
    if (plain.isNotEmpty) {
      return plain;
    }
  }
  return '';
}
