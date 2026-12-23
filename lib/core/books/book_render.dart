import 'package:flutter/gestures.dart';
import 'package:flutter/painting.dart';

import 'book_models.dart';

/// Returns the block-level text style for a book block.
TextStyle bookBlockStyle(BookBlock block, TextStyle base) {
  switch (block.type) {
    case BookBlockType.heading:
      final scale = switch (block.level) {
        <= 1 => 1.65,
        2 => 1.45,
        3 => 1.28,
        4 => 1.18,
        5 => 1.1,
        _ => 1.05,
      };
      final baseSize = base.fontSize ?? 18;
      return base.copyWith(
        fontSize: baseSize * scale,
        fontWeight: FontWeight.w700,
        height: 1.25,
      );
    case BookBlockType.quote:
      return base.copyWith(fontStyle: FontStyle.italic);
    case BookBlockType.paragraph:
    case BookBlockType.listItem:
    case BookBlockType.separator:
    case BookBlockType.spacer:
    case BookBlockType.image:
      return base;
  }
}

double bookBlockIndent(BookBlock block, double unit) {
  switch (block.type) {
    case BookBlockType.quote:
      return unit * (block.level <= 0 ? 1 : block.level).toDouble();
    case BookBlockType.listItem:
      return unit * (block.level + 1);
    case BookBlockType.heading:
    case BookBlockType.paragraph:
    case BookBlockType.separator:
    case BookBlockType.spacer:
    case BookBlockType.image:
      return 0;
  }
}

/// Builds a styled [InlineSpan] for a block while preserving exact raw length.
InlineSpan buildBookBlockSpan(
  BookBlock block,
  TextStyle base, {
  TapGestureRecognizer Function(String target)? linkRecognizer,
}) {
  final text = block.text;
  final blockStyle = bookBlockStyle(block, base);
  if (text.isEmpty) {
    return TextSpan(text: '', style: blockStyle);
  }
  final boundaries = <int>{0, text.length};
  for (final range in block.styles) {
    final start = range.start.clamp(0, text.length);
    final end = range.end.clamp(0, text.length);
    if (end > start) {
      boundaries.add(start);
      boundaries.add(end);
    }
  }
  for (final link in block.links) {
    final start = link.start.clamp(0, text.length);
    final end = link.end.clamp(0, text.length);
    if (end > start) {
      boundaries.add(start);
      boundaries.add(end);
    }
  }
  final sorted = boundaries.toList()..sort();
  final spans = <InlineSpan>[];
  for (var i = 0; i < sorted.length - 1; i++) {
    final start = sorted[i];
    final end = sorted[i + 1];
    if (end <= start) continue;
    var style = blockStyle;
    for (final range in block.styles) {
      if (range.start <= start && range.end >= end) {
        style = _applyInlineStyle(style, range.style);
      }
    }
    String? linkTarget;
    for (final link in block.links) {
      if (link.start <= start && link.end >= end) {
        linkTarget = link.target;
        break;
      }
    }
    if (linkTarget != null) {
      style = style.copyWith(
        color: const Color(0xFF1A6FC4),
        decoration: TextDecoration.underline,
      );
    }
    spans.add(
      TextSpan(
        text: text.substring(start, end),
        style: style,
        recognizer: linkTarget == null || linkRecognizer == null
            ? null
            : linkRecognizer(linkTarget),
      ),
    );
  }
  return TextSpan(style: blockStyle, children: spans);
}

TextStyle _applyInlineStyle(TextStyle style, BookInlineStyle inline) {
  var result = style;
  if (inline.bold) result = result.copyWith(fontWeight: FontWeight.w700);
  if (inline.italic) result = result.copyWith(fontStyle: FontStyle.italic);
  final decorations = <TextDecoration>[
    if (inline.underline) TextDecoration.underline,
    if (inline.strikethrough) TextDecoration.lineThrough,
  ];
  if (decorations.isNotEmpty) {
    result = result.copyWith(decoration: TextDecoration.combine(decorations));
  }
  if (inline.code) {
    result = result.copyWith(
      fontFamily: 'monospace',
      backgroundColor: const Color(0x12000000),
    );
  }
  return result;
}
