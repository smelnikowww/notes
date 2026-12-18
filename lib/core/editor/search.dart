class SearchMatch {
  const SearchMatch({required this.start, required this.end});
  final int start;
  final int end;
}

class NoteSearchResult {
  const NoteSearchResult({
    required this.noteName,
    required this.matchCount,
    required this.snippet,
  });

  final String noteName;
  final int matchCount;
  final String snippet;
}

List<SearchMatch> findMatches(String text, String query) {
  if (query.isEmpty) {
    return const [];
  }
  final haystack = text.toLowerCase();
  final needle = query.toLowerCase();
  final result = <SearchMatch>[];
  var from = 0;
  while (from <= haystack.length - needle.length) {
    final index = haystack.indexOf(needle, from);
    if (index < 0) {
      break;
    }
    result.add(SearchMatch(start: index, end: index + needle.length));
    from = index + needle.length;
  }
  return result;
}

List<NoteSearchResult> searchNotes(
  Map<String, String> notes,
  String query, {
  List<String>? order,
}) {
  final trimmed = query.trim();
  if (trimmed.isEmpty) {
    return const [];
  }
  final names = order == null
      ? notes.keys.toList()
      : [
          ...order.where(notes.containsKey),
          ...notes.keys.where((name) => !order.contains(name)),
        ];
  final results = <NoteSearchResult>[];
  for (final name in names) {
    final content = notes[name] ?? '';
    final matches = findMatches(content, trimmed);
    if (matches.isEmpty) {
      continue;
    }
    final first = matches.first;
    final snippetStart = (first.start - 30).clamp(0, content.length);
    final snippetEnd = (first.end + 30).clamp(0, content.length);
    var snippet = content
        .substring(snippetStart, snippetEnd)
        .replaceAll(RegExp(r'\s+'), ' ');
    if (snippetStart > 0) {
      snippet = '…$snippet';
    }
    if (snippetEnd < content.length) {
      snippet = '$snippet…';
    }
    results.add(
      NoteSearchResult(
        noteName: name,
        matchCount: matches.length,
        snippet: snippet,
      ),
    );
  }
  return results;
}
