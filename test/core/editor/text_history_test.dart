import 'package:flutter_test/flutter_test.dart';
import 'package:notes/core/editor/text_history.dart';

void main() {
  test('records changes and supports undo/redo', () {
    final history = TextHistory(initialText: 'hello');
    expect(history.canUndo, isFalse);

    history.recordChange('hello world');
    history.recordChange('hello brave world');
    expect(history.text, 'hello brave world');
    expect(history.canUndo, isTrue);

    expect(history.undo(), 'hello world');
    expect(history.undo(), 'hello');
    expect(history.canUndo, isFalse);
    expect(history.canRedo, isTrue);

    expect(history.redo(), 'hello world');
    expect(history.redo(), 'hello brave world');
    expect(history.canRedo, isFalse);
  });

  test('new edit clears redo stack', () {
    final history = TextHistory(initialText: 'a');
    history.recordChange('ab');
    history.undo();
    expect(history.canRedo, isTrue);
    history.recordChange('ac');
    expect(history.canRedo, isFalse);
    expect(history.undo(), 'a');
    expect(history.undo(), 'a');
  });

  test('handles replacement, deletion and unicode', () {
    final history = TextHistory(initialText: 'Привет мир');
    history.recordChange('Пока мир');
    expect(history.undo(), 'Привет мир');
    expect(history.redo(), 'Пока мир');

    history.recordChange('Пока');
    expect(history.undo(), 'Пока мир');
  });

  test('ignores identical text and resets history', () {
    final history = TextHistory(initialText: 'x');
    history.recordChange('x');
    expect(history.canUndo, isFalse);
    history.recordChange('xy');
    history.reset('z');
    expect(history.text, 'z');
    expect(history.canUndo, isFalse);
    expect(history.canRedo, isFalse);
  });

  test('limits history size', () {
    final history = TextHistory(initialText: '', maxHistory: 3);
    for (var i = 1; i <= 5; i++) {
      history.recordChange('a' * i);
    }
    expect(history.undoDepth, 3);
    expect(history.undo(), 'aaaa');
    expect(history.undo(), 'aaa');
    expect(history.undo(), 'aa');
    expect(history.canUndo, isFalse);
  });

  test('handles large text edit and undo', () {
    final large = 'абвгд\n' * 200000; // ~1.8 MB
    final history = TextHistory(initialText: large);
    final edited = 'X$large';
    history.recordChange(edited);
    expect(history.text.length, edited.length);
    expect(history.undo(), large);
    expect(history.redo(), edited);
  });
}
