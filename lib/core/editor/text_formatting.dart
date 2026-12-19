import 'package:flutter/services.dart';

enum TextFormat { h1, h2, bold, italic, underline, strikethrough, bulletList }

class TextFormattingResult {
  const TextFormattingResult({required this.text, required this.selection});

  final String text;
  final TextSelection selection;
}

class TextFormatting {
  TextFormatting._();

  static const String h1Prefix = '# ';
  static const String h2Prefix = '## ';
  static const String listPrefix = '- ';
  static const String boldMarker = '**';
  static const String italicMarker = '*';
  static const String underlineOpen = '<u>';
  static const String underlineClose = '</u>';
  static const String strikethroughMarker = '~~';

  static TextFormattingResult apply(
    String text,
    TextSelection selection,
    TextFormat format,
  ) {
    final normalized = _normalizeSelection(text, selection);
    switch (format) {
      case TextFormat.h1:
      case TextFormat.h2:
      case TextFormat.bulletList:
        return _applyLineFormat(text, normalized, format);
      case TextFormat.bold:
        return _applyInline(text, normalized, boldMarker, boldMarker);
      case TextFormat.italic:
        return _applyInline(text, normalized, italicMarker, italicMarker);
      case TextFormat.underline:
        return _applyInline(text, normalized, underlineOpen, underlineClose);
      case TextFormat.strikethrough:
        return _applyInline(
          text,
          normalized,
          strikethroughMarker,
          strikethroughMarker,
        );
    }
  }

  static bool isActive(
    String text,
    TextSelection selection,
    TextFormat format,
  ) {
    final normalized = _normalizeSelection(text, selection);
    switch (format) {
      case TextFormat.h1:
        return _linesInSelection(
          text,
          normalized,
        ).every((line) => _parseLine(line.line).heading == _LineHeading.h1);
      case TextFormat.h2:
        return _linesInSelection(
          text,
          normalized,
        ).every((line) => _parseLine(line.line).heading == _LineHeading.h2);
      case TextFormat.bulletList:
        return _linesInSelection(
          text,
          normalized,
        ).every((line) => _parseLine(line.line).hasList);
      case TextFormat.bold:
        return _isInlineActive(text, normalized, boldMarker, boldMarker);
      case TextFormat.italic:
        return _isInlineActive(text, normalized, italicMarker, italicMarker);
      case TextFormat.underline:
        return _isInlineActive(text, normalized, underlineOpen, underlineClose);
      case TextFormat.strikethrough:
        return _isInlineActive(
          text,
          normalized,
          strikethroughMarker,
          strikethroughMarker,
        );
    }
  }

  static TextSelection _normalizeSelection(
    String text,
    TextSelection selection,
  ) {
    final int start;
    final int end;
    if (!selection.isValid) {
      start = text.length;
      end = text.length;
    } else {
      start = selection.start.clamp(0, text.length);
      end = selection.end.clamp(0, text.length);
    }
    return TextSelection(baseOffset: start, extentOffset: end);
  }

  static TextFormattingResult _applyInline(
    String text,
    TextSelection selection,
    String open,
    String close,
  ) {
    var start = selection.start;
    var end = selection.end;
    if (start == end) {
      final word = _wordRangeAt(text, start);
      if (word == null) {
        final insertion = '$open$close';
        final newText = text.replaceRange(start, start, insertion);
        return TextFormattingResult(
          text: newText,
          selection: TextSelection.collapsed(offset: start + open.length),
        );
      }
      start = word.start;
      end = word.end;
    }

    // Trim surrounding whitespace so markers wrap the actual text.
    var innerStart = start;
    var innerEnd = end;
    while (innerStart < innerEnd && _isWhitespace(text[innerStart])) {
      innerStart++;
    }
    while (innerEnd > innerStart && _isWhitespace(text[innerEnd - 1])) {
      innerEnd--;
    }
    if (innerStart == innerEnd) {
      return TextFormattingResult(text: text, selection: selection);
    }

    final selected = text.substring(innerStart, innerEnd);
    // Markers inside the selection.
    if (selected.length >= open.length + close.length &&
        selected.startsWith(open) &&
        selected.endsWith(close)) {
      final inner = selected.substring(
        open.length,
        selected.length - close.length,
      );
      final newText = text.replaceRange(innerStart, innerEnd, inner);
      return TextFormattingResult(
        text: newText,
        selection: TextSelection(
          baseOffset: innerStart,
          extentOffset: innerStart + inner.length,
        ),
      );
    }

    // If the format is already active around this range (possibly nested
    // under other formats), remove the enclosing marker pair.
    if (_isRangeActive(text, innerStart, innerEnd, open, close)) {
      final pair = _findEnclosingPair(text, innerStart, innerEnd, open, close);
      if (pair != null) {
        var newText = text.replaceRange(
          pair.closePos,
          pair.closePos + pair.closeLen,
          '',
        );
        newText = newText.replaceRange(
          pair.openPos,
          pair.openPos + pair.openLen,
          '',
        );
        return TextFormattingResult(
          text: newText,
          selection: TextSelection(
            baseOffset: innerStart - pair.openLen,
            extentOffset: innerEnd - pair.openLen,
          ),
        );
      }
    }

    final wrapped = '$open$selected$close';
    final newText = text.replaceRange(innerStart, innerEnd, wrapped);
    return TextFormattingResult(
      text: newText,
      selection: TextSelection(
        baseOffset: innerStart + open.length,
        extentOffset: innerEnd + open.length,
      ),
    );
  }

