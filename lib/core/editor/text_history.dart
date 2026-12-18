class TextHistory {
  TextHistory({String initialText = '', this.maxHistory = 500})
    : _text = initialText;

  String _text;
  final int maxHistory;
  final List<_TextEdit> _undo = [];
  final List<_TextEdit> _redo = [];

  String get text => _text;
  bool get canUndo => _undo.isNotEmpty;
  bool get canRedo => _redo.isNotEmpty;
  int get undoDepth => _undo.length;
  int get redoDepth => _redo.length;

  void reset(String text) {
    _text = text;
    _undo.clear();
    _redo.clear();
  }

  /// Records a full-text change coming from the editor and derives a minimal
  /// single replacement operation.
  void recordChange(String newText) {
    if (newText == _text) {
      return;
    }
    final oldText = _text;
    var prefix = 0;
    final maxPrefix = oldText.length < newText.length
        ? oldText.length
        : newText.length;
    while (prefix < maxPrefix &&
        oldText.codeUnitAt(prefix) == newText.codeUnitAt(prefix)) {
      prefix++;
    }
    var suffix = 0;
    final maxSuffix = maxPrefix - prefix;
    while (suffix < maxSuffix &&
        oldText.codeUnitAt(oldText.length - 1 - suffix) ==
            newText.codeUnitAt(newText.length - 1 - suffix)) {
      suffix++;
    }
    final removed = oldText.substring(prefix, oldText.length - suffix);
    final inserted = newText.substring(prefix, newText.length - suffix);
    _undo.add(_TextEdit(start: prefix, removed: removed, inserted: inserted));
    if (_undo.length > maxHistory) {
      _undo.removeAt(0);
    }
    _redo.clear();
    _text = newText;
  }

  String undo() {
    if (_undo.isEmpty) {
      return _text;
    }
    final edit = _undo.removeLast();
    _text = _text.replaceRange(
      edit.start,
      edit.start + edit.inserted.length,
      edit.removed,
    );
    _redo.add(edit);
    return _text;
  }

  String redo() {
    if (_redo.isEmpty) {
      return _text;
    }
    final edit = _redo.removeLast();
    _text = _text.replaceRange(
      edit.start,
      edit.start + edit.removed.length,
      edit.inserted,
    );
    _undo.add(edit);
    return _text;
  }
}

class _TextEdit {
  const _TextEdit({
    required this.start,
    required this.removed,
    required this.inserted,
  });

  final int start;
  final String removed;
  final String inserted;
}
