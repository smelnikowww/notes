import 'dart:io';

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:notes/app/app_controller.dart';
import 'package:notes/core/app/notes_service.dart';
import 'package:notes/core/archive/archive_service.dart';
import 'package:notes/core/archive/seven_zip.dart';
import 'package:notes/core/editor/draft_store.dart';
import 'package:notes/core/security/pin_service.dart';
import 'package:notes/ui/archive_tool_screen.dart';
import 'package:notes/ui/editor_screen.dart';
import 'package:notes/ui/file_actions.dart';
import 'package:notes/ui/notes_app.dart';
import 'package:notes/ui/settings_screen.dart';
import 'package:notes/ui/theme.dart';

import '../helpers/git_fixtures.dart';
import '../helpers/memory_vault.dart';

const _password = 'Ui-Test-Password-2026!';

class _FakeFileActions implements FileActions {
  @override
  Future<String?> pickFileToImport() async => null;

  @override
  Future<List<String>?> pickFiles() async => null;

  @override
  Future<String?> pickDirectory() async => null;

  @override
  Future<PickedDirectory?> pickDirectoryForExtraction() async => null;

  @override
  Future<String?> saveFile({
    required String suggestedName,
    required File source,
  }) async {
    return 'file:///tmp/$suggestedName';
  }
}

class _ArchiveFakeFileActions implements FileActions {
  String? fileToPick;
  List<String>? filesToPick;
  String? directoryToPick;
  String? saveTarget;
  String? saved;

  @override
  Future<String?> pickFileToImport() async => fileToPick;

  @override
  Future<List<String>?> pickFiles() async => filesToPick;

  @override
  Future<String?> pickDirectory() async => directoryToPick;

  @override
  Future<PickedDirectory?> pickDirectoryForExtraction() async {
    final path = directoryToPick;
    if (path == null) {
      return null;
    }
    return PickedDirectory(path: path, displayName: 'dest');
  }

  @override
  Future<String?> saveFile({
    required String suggestedName,
    required File source,
  }) async {
    final target = saveTarget;
    if (target == null) {
      return null;
    }
    await source.copy(target);
    saved = target;
    return target;
  }
}