  static bool _isInlineActive(
    String text,
    TextSelection selection,
    String open,
    String close,
  ) {
    var start = selection.start;
    var end = selection.end;
    if (start == end) {
      final word = _wordRangeAt(text, start);
      if (word == null) {
        return false;
      }
      start = word.start;
      end = word.end;
    }
    while (start < end && _isWhitespace(text[start])) {
      start++;
    }
    while (end > start && _isWhitespace(text[end - 1])) {
      end--;
    }
    if (start == end) {
      return false;
    }
    final selected = text.substring(start, end);
    if (selected.length >= open.length + close.length &&
        selected.startsWith(open) &&
        selected.endsWith(close)) {
      return true;
    }
    return _isRangeActive(text, start, end, open, close);
  }

  static bool _isRangeActive(
    String text,
    int start,
    int end,
    String open,
    String close,
  ) {
    final stateStart = _inlineStateAt(text, start);
    final stateEnd = _inlineStateAt(text, end);
    return stateStart.active(open, close) && stateEnd.active(open, close);
  }

  static _InlineState _inlineStateAt(String text, int position) {
    final limit = position.clamp(0, text.length);
    var bold = false;
    var italic = false;
    var underline = false;
    var strikethrough = false;
    var i = 0;
    while (i < limit) {
      if (text.startsWith('</u>', i)) {
        underline = false;
        i += 4;
        continue;
      }
      if (text.startsWith('<u>', i)) {
        underline = true;
        i += 3;
        continue;
      }
      if (text.startsWith('**', i)) {
        bold = !bold;
        i += 2;
        continue;
      }
      if (text.startsWith('~~', i)) {
        strikethrough = !strikethrough;
        i += 2;
        continue;
      }
      if (text[i] == '*') {
        italic = !italic;
        i += 1;
        continue;
      }
      i++;
    }
    return _InlineState(
      bold: bold,
      italic: italic,
      underline: underline,
      strikethrough: strikethrough,
    );
  }

