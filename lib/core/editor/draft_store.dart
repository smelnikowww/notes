import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';

import '../state/atomic_file.dart';

class Draft {
  const Draft({
    required this.noteName,
    required this.content,
    required this.baseContentHash,
    required this.updatedAt,
  });

  final String noteName;
  final String content;
  final String baseContentHash;
  final DateTime updatedAt;

  Map<String, dynamic> toJson() => {
    'noteName': noteName,
    'content': content,
    'baseContentHash': baseContentHash,
    'updatedAt': updatedAt.toUtc().toIso8601String(),
  };

  static Draft? fromJson(Object? raw) {
    if (raw is! Map) {
      return null;
    }
    final map = Map<String, dynamic>.from(raw);
    final noteName = map['noteName'];
    final content = map['content'];
    final baseHash = map['baseContentHash'];
    final updated = map['updatedAt'];
    if (noteName is! String ||
        content is! String ||
        baseHash is! String ||
        updated is! String) {
      return null;
    }
    final parsed = DateTime.tryParse(updated);
    if (parsed == null) {
      return null;
    }
    return Draft(
      noteName: noteName,
      content: content,
      baseContentHash: baseHash,
      updatedAt: parsed.toUtc(),
    );
  }
}

/// Persists unsaved editor buffers so a crash does not lose work.
class DraftStore {
  DraftStore(this.directory);

  final Directory directory;

  static String contentHash(String content) =>
      sha256.convert(utf8.encode(content)).toString();

  File _fileFor(String noteName) {
    final encoded = base64Url.encode(utf8.encode(noteName));
    return File('${directory.path}/draft-$encoded.json');
  }

  Future<void> saveDraft({
    required String noteName,
    required String content,
    required String savedContent,
  }) async {
    await directory.create(recursive: true);
    final draft = Draft(
      noteName: noteName,
      content: content,
      baseContentHash: contentHash(savedContent),
      updatedAt: DateTime.now().toUtc(),
    );
    await AtomicFile.writeString(
      _fileFor(noteName),
      jsonEncode(draft.toJson()),
    );
  }

  Future<Draft?> loadDraft(String noteName) async {
    final file = _fileFor(noteName);
    if (!await file.exists()) {
      return null;
    }
    try {
      return Draft.fromJson(jsonDecode(await file.readAsString()));
    } on FormatException {
      return null;
    }
  }

  /// Returns a draft only when it differs from the currently saved note.
  Future<Draft?> loadPendingDraft({
    required String noteName,
    required String savedContent,
  }) async {
    final draft = await loadDraft(noteName);
    if (draft == null) {
      return null;
    }
    if (draft.content == savedContent ||
        draft.baseContentHash != contentHash(savedContent)) {
      // Draft is either identical to saved content or was based on another
      // revision; do not silently apply a stale draft.
      if (draft.content == savedContent) {
        await deleteDraft(noteName);
      }
      return null;
    }
    return draft;
  }

  Future<void> deleteDraft(String noteName) async {
    final file = _fileFor(noteName);
    if (await file.exists()) {
      await file.delete();
    }
  }

  Future<List<Draft>> listDrafts() async {
    if (!await directory.exists()) {
      return const [];
    }
    final drafts = <Draft>[];
    await for (final entity in directory.list()) {
      if (entity is! File ||
          !entity.path
              .split(Platform.pathSeparator)
              .last
              .startsWith('draft-')) {
        continue;
      }
      try {
        final draft = Draft.fromJson(jsonDecode(await entity.readAsString()));
        if (draft != null) {
          drafts.add(draft);
        }
      } on FormatException {
        // Ignore corrupted drafts; they must not block opening notes.
      }
    }
    return drafts;
  }

  Future<void> clearAll() async {
    if (await directory.exists()) {
      await directory.delete(recursive: true);
    }
  }
}
