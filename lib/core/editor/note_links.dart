/// Lightweight Obsidian-like text links inside `*.txt` notes.
///
/// Supported forms:
/// - `[[Заметка]]`, `[[Папка/Заметка]]`, `[[...|подпись]]`
/// - `[[файл.png]]` (attachment of the current note)
/// - `[[Вложение:файл.png|подпись]]` / `[[Вложение:<uuid>|подпись]]`
class TextLink {
  const TextLink({
    required this.start,
    required this.end,
    required this.visibleStart,
    required this.visibleEnd,
    required this.target,
    required this.displayText,
    required this.explicitAttachment,
    this.alias,
  });

  /// Raw link range including `[[` and `]]`.
  final int start;
  final int end;

  /// Range of the visible text inside [start]..[end] in the raw string.
  final int visibleStart;
  final int visibleEnd;

  final String target;
  final String displayText;
  final String? alias;
  final bool explicitAttachment;
}

final RegExp _linkPattern = RegExp(r'\[\[([^\[\]\n]+)\]\]');

List<TextLink> parseTextLinks(String text) {
  final links = <TextLink>[];
  for (final match in _linkPattern.allMatches(text)) {
    final inner = match.group(1)!;
    final pipe = inner.indexOf('|');
    final rawTarget = pipe == -1 ? inner : inner.substring(0, pipe);
    final targetTrimmed = rawTarget.trim();
    if (targetTrimmed.isEmpty) {
      continue;
    }
    final targetStartInInner = inner.indexOf(targetTrimmed);
    String target = targetTrimmed;
    var explicitAttachment = false;
    var targetStartAfterPrefix = targetStartInInner;

    final prefixMatch = RegExp(
      r'^Вложение\s*:\s*',
      caseSensitive: false,
    ).firstMatch(targetTrimmed);
    if (prefixMatch != null) {
      explicitAttachment = true;
      final afterPrefix = targetTrimmed.substring(prefixMatch.end);
      target = afterPrefix.trim();
      if (target.isEmpty) {
        continue;
      }
      targetStartAfterPrefix =
          targetStartInInner + prefixMatch.end + afterPrefix.indexOf(target);
    }

    String? alias;
    int visibleStart;
    int visibleEnd;
    String displayText;
    if (pipe == -1) {
      visibleStart = match.start + 2 + targetStartAfterPrefix;
      visibleEnd = visibleStart + target.length;
      displayText = target;
    } else {
      final rawAlias = inner.substring(pipe + 1);
      final aliasTrimmed = rawAlias.trim();
      if (aliasTrimmed.isEmpty) {
        continue;
      }
      alias = aliasTrimmed;
      final aliasIndexInInner = pipe + 1 + rawAlias.indexOf(aliasTrimmed);
      visibleStart = match.start + 2 + aliasIndexInInner;
      visibleEnd = visibleStart + aliasTrimmed.length;
      displayText = aliasTrimmed;
    }
    links.add(
      TextLink(
        start: match.start,
        end: match.end,
        visibleStart: visibleStart,
        visibleEnd: visibleEnd,
        target: target,
        displayText: displayText,
        explicitAttachment: explicitAttachment,
        alias: alias,
      ),
    );
  }
  return links;
}

/// Returns the link whose raw range contains [offset].
TextLink? linkAtOffset(String text, int offset) {
  if (offset < 0 || offset > text.length) {
    return null;
  }
  for (final link in parseTextLinks(text)) {
    if (offset >= link.start && offset <= link.end) {
      return link;
    }
  }
  return null;
}

/// Replaces link markup with its visible label for previews/search snippets.
String stripLinkMarkup(String text) {
  return text.replaceAllMapped(_linkPattern, (match) {
    final links = parseTextLinks(match.group(0)!);
    return links.isEmpty ? match.group(0)! : links.first.displayText;
  });
}