void main() {
  late Directory tempDir;
  late Directory bareRepo;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('notes_ui_');
    bareRepo = Directory('${tempDir.path}/remote.git')..createSync();
    await createBareRepo(bareRepo);
  });

  tearDown(() async {
    await tempDir.delete(recursive: true);
  });

  void enlargeView(WidgetTester tester) {
    tester.view.physicalSize = const Size(1000, 2400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
  }

  Future<AppController> makeController(
    WidgetTester tester, {
    String device = 'a',
    bool initialize = true,
  }) async {
    late AppController controller;
    await tester.runAsync(() async {
      final service = await NotesService.open(
        appDataDir: Directory('${tempDir.path}/$device'),
        archiveService: ArchiveService(SevenZipService(executable: '7z')),
        vault: MemoryVault(),
      );
      controller = AppController(
        service: service,
        pinService: PinService(settingsStore: service.settingsStore),
        drafts: DraftStore(service.draftsDir),
      );
      await controller.bootstrap();
      if (initialize) {
        await controller.setup(
          repoUrl: bareRepo.path,
          branch: 'main',
          token: '',
          password: _password,
          pin: '1234',
        );
      }
    });
    return controller;
  }

  testWidgets('setup form validates empty fields', (tester) async {
    enlargeView(tester);
    final controller = await makeController(tester, initialize: false);
    await tester.pumpWidget(NotesApp(controller: controller));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Подключиться'));
    await tester.pump();

    expect(find.text('Укажите URL репозитория'), findsOneWidget);
    expect(find.text('Введите пароль архива'), findsOneWidget);
  });

  testWidgets(
    'home shows notes and editor supports undo/redo and manual save',
    (tester) async {
      enlargeView(tester);
      final controller = await makeController(tester);
      await tester.runAsync(
        () => controller.createNote('Заметка', content: 'hello world'),
      );

      await tester.pumpWidget(NotesApp(controller: controller));
      await tester.pumpAndSettle();

      expect(find.text('Заметка'), findsOneWidget);
      expect(find.textContaining('hello world'), findsOneWidget);

      // Push and pull buttons require explicit confirmation.
      await tester.tap(find.byTooltip('Зафиксировать состояние'));
      await tester.pumpAndSettle();
      expect(find.text('Зафиксировать состояние?'), findsOneWidget);
      await tester.tap(find.text('Отмена'));
      await tester.pumpAndSettle();

      await tester.tap(find.byTooltip('Стянуть состояние'));
      await tester.pumpAndSettle();
      expect(find.text('Стянуть состояние?'), findsOneWidget);
      await tester.tap(find.text('Отмена'));
      await tester.pumpAndSettle();

      await tester.tap(find.text('Заметка'));
      await tester.pumpAndSettle();

      final editorField = find.byWidgetPredicate(
        (widget) =>
            widget is TextField &&
            widget.decoration?.hintText == 'Текст заметки…',
      );
      expect(editorField, findsOneWidget);
      expect(
        tester.widget<TextField>(editorField).controller!.text,
        'hello world',
      );

      await tester.enterText(editorField, 'hello world!');
      await tester.pump();
      await tester.tap(find.byTooltip('Отменить'));
      await tester.pump();
      expect(
        tester.widget<TextField>(editorField).controller!.text,
        'hello world',
      );
      await tester.tap(find.byTooltip('Повторить'));
      await tester.pump();
      expect(
        tester.widget<TextField>(editorField).controller!.text,
        'hello world!',
      );

      await tester.runAsync(() async {
        await tester.tap(find.byTooltip('Сохранить'));
        await Future<void>.delayed(const Duration(milliseconds: 300));
      });
      await tester.pumpAndSettle();
      expect(controller.workspace.readNote('Заметка.txt'), 'hello world!');

      await tester.tap(find.byType(BackButton));
      await tester.pumpAndSettle();
      expect(find.textContaining('hello world!'), findsOneWidget);
    },
  );

  testWidgets('editor shows attachments sheet with existing attachment', (
    tester,
  ) async {
    enlargeView(tester);
    final controller = await makeController(tester);
    late String noteName;
    await tester.runAsync(() async {
      await controller.createNote('С файлом', content: 'text');
      noteName = controller.workspace.orderedNotes.first;
      final file = File('${tempDir.path}/doc.pdf')..writeAsBytesSync([1, 2, 3]);
      await controller.addAttachment(
        note: noteName,
        source: file,
        displayName: 'документ.pdf',
      );
    });

    await tester.pumpWidget(
      MaterialApp(
        theme: NotesTheme.light(),
        home: EditorScreen(
          controller: controller,
          fileActions: _FakeFileActions(),
          noteName: noteName,
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Вложения: 1'), findsOneWidget);
    await tester.tap(find.text('Управлять'));
    await tester.pumpAndSettle();
    expect(find.text('документ.pdf'), findsOneWidget);
    expect(find.textContaining('Вложения'), findsWidgets);
  });

  testWidgets('home preview shows plain text without markdown markers', (
    tester,
  ) async {
    enlargeView(tester);
    final controller = await makeController(tester);
    await tester.runAsync(
      () => controller.createNote(
        'Превью',
        content: '## Задачи\n**жирный** текст',
      ),
    );
    await tester.pumpWidget(NotesApp(controller: controller));
    await tester.pumpAndSettle();

    expect(find.textContaining('Задачи'), findsWidgets);
    expect(find.textContaining('## Задачи'), findsNothing);
  });

  testWidgets('line numbers toggle in settings controls editor gutter', (
    tester,
  ) async {
    enlargeView(tester);
    final controller = await makeController(tester);
    await tester.runAsync(
      () => controller.createNote('Строки', content: 'раз\nдва\nтри'),
    );

    await tester.pumpWidget(
      MaterialApp(
        theme: NotesTheme.light(),
        home: SettingsScreen(
          controller: controller,
          fileActions: _FakeFileActions(),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Показывать номера строк'), findsOneWidget);
    expect(controller.settings.showLineNumbers, isFalse);

    await tester.runAsync(() async {
      await tester.tap(find.text('Показывать номера строк'));
      await Future<void>.delayed(const Duration(milliseconds: 150));
    });
    await tester.pumpAndSettle();
    expect(controller.settings.showLineNumbers, isTrue);

    final noteName = controller.workspace.orderedNotes.first;
    await tester.pumpWidget(
      MaterialApp(
        theme: NotesTheme.light(),
        home: EditorScreen(
          controller: controller,
          fileActions: _FakeFileActions(),
          noteName: noteName,
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('1'), findsOneWidget);
    expect(find.text('2'), findsOneWidget);
    expect(find.text('3'), findsOneWidget);

    await tester.runAsync(() => controller.setAlternateLineBackgrounds(true));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('line-background-0')), findsOneWidget);
    expect(find.byKey(const ValueKey('line-background-1')), findsOneWidget);
    expect(find.byKey(const ValueKey('line-background-2')), findsOneWidget);
  });

  testWidgets(
    'formatting toolbar applies markup, toggles and integrates with undo',
    (tester) async {
      enlargeView(tester);
      final controller = await makeController(tester);
      await tester.runAsync(
        () => controller.createNote('Формат', content: 'hello world'),
      );

      await tester.pumpWidget(
        MaterialApp(
          theme: NotesTheme.light(),
          home: EditorScreen(
            controller: controller,
            fileActions: _FakeFileActions(),
            noteName: controller.workspace.orderedNotes.first,
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('format-h1')), findsOneWidget);
      expect(find.byKey(const ValueKey('format-h2')), findsOneWidget);
      expect(find.byKey(const ValueKey('format-bold')), findsOneWidget);
      expect(find.byKey(const ValueKey('format-italic')), findsOneWidget);
      expect(find.byKey(const ValueKey('format-underline')), findsOneWidget);
      expect(
        find.byKey(const ValueKey('format-strikethrough')),
        findsOneWidget,
      );
      expect(find.byKey(const ValueKey('format-list')), findsOneWidget);
      expect(find.text('Aa'), findsNothing);

      final editable = tester.widget<EditableText>(find.byType(EditableText));
      editable.controller.selection = const TextSelection(
        baseOffset: 0,
        extentOffset: 5,
      );
      await tester.pump();

      await tester.tap(find.byKey(const ValueKey('format-bold')));
      await tester.pumpAndSettle();
      expect(editable.controller.text, '**hello** world');

      await tester.tap(find.byKey(const ValueKey('format-bold')));
      await tester.pumpAndSettle();
      expect(editable.controller.text, 'hello world');

      editable.controller.selection = const TextSelection.collapsed(offset: 0);
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('format-h1')));
      await tester.pumpAndSettle();
      expect(editable.controller.text, '# hello world');

      await tester.tap(find.byKey(const ValueKey('format-h2')));
      await tester.pumpAndSettle();
      expect(editable.controller.text, '## hello world');

      await tester.tap(find.byKey(const ValueKey('format-list')));
      await tester.pumpAndSettle();
      expect(editable.controller.text, '- ## hello world');
      expect(find.byKey(const ValueKey('list-bullet-0')), findsOneWidget);
    },
  );

  testWidgets(
    'line stripes align with wrapped logical lines on narrow screen',
    (tester) async {
      tester.view.physicalSize = const Size(360, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final controller = await makeController(tester);
      final fontFile = File('/usr/share/fonts/truetype/dejavu/DejaVuSans.ttf');
      if (fontFile.existsSync()) {
        final bytes = fontFile.readAsBytesSync();
        final loader = FontLoader('NotesTestFont')
          ..addFont(Future.value(ByteData.sublistView(bytes)));
        await loader.load();
      }
      final lines = [
        'короткая строка',
        List.filled(20, 'слово').join(' '),
        'ещё одна обычная',
        List.filled(30, 'длинноеслово').join(' '),
        List.filled(17, 'словобуквы').join(' '),
        'x' * 140,
        'последняя',
      ];
      await tester.runAsync(() async {
        await controller.createNote('Узкий экран', content: lines.join('\n'));
        await controller.setShowLineNumbers(true);
        await controller.setAlternateLineBackgrounds(true);
      });

      await tester.pumpWidget(
        MaterialApp(
          theme: NotesTheme.light(),
          home: EditorScreen(
            controller: controller,
            fileActions: _FakeFileActions(),
            noteName: controller.workspace.orderedNotes.first,
          ),
        ),
      );
      await tester.pumpAndSettle();

      final renderEditable = tester.allRenderObjects
          .whereType<RenderEditable>()
          .first;
      final editorTop = tester.getRect(find.byType(EditableText)).top;
      var offset = 0;
      for (var i = 0; i < lines.length; i++) {
        final caret = renderEditable.getLocalRectForCaret(
          TextPosition(offset: offset),
        );
        final stripe = tester.getRect(
          find.byKey(ValueKey('line-background-$i')),
        );
        expect(stripe.top, closeTo(editorTop + caret.top, 0.5));
        offset += lines[i].length + 1;
      }
      final lastStripe = tester.getRect(
        find.byKey(ValueKey('line-background-${lines.length - 1}')),
      );
      expect(
        lastStripe.bottom,
        closeTo(tester.getRect(find.byType(EditableText)).bottom, 0.5),
      );
    },
  );

  testWidgets('editor renders markdown markup visually and horizontal rule', (
    tester,
  ) async {
    enlargeView(tester);
    final controller = await makeController(tester);
    const content = '**Задачи**\n---\n# Заголовок\n- пункт';
    await tester.runAsync(
      () => controller.createNote('Markdown', content: content),
    );

    await tester.pumpWidget(
      MaterialApp(
        theme: NotesTheme.light(),
        home: EditorScreen(
          controller: controller,
          fileActions: _FakeFileActions(),
          noteName: controller.workspace.orderedNotes.first,
        ),
      ),
    );
    await tester.pumpAndSettle();

    final editable = tester.widget<EditableText>(find.byType(EditableText));
    expect(editable.controller.text, content);
    expect(find.byKey(const ValueKey('horizontal-rule-1')), findsOneWidget);
    expect(find.byKey(const ValueKey('list-bullet-3')), findsOneWidget);
    final ruleDivider = tester.widget<Container>(
      find.descendant(
        of: find.byKey(const ValueKey('horizontal-rule-1')),
        matching: find.byType(Container),
      ),
    );
    expect(ruleDivider.color, const Color(0xFF444444));

    final ctx = tester.element(find.byType(EditorScreen));
    final span = editable.controller.buildTextSpan(
      context: ctx,
      style: editable.style,
      withComposing: false,
    );
    expect(span.toPlainText(), content);
  });

  testWidgets(
    'nested inline effects show all active and toggle independently',
    (tester) async {
      enlargeView(tester);
      final controller = await makeController(tester);
      const content = '***<u>~~Задачи~~</u>***';
      await tester.runAsync(
        () => controller.createNote('Вложенные', content: content),
      );

      await tester.pumpWidget(
        MaterialApp(
          theme: NotesTheme.light(),
          home: EditorScreen(
            controller: controller,
            fileActions: _FakeFileActions(),
            noteName: controller.workspace.orderedNotes.first,
          ),
        ),
      );
      await tester.pumpAndSettle();

      final editable = tester.widget<EditableText>(find.byType(EditableText));
      final start = content.indexOf('Задачи');
      editable.controller.selection = TextSelection(
        baseOffset: start,
        extentOffset: start + 'Задачи'.length,
      );
      await tester.pump();

      const activeColor = Color(0xFFD94F3D);
      Color? colorOf(String key) =>
          tester.widget<IconButton>(find.byKey(ValueKey(key))).color;

      expect(colorOf('format-bold'), activeColor);
      expect(colorOf('format-italic'), activeColor);
      expect(colorOf('format-underline'), activeColor);
      expect(colorOf('format-strikethrough'), activeColor);

      await tester.tap(find.byKey(const ValueKey('format-bold')));
      await tester.pumpAndSettle();
      expect(editable.controller.text, '*<u>~~Задачи~~</u>*');
      expect(colorOf('format-bold'), isNot(activeColor));
      expect(colorOf('format-italic'), activeColor);
      expect(colorOf('format-underline'), activeColor);
      expect(colorOf('format-strikethrough'), activeColor);

      await tester.tap(find.byKey(const ValueKey('format-underline')));
      await tester.pumpAndSettle();
      expect(editable.controller.text, '*~~Задачи~~*');
      expect(colorOf('format-underline'), isNot(activeColor));
      expect(colorOf('format-italic'), activeColor);
      expect(colorOf('format-strikethrough'), activeColor);
    },
  );

  testWidgets('list items render bullets and multiline bold stays active', (
    tester,
  ) async {
    enlargeView(tester);
    final controller = await makeController(tester);
    const content = '- один\n- два\n**жирный\nтекст**';
    await tester.runAsync(
      () => controller.createNote('Список', content: content),
    );

    await tester.pumpWidget(
      MaterialApp(
        theme: NotesTheme.light(),
        home: EditorScreen(
          controller: controller,
          fileActions: _FakeFileActions(),
          noteName: controller.workspace.orderedNotes.first,
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('list-bullet-0')), findsOneWidget);
    expect(find.byKey(const ValueKey('list-bullet-1')), findsOneWidget);
    expect(find.byKey(const ValueKey('list-bullet-2')), findsNothing);

    final editable = tester.widget<EditableText>(find.byType(EditableText));
    final start = content.indexOf('жирный');
    final end = content.indexOf('текст') + 'текст'.length;
    editable.controller.selection = TextSelection(
      baseOffset: start,
      extentOffset: end,
    );
    await tester.pump();
    expect(
      tester
          .widget<IconButton>(find.byKey(const ValueKey('format-bold')))
          .color,
      const Color(0xFFD94F3D),
    );
    expect(
      tester
          .widget<IconButton>(find.byKey(const ValueKey('format-italic')))
          .color,
      isNot(const Color(0xFFD94F3D)),
    );
  });

  testWidgets('archive tool screen renders create and extract controls', (
    tester,
  ) async {
    enlargeView(tester);
    final controller = await makeController(tester);
    final tempDir = Directory.systemTemp.createTempSync('notes_ui_arch_');
    addTearDown(() => tempDir.deleteSync(recursive: true));
    final source = File('${tempDir.path}/note.txt')
      ..writeAsStringSync('content');
    final actions = _ArchiveFakeFileActions()..filesToPick = [source.path];

    await tester.pumpWidget(
      MaterialApp(
        theme: NotesTheme.light(),
        home: ArchiveToolScreen(controller: controller, fileActions: actions),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Создать архив'), findsWidgets);
    expect(find.text('Распаковать архив'), findsWidgets);

    await tester.tap(find.text('Добавить файлы'));
    await tester.pumpAndSettle();
    expect(find.text('note.txt'), findsOneWidget);

    await tester.tap(find.text('Защитить паролем'));
    await tester.pumpAndSettle();
    expect(find.text('Пароль архива'), findsOneWidget);
    expect(find.text('Повторите пароль'), findsOneWidget);
    await tester.enterText(
      find.widgetWithText(TextField, 'Пароль архива'),
      'short',
    );
    await tester.pump();
    expect(find.textContaining('Пароль короче 12 символов'), findsOneWidget);
  });

  testWidgets('archive tool is available from home menu and settings', (
    tester,
  ) async {
    enlargeView(tester);
    final controller = await makeController(tester);
    await tester.pumpWidget(
      MaterialApp(
        theme: NotesTheme.light(),
        home: SettingsScreen(
          controller: controller,
          fileActions: _FakeFileActions(),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('7z-архивы'), findsWidgets);

    await tester.pumpWidget(NotesApp(controller: controller));
    await tester.pumpAndSettle();
    await tester.tap(find.byType(PopupMenuButton<String>).first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('7z-архивы'));
    await tester.pumpAndSettle();
    expect(find.byType(ArchiveToolScreen), findsOneWidget);
  });

  testWidgets('settings wipe button erases local data and returns to setup', (
    tester,
  ) async {
    enlargeView(tester);
    final controller = await makeController(tester);
    await tester.runAsync(
      () => controller.createNote('Удалить', content: 'data'),
    );

    await tester.pumpWidget(
      MaterialApp(
        theme: NotesTheme.light(),
        home: SettingsScreen(
          controller: controller,
          fileActions: _FakeFileActions(),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.scrollUntilVisible(
      find.text('Стереть все данные с устройства'),
      300,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(find.text('Стереть все данные с устройства'));
    await tester.pumpAndSettle();
    expect(find.text('Стереть все данные?'), findsOneWidget);

    await tester.tap(find.text('Стереть всё'));
    for (var i = 0; i < 60 && controller.phase != AppPhase.setup; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );
      await tester.pump();
    }
    await tester.pumpAndSettle();
    expect(controller.phase, AppPhase.setup);
    expect(controller.settings.initialized, isFalse);
  });

  test('saved file locations decode Cyrillic URI names for snackbars', () {
    final uri = Uri.parse(
      'file:///home/user/%D0%97%D0%B0%D0%B3%D1%80%D1%83%D0%B7%D0%BA%D0%B8/%D0%97%D0%B0%D0%BC%D0%B5%D1%82%D0%BA%D0%B8.apk',
    );
    expect(displaySavedLocation(uri), '/home/user/Загрузки/Заметки.apk');
  });
}