  static _MarkerPair? _findEnclosingPair(
    String text,
    int innerStart,
    int innerEnd,
    String open,
    String close,
  ) {
    final isUnderline = open == underlineOpen;
    final isItalic = open == italicMarker;
    final isBold = open == boldMarker;
    final isStrike = open == strikethroughMarker;
    final stack = <int>[];
    var i = 0;
    _MarkerPair? best;

    void recordToggle(int markerPos, int markerLen) {
      if (stack.isEmpty) {
        stack.add(markerPos);
      } else {
        final openPos = stack.removeLast();
        if (openPos < innerStart && markerPos >= innerEnd) {
          if (best == null || openPos > best!.openPos) {
            best = _MarkerPair(
              openPos: openPos,
              openLen: isUnderline ? underlineOpen.length : markerLen,
              closePos: markerPos,
              closeLen: isUnderline ? underlineClose.length : markerLen,
            );
          }
        }
      }
    }

    while (i < text.length) {
      if (isUnderline) {
        if (text.startsWith('<u>', i)) {
          stack.add(i);
          i += underlineOpen.length;
          continue;
        }
        if (text.startsWith('</u>', i)) {
          if (stack.isNotEmpty) {
            final openPos = stack.removeLast();
            if (openPos < innerStart && i >= innerEnd) {
              if (best == null || openPos > best!.openPos) {
                best = _MarkerPair(
                  openPos: openPos,
                  openLen: underlineOpen.length,
                  closePos: i,
                  closeLen: underlineClose.length,
                );
              }
            }
          }
          i += underlineClose.length;
          continue;
        }
      } else if (isBold) {
        if (text.startsWith('**', i)) {
          recordToggle(i, 2);
          i += 2;
          continue;
        }
      } else if (isStrike) {
        if (text.startsWith('~~', i)) {
          recordToggle(i, 2);
          i += 2;
          continue;
        }
      } else if (isItalic) {
        if (text.startsWith('**', i)) {
          // This is a bold marker; skip both stars.
          i += 2;
          continue;
        }
        if (text[i] == '*') {
          recordToggle(i, 1);
          i += 1;
          continue;
        }
      }
      i++;
    }
    return best;
  }

  static TextFormattingResult _applyLineFormat(
    String text,
    TextSelection selection,
    TextFormat format,
  ) {
    final lines = _linesInSelection(text, selection);
    if (lines.isEmpty) {
      return TextFormattingResult(text: text, selection: selection);
    }
    bool allHave(TextFormat format) {
      return lines.every((line) {
        final parsed = _parseLine(line.line);
        switch (format) {
          case TextFormat.h1:
            return parsed.heading == _LineHeading.h1;
          case TextFormat.h2:
            return parsed.heading == _LineHeading.h2;
          case TextFormat.bulletList:
            return parsed.hasList;
          default:
            return false;
        }
      });
    }

    final allActive = allHave(format);
    final changes = <_LineChange>[];
    for (final line in lines) {
      final old = line.line;
      final parsed = _parseLine(old);
      var hasList = parsed.hasList;
      var heading = parsed.heading;
      switch (format) {
        case TextFormat.h1:
          heading = allActive ? _LineHeading.none : _LineHeading.h1;
        case TextFormat.h2:
          heading = allActive ? _LineHeading.none : _LineHeading.h2;
        case TextFormat.bulletList:
          hasList = !allActive;
        default:
          break;
      }
      final newLine = _composeLine(
        hasList: hasList,
        heading: heading,
        content: parsed.content,
      );
      if (newLine != old) {
        final oldPrefixLen = parsed.prefixLength;
        final newPrefixLen = _composeLine(
          hasList: hasList,
          heading: heading,
          content: '',
        ).length;
        changes.add(
          _LineChange(
            start: line.start,
            oldLine: old,
            newLine: newLine,
            removeLen: oldPrefixLen,
            addLen: newPrefixLen,
          ),
        );
      }
    }
    if (changes.isEmpty) {
      return TextFormattingResult(text: text, selection: selection);
    }

    var newText = text;
    for (final change in changes.reversed) {
      newText = newText.replaceRange(
        change.start,
        change.start + change.oldLine.length,
        change.newLine,
      );
    }

    int mapPosition(int position) {
      var shift = 0;
      for (final change in changes) {
        if (position < change.start) {
          break;
        }
        if (position < change.start + change.removeLen) {
          return change.start + shift + change.addLen;
        }
        shift += change.addLen - change.removeLen;
      }
      return position + shift;
    }

    final newStart = mapPosition(selection.start);
    final newEnd = mapPosition(selection.end);
    return TextFormattingResult(
      text: newText,
      selection: TextSelection(baseOffset: newStart, extentOffset: newEnd),
    );
  }

