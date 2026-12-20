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
import 'package:notes/core/sync/git_client.dart';
import 'package:notes/core/sync/git_models.dart';
import 'package:notes/ui/archive_tool_screen.dart';
import 'package:notes/ui/editor_screen.dart';
import 'package:notes/ui/file_actions.dart';
import 'package:notes/ui/notes_app.dart';
import 'package:notes/ui/remote_commits_dialog.dart';
import 'package:notes/ui/settings_screen.dart';
import 'package:notes/ui/theme.dart';

import '../helpers/git_fixtures.dart';
import '../helpers/memory_vault.dart';

const _password = 'Ui-Test-Password-2026!';

class _FakeFileActions implements FileActions {
  final List<(String, String)> openedFiles = [];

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

  @override
  Future<void> openLocalFile({
    required File file,
    required String mimeType,
  }) async {
    openedFiles.add((file.path, mimeType));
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

  @override
  Future<void> openLocalFile({
    required File file,
    required String mimeType,
  }) async {}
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

  testWidgets('7z archive tool opens before Git setup and on lock screen', (
    tester,
  ) async {
    enlargeView(tester);
    final fresh = await makeController(tester, initialize: false);
    await tester.pumpWidget(NotesApp(controller: fresh));
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('7z-архивы'));
    await tester.pumpAndSettle();
    expect(find.byType(ArchiveToolScreen), findsOneWidget);
    await tester.tap(find.byType(BackButton));
    await tester.pumpAndSettle();

    final initialized = await makeController(tester, device: 'locked');
    initialized.lock();
    await tester.pumpWidget(NotesApp(controller: initialized));
    await tester.pumpAndSettle();
    expect(find.text('Введите PIN, чтобы открыть заметки'), findsOneWidget);
    await tester.tap(find.byTooltip('7z-архивы'));
    await tester.pumpAndSettle();
    expect(find.byType(ArchiveToolScreen), findsOneWidget);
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

  testWidgets('image attachment opens in system viewer without export', (
    tester,
  ) async {
    enlargeView(tester);
    final controller = await makeController(tester);
    late String noteName;
    await tester.runAsync(() async {
      await controller.createNote('С фото', content: 'text');
      noteName = controller.workspace.orderedNotes.first;
      final file = File('${tempDir.path}/pic.PNG')
        ..writeAsBytesSync([137, 80, 78, 71]);
      await controller.addAttachment(
        note: noteName,
        source: file,
        displayName: 'фото.PNG',
      );
    });
    final actions = _FakeFileActions();

    await tester.pumpWidget(
      MaterialApp(
        theme: NotesTheme.light(),
        home: EditorScreen(
          controller: controller,
          fileActions: actions,
          noteName: noteName,
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('Управлять'));
    await tester.pumpAndSettle();
    expect(find.byTooltip('Предпросмотр'), findsOneWidget);
    final dirtyBefore = controller.settings.localDirty;
    await tester.tap(find.byTooltip('Предпросмотр'));
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 100)),
    );
    await tester.pump();
    expect(actions.openedFiles, hasLength(1));
    expect(actions.openedFiles.single.$1, contains('/Вложения/'));
    expect(actions.openedFiles.single.$1, endsWith('.png'));
    expect(actions.openedFiles.single.$2, 'image/png');
    expect(controller.settings.localDirty, dirtyBefore);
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

  Future<void> tapEditorLink(
    WidgetTester tester,
    String visibleText, {
    int occurrence = 0,
  }) async {
    final editable = tester.widget<EditableText>(
      find.byType(EditableText).last,
    );
    final text = editable.controller.text;
    var offset = -1;
    var from = 0;
    for (var i = 0; i <= occurrence; i++) {
      offset = text.indexOf(visibleText, from);
      if (offset == -1) {
        break;
      }
      from = offset + 1;
    }
    expect(offset, isNonNegative, reason: 'link text not found in editor');
    final renderEditable = tester.allRenderObjects
        .whereType<RenderEditable>()
        .last;
    final caret = renderEditable.getLocalRectForCaret(
      TextPosition(offset: offset),
    );
    final origin = tester.getTopLeft(find.byType(EditableText).last);
    await tester.tapAt(origin + caret.center);
    await tester.pump();
    for (var i = 0; i < 10; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );
      await tester.pump();
    }
    await tester.pumpAndSettle();
  }

  testWidgets(
    'note link navigation keeps draft and shows draft dialog on return',
    (tester) async {
      enlargeView(tester);
      final controller = await makeController(tester);
      await tester.runAsync(() async {
        await controller.createNote('Цель', content: 'B content');
        await controller.createNote('Исходная', content: 'Ссылка на [[Цель]]');
      });

      await tester.pumpWidget(NotesApp(controller: controller));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Исходная'));
      await tester.pumpAndSettle();

      final editorField = find.byWidgetPredicate(
        (widget) =>
            widget is TextField &&
            widget.decoration?.hintText == 'Текст заметки…',
      );
      await tester.enterText(editorField, 'Ссылка на [[Цель]]\nчерновик');
      await tester.pump();

      await tapEditorLink(tester, 'Цель');
      expect(find.text('Цель'), findsWidgets);
      expect(find.text('B content'), findsWidgets);

      await tester.tap(find.byType(BackButton));
      await tester.pumpAndSettle();
      expect(find.text('Исходная'), findsOneWidget);

      await tester.tap(find.text('Исходная'));
      await tester.pumpAndSettle();
      for (var i = 0; i < 10; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 50)),
        );
        await tester.pump();
      }
      await tester.pumpAndSettle();
      expect(find.text('Найден несохранённый черновик'), findsOneWidget);
      await tester.tap(find.text('Восстановить'));
      await tester.pumpAndSettle();
      final editable = tester.widget<EditableText>(
        find.byType(EditableText).last,
      );
      expect(editable.controller.text, contains('черновик'));
      expect(editable.controller.text, contains('[[Цель]]'));
    },
  );

  testWidgets('saved note link navigation does not show draft dialog', (
    tester,
  ) async {
    enlargeView(tester);
    final controller = await makeController(tester);
    await tester.runAsync(() async {
      await controller.createNote('Цель', content: 'target');
      await controller.createNote('Ссылка', content: '[[Цель]]');
    });
    await tester.pumpWidget(NotesApp(controller: controller));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Ссылка'));
    await tester.pumpAndSettle();
    await tapEditorLink(tester, 'Цель');
    await tester.tap(find.byType(BackButton));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Ссылка'));
    await tester.pumpAndSettle();
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 200)),
    );
    await tester.pumpAndSettle();
    expect(find.text('Найден несохранённый черновик'), findsNothing);
    expect(find.text('[[Цель]]'), findsWidgets);
  });

  testWidgets('attachment link opens preview and missing link reports error', (
    tester,
  ) async {
    enlargeView(tester);
    final controller = await makeController(tester);
    final actions = _FakeFileActions();
    late String noteName;
    await tester.runAsync(() async {
      await controller.createNote(
        'Со ссылками',
        content: '[[pic.png]] и [[Нет такой]]',
      );
      noteName = controller.workspace.orderedNotes.first;
      final file = File('${tempDir.path}/pic.png')
        ..writeAsBytesSync([137, 80, 78, 71]);
      await controller.addAttachment(
        note: noteName,
        source: file,
        displayName: 'pic.png',
      );
    });

    await tester.pumpWidget(
      MaterialApp(
        theme: NotesTheme.light(),
        home: EditorScreen(
          controller: controller,
          fileActions: actions,
          noteName: noteName,
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tapEditorLink(tester, 'pic.png');
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 100)),
    );
    await tester.pump();
    expect(actions.openedFiles, hasLength(1));
    expect(actions.openedFiles.single.$2, 'image/png');

    await tapEditorLink(tester, 'Нет такой');
    await tester.pump();
    expect(find.textContaining('Ссылка не найдена'), findsOneWidget);
  });

  testWidgets('insert link action inserts note markup at cursor', (
    tester,
  ) async {
    enlargeView(tester);
    final controller = await makeController(tester);
    await tester.runAsync(() async {
      await controller.createNote('Цель');
      await controller.createNote('Откуда', content: '');
    });
    await tester.pumpWidget(
      MaterialApp(
        theme: NotesTheme.light(),
        home: EditorScreen(
          controller: controller,
          fileActions: _FakeFileActions(),
          noteName: 'Откуда.txt',
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Вставить ссылку'));
    await tester.pumpAndSettle();
    expect(find.text('Вставить ссылку'), findsOneWidget);
    await tester.tap(find.text('Цель'));
    await tester.pumpAndSettle();
    final editable = tester.widget<EditableText>(find.byType(EditableText));
    expect(editable.controller.text, '[[Цель]]');
  });

  testWidgets('folders tree creates subfolders and opens nested notes', (
    tester,
  ) async {
    enlargeView(tester);
    final controller = await makeController(tester);
    await tester.runAsync(() async {
      await controller.createFolder('Работа');
      await controller.createFolder('Работа/Проекты');
      await controller.createNote(
        'План',
        content: 'nested content',
        folder: 'Работа/Проекты',
      );
      await controller.createNote('Корень', content: 'root content');
    });
    await tester.pumpWidget(NotesApp(controller: controller));
    await tester.pumpAndSettle();

    expect(find.text('Работа'), findsOneWidget);
    expect(find.text('Проекты'), findsNothing);
    expect(find.text('План'), findsNothing);
    expect(find.text('Корень'), findsOneWidget);

    await tester.tap(find.text('Работа'));
    await tester.pumpAndSettle();
    expect(find.text('Проекты'), findsOneWidget);
    await tester.tap(find.text('Проекты'));
    await tester.pumpAndSettle();
    expect(find.text('План'), findsOneWidget);
    await tester.tap(find.text('План'));
    await tester.pumpAndSettle();
    expect(find.text('nested content'), findsWidgets);

    // Forbidden top-level attachments folder is rejected.
    Object? error;
    await tester.runAsync(() async {
      try {
        await controller.createFolder('Вложения');
      } catch (e) {
        error = e;
      }
    });
    expect(error, isNotNull);
  });

  testWidgets('remote commits dialog renders newest first with dates', (
    tester,
  ) async {
    enlargeView(tester);
    final controller = await makeController(tester);
    final commits = [
      GitCommit(
        sha: 'b' * 40,
        shortSha: 'bbbbbbb',
        author: 'Alice',
        date: DateTime.utc(2026, 12, 20, 12, 30, 45),
        subject: 'Newest commit',
      ),
      GitCommit(
        sha: 'a' * 40,
        shortSha: 'aaaaaaa',
        author: 'Bob',
        date: DateTime.utc(2026, 12, 19, 8, 5, 4),
        subject: 'Older commit',
      ),
    ];
    await tester.pumpWidget(
      MaterialApp(
        theme: NotesTheme.light(),
        home: RemoteCommitsDialog(
          controller: controller,
          loader: () async => commits,
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byType(RemoteCommitsDialog), findsOneWidget);
    expect(find.text('Newest commit'), findsOneWidget);
    expect(find.text('Older commit'), findsOneWidget);
    expect(find.text('bbbbbbb'), findsOneWidget);
    expect(find.text('aaaaaaa'), findsOneWidget);
    final newestY = tester.getTopLeft(find.text('Newest commit')).dy;
    final olderY = tester.getTopLeft(find.text('Older commit')).dy;
    expect(newestY, lessThan(olderY));
    expect(find.textContaining('· Alice'), findsOneWidget);
    expect(find.textContaining(':45'), findsOneWidget);
  });

  testWidgets('remote commits dialog shows error and retry', (tester) async {
    enlargeView(tester);
    final controller = await makeController(tester);
    var fail = true;
    await tester.pumpWidget(
      MaterialApp(
        theme: NotesTheme.light(),
        home: RemoteCommitsDialog(
          controller: controller,
          loader: () async {
            if (fail) {
              throw const GitException(GitErrorCode.network, 'network');
            }
            return const [];
          },
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Нет связи с Git-репозиторием.'), findsOneWidget);
    fail = false;
    await tester.tap(find.text('Обновить'));
    await tester.pumpAndSettle();
    expect(find.text('В ветке пока нет коммитов'), findsOneWidget);
  });

  testWidgets('settings has button that opens remote commits dialog', (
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
          remoteCommitsLoader: () async => const [],
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.text('Последние коммиты в облаке'),
      150,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(find.text('Последние коммиты в облаке'));
    await tester.pumpAndSettle();
    expect(find.byType(RemoteCommitsDialog), findsOneWidget);
    expect(find.textContaining('Последние коммиты в облаке ('), findsOneWidget);
    expect(find.text('В ветке пока нет коммитов'), findsOneWidget);
    await tester.tap(find.text('Закрыть'));
    await tester.pumpAndSettle();
  });

  testWidgets('folders can be reordered by dragging handles', (tester) async {
    enlargeView(tester);
    final controller = await makeController(tester);
    await tester.runAsync(() async {
      await controller.createFolder('Первая');
      await controller.createFolder('Вторая');
    });
    await tester.pumpWidget(NotesApp(controller: controller));
    await tester.pumpAndSettle();
    expect(controller.workspace.orderedFolders, ['Первая', 'Вторая']);
    final handles = find.byIcon(Icons.drag_indicator);
    expect(handles, findsNWidgets(2));
    final firstRect = tester.getRect(handles.first);
    final secondRect = tester.getRect(handles.last);
    await tester.timedDrag(
      handles.first,
      Offset(0, secondRect.center.dy - firstRect.center.dy),
      const Duration(milliseconds: 400),
    );
    await tester.pumpAndSettle();
    expect(controller.workspace.orderedFolders, ['Вторая', 'Первая']);
  });

  testWidgets('folders and notes interleave in unified drag order', (
    tester,
  ) async {
    enlargeView(tester);
    final controller = await makeController(tester);
    await tester.runAsync(() async {
      await controller.createFolder('Папка A');
      await controller.createNote('Заметка', content: 'text');
      await controller.createFolder('Папка B');
    });
    await tester.pumpWidget(NotesApp(controller: controller));
    await tester.pumpAndSettle();
    expect(controller.workspace.orderedItems, [
      'Папка A',
      'Заметка.txt',
      'Папка B',
    ]);
    final folderA = tester.getTopLeft(find.text('Папка A')).dy;
    final note = tester.getTopLeft(find.text('Заметка')).dy;
    final folderB = tester.getTopLeft(find.text('Папка B')).dy;
    expect(folderA, lessThan(note));
    expect(note, lessThan(folderB));

    final handles = find.byIcon(Icons.drag_indicator);
    expect(handles, findsNWidgets(3));
    final noteHandle = handles.at(1);
    final handleRect = tester.getRect(noteHandle);
    await tester.timedDrag(
      noteHandle,
      Offset(0, -(handleRect.height + 20)),
      const Duration(milliseconds: 500),
    );
    await tester.pump();
    for (var i = 0; i < 40; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );
      await tester.pump();
    }
    await tester.pumpAndSettle();
    expect(controller.workspace.orderedItems.first, 'Заметка.txt');
    await tester.runAsync(
      () => controller.reorderItems(controller.workspace.orderedItems),
    );
    await tester.pumpAndSettle();
    final newNoteY = tester.getTopLeft(find.text('Заметка')).dy;
    final newFolderAY = tester.getTopLeft(find.text('Папка A')).dy;
    expect(newNoteY, lessThan(newFolderAY));
  });
}