  static List<_LineSlice> _linesInSelection(
    String text,
    TextSelection selection,
  ) {
    var start = selection.start;
    var end = selection.end;
    if (start == end) {
      start = text.lastIndexOf('\n', start > 0 ? start - 1 : 0) + 1;
      if (selection.start == 0) {
        start = 0;
      }
      final newline = text.indexOf('\n', selection.end);
      end = newline == -1 ? text.length : newline;
    } else {
      // A selection ending right after a newline should not include the next line.
      if (end > start && end <= text.length && text[end - 1] == '\n') {
        end -= 1;
      }
    }
    final result = <_LineSlice>[];
    var lineStart = text.lastIndexOf('\n', start > 0 ? start - 1 : 0) + 1;
    if (start == 0) {
      lineStart = 0;
    }
    while (lineStart <= end && lineStart <= text.length) {
      final newline = text.indexOf('\n', lineStart);
      final lineEnd = newline == -1 ? text.length : newline;
      result.add(
        _LineSlice(start: lineStart, line: text.substring(lineStart, lineEnd)),
      );
      if (newline == -1 || newline >= end) {
        break;
      }
      lineStart = newline + 1;
    }
    if (result.isEmpty) {
      final lineEnd = text.indexOf('\n', start);
      result.add(
        _LineSlice(
          start: start,
          line: text.substring(start, lineEnd == -1 ? text.length : lineEnd),
        ),
      );
    }
    return result;
  }

  static _TextRange? _wordRangeAt(String text, int offset) {
    bool isWordChar(String ch) => RegExp(r'[\wА-Яа-яЁё]').hasMatch(ch);
    var start = offset.clamp(0, text.length);
    var end = start;
    while (start > 0 && isWordChar(text[start - 1])) {
      start--;
    }
    while (end < text.length && isWordChar(text[end])) {
      end++;
    }
    if (start == end) {
      return null;
    }
    return _TextRange(start: start, end: end);
  }

  static bool _isWhitespace(String ch) => ch.trim().isEmpty;
}

class _LineSlice {
  const _LineSlice({required this.start, required this.line});
  final int start;
  final String line;
}

class _LineChange {
  const _LineChange({
    required this.start,
    required this.oldLine,
    required this.newLine,
    required this.removeLen,
    required this.addLen,
  });

  final int start;
  final String oldLine;
  final String newLine;
  final int removeLen;
  final int addLen;
}

class _TextRange {
  const _TextRange({required this.start, required this.end});
  final int start;
  final int end;
}

class _InlineState {
  const _InlineState({
    required this.bold,
    required this.italic,
    required this.underline,
    required this.strikethrough,
  });

  final bool bold;
  final bool italic;
  final bool underline;
  final bool strikethrough;

  bool active(String open, String close) {
    if (open == TextFormatting.boldMarker) return bold;
    if (open == TextFormatting.italicMarker) return italic;
    if (open == TextFormatting.underlineOpen) return underline;
    if (open == TextFormatting.strikethroughMarker) return strikethrough;
    return false;
  }
}

class _MarkerPair {
  const _MarkerPair({
    required this.openPos,
    required this.openLen,
    required this.closePos,
    required this.closeLen,
  });

  final int openPos;
  final int openLen;
  final int closePos;
  final int closeLen;
}

enum _LineHeading { none, h1, h2 }

class _ParsedLine {
  const _ParsedLine({
    required this.hasList,
    required this.heading,
    required this.content,
    required this.prefixLength,
  });

  final bool hasList;
  final _LineHeading heading;
  final String content;
  final int prefixLength;
}

_ParsedLine _parseLine(String line) {
  var index = 0;
  var hasList = false;
  if (line.startsWith(TextFormatting.listPrefix)) {
    hasList = true;
    index += TextFormatting.listPrefix.length;
  }
  var heading = _LineHeading.none;
  if (line.startsWith(TextFormatting.h2Prefix, index)) {
    heading = _LineHeading.h2;
    index += TextFormatting.h2Prefix.length;
  } else if (line.startsWith(TextFormatting.h1Prefix, index)) {
    heading = _LineHeading.h1;
    index += TextFormatting.h1Prefix.length;
  }
  return _ParsedLine(
    hasList: hasList,
    heading: heading,
    content: line.substring(index),
    prefixLength: index,
  );
}

String _composeLine({
  required bool hasList,
  required _LineHeading heading,
  required String content,
}) {
  final buffer = StringBuffer();
  if (hasList) buffer.write(TextFormatting.listPrefix);
  switch (heading) {
    case _LineHeading.h1:
      buffer.write(TextFormatting.h1Prefix);
    case _LineHeading.h2:
      buffer.write(TextFormatting.h2Prefix);
    case _LineHeading.none:
      break;
  }
  buffer.write(content);
  return buffer.toString();
}
