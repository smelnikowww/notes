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
import 'package:notes/core/state/book_meta.dart';
import 'package:notes/ui/books_screen.dart';
import 'package:notes/ui/file_actions.dart';
import 'package:notes/ui/notes_app.dart';
import 'package:notes/ui/reader_screen.dart';
import 'package:notes/ui/theme.dart';

import '../helpers/git_fixtures.dart';
import '../helpers/memory_vault.dart';

const _password = 'Books-Ui-Password-2026!';

class _BooksFileActions implements FileActions {
  String? fileToPick;

  @override
  Future<String?> pickFileToImport() async => fileToPick;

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
  }) async => null;

  @override
  Future<void> openLocalFile({
    required File file,
    required String mimeType,
  }) async {}
}

String _bookFb2() {
  final paragraph = List.generate(24, (i) => 'слово$i').join(' ');
  final body = StringBuffer();
  body.writeln('<section><title><p>Первая глава</p></title>');
  for (var i = 0; i < 36; i++) {
    body.writeln('<p>$paragraph</p>');
  }
  body.writeln('</section>');
  body.writeln('<section><title><p>Вторая глава</p></title>');
  for (var i = 0; i < 18; i++) {
    body.writeln('<p>$paragraph</p>');
  }
  body.writeln('</section>');
  return '''<?xml version="1.0" encoding="utf-8"?>
<FictionBook xmlns="http://www.gribuser.ru/xml/fictionbook/2.0">
<description><title-info>
<author><first-name>Тестовый</first-name><last-name>Автор</last-name></author>
<book-title>Тестовая книга для чтения</book-title><lang>ru</lang>
</title-info></description>
<body>$body</body>
</FictionBook>''';
}

void main() {
  late Directory tempDir;
  late Directory bareRepo;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('notes_books_ui_');
    bareRepo = Directory('${tempDir.path}/remote.git')..createSync();
    await createBareRepo(bareRepo);
  });

  tearDown(() async {
    await tempDir.delete(recursive: true);
  });

  void enlargeView(WidgetTester tester, {Size size = const Size(800, 1200)}) {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
  }

  Future<AppController> makeController(WidgetTester tester) async {
    late AppController controller;
    await tester.runAsync(() async {
      final service = await NotesService.open(
        appDataDir: Directory('${tempDir.path}/device'),
        archiveService: ArchiveService(SevenZipService(executable: '7z')),
        vault: MemoryVault(),
      );
      controller = AppController(
        service: service,
        pinService: PinService(settingsStore: service.settingsStore),
        drafts: DraftStore(service.draftsDir),
      );
      await controller.bootstrap();
      await controller.setup(
        repoUrl: bareRepo.path,
        branch: 'main',
        token: '',
        password: _password,
        pin: '1234',
      );
    });
    return controller;
  }

  Future<void> waitFor(
    WidgetTester tester,
    bool Function() condition, {
    int tries = 80,
  }) async {
    for (var i = 0; i < tries && !condition(); i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );
      await tester.pump(const Duration(milliseconds: 20));
    }
    await tester.pump();
  }

  testWidgets('books menu, empty state, import, list and delete/reset', (
    tester,
  ) async {
    enlargeView(tester);
    final controller = await makeController(tester);
    final actions = _BooksFileActions();
    await tester.pumpWidget(
      NotesApp(controller: controller, fileActions: actions),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byType(PopupMenuButton<String>).first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Книги'));
    await tester.pumpAndSettle();
    expect(find.byType(BooksScreen), findsOneWidget);
    expect(find.text('Книг пока нет'), findsOneWidget);

    final bookFile = File('${tempDir.path}/test.fb2')
      ..writeAsStringSync(_bookFb2());
    actions.fileToPick = bookFile.path;
    await tester.tap(find.byTooltip('Добавить книгу'));
    await waitFor(
      tester,
      () => find.text('Тестовая книга для чтения').evaluate().isNotEmpty,
    );
    await tester.pumpAndSettle();
    expect(find.text('Тестовая книга для чтения'), findsOneWidget);
    expect(find.text('Тестовый Автор'), findsOneWidget);
    expect(find.text('0%'), findsOneWidget);

    final book = controller.books.single;
    await tester.runAsync(
      () => controller.saveBookProgress(
        book.id,
        const BookProgress(chapter: 1, block: 2, offset: 3, percent: 0.42),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('42%'), findsOneWidget);

    // Reset progress from the tile menu.
    await tester.tap(find.byTooltip('Действия с книгой'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Начать заново'));
    await waitFor(tester, () => find.text('0%').evaluate().isNotEmpty);
    await tester.pump();
    expect(find.text('0%'), findsOneWidget);

    // Delete the book.
    await tester.tap(find.byTooltip('Действия с книгой'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Удалить'));
    await tester.pumpAndSettle();
    expect(find.text('Удалить книгу?'), findsOneWidget);
    await tester.tap(find.widgetWithText(FilledButton, 'Удалить'));
    await waitFor(
      tester,
      () => find.text('Книг пока нет').evaluate().isNotEmpty,
    );
    await tester.pumpAndSettle();
    expect(find.text('Книг пока нет'), findsOneWidget);
  });

  testWidgets('invalid book import shows a clear error', (tester) async {
    enlargeView(tester);
    final controller = await makeController(tester);
    final actions = _BooksFileActions();
    final bad = File('${tempDir.path}/bad.txt')..writeAsStringSync('bad');
    actions.fileToPick = bad.path;
    await tester.pumpWidget(
      MaterialApp(
        theme: NotesTheme.light(),
        home: BooksScreen(controller: controller, fileActions: actions),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Добавить книгу'));
    await waitFor(
      tester,
      () => find.textContaining('Поддерживаются').evaluate().isNotEmpty,
    );
    await tester.pumpAndSettle();
    expect(find.textContaining('Поддерживаются книги'), findsOneWidget);
    expect(controller.books, isEmpty);
  });

  testWidgets('reader shows loading indicator before pagination finishes', (
    tester,
  ) async {
    enlargeView(tester, size: const Size(600, 900));
    final controller = await makeController(tester);
    final bookFile = File('${tempDir.path}/loading.fb2')
      ..writeAsStringSync(_bookFb2());
    late BookMeta meta;
    await tester.runAsync(() async {
      meta = await controller.importBook(bookFile);
    });
    await tester.pumpWidget(
      MaterialApp(
        theme: NotesTheme.light(),
        home: ReaderScreen(controller: controller, meta: meta),
      ),
    );
    await tester.pump();
    expect(find.byKey(const ValueKey('reader-loading')), findsOneWidget);
    expect(find.text('Загрузка книги…'), findsOneWidget);
    expect(find.byType(CircularProgressIndicator), findsWidgets);
    await waitFor(
      tester,
      () => find.byKey(const ValueKey('reader-pages')).evaluate().isNotEmpty,
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('reader-loading')), findsNothing);
    expect(find.byKey(const ValueKey('reader-pages')), findsOneWidget);
  });

  testWidgets(
    'reader paginates, turns pages, saves and restores progress, TOC and settings',
    (tester) async {
      enlargeView(tester, size: const Size(600, 900));
      final controller = await makeController(tester);
      final bookFile = File('${tempDir.path}/long.fb2')
        ..writeAsStringSync(_bookFb2());
      late String bookId;
      await tester.runAsync(() async {
        final meta = await controller.importBook(bookFile);
        bookId = meta.id;
      });
      await tester.pumpWidget(
        MaterialApp(
          theme: NotesTheme.light(),
          home: BooksScreen(
            controller: controller,
            fileActions: _BooksFileActions(),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Тестовая книга для чтения'));
      await tester.pump();
      await waitFor(
        tester,
        () => find.byKey(const ValueKey('reader-pages')).evaluate().isNotEmpty,
      );
      await tester.pumpAndSettle();
      expect(find.byType(ReaderScreen), findsOneWidget);
      expect(find.textContaining('1 / '), findsOneWidget);
      final firstIndicator = tester
          .widgetList<Text>(find.byType(Text))
          .map((t) => t.data ?? '')
          .firstWhere((t) => RegExp(r'^1 / \d+$').hasMatch(t));
      final totalPages = int.parse(firstIndicator.split('/').last.trim());
      expect(totalPages, greaterThan(1));

      // Central tap hides both the bottom controls and the progress slider.
      expect(find.byKey(const ValueKey('reader-progress')), findsOneWidget);
      await tester.tapAt(const Offset(300, 400));
      await tester.pumpAndSettle();
      expect(find.byTooltip('Оглавление'), findsNothing);
      expect(find.byKey(const ValueKey('reader-progress')), findsNothing);
      await tester.tapAt(const Offset(300, 400));
      await tester.pumpAndSettle();
      expect(find.byTooltip('Оглавление'), findsOneWidget);
      expect(find.byKey(const ValueKey('reader-progress')), findsOneWidget);

      // Tap the right reading zone to turn to page 2.
      final pageRect = tester.getRect(
        find.byKey(const ValueKey('reader-page-0')),
      );
      await tester.tapAt(
        Offset(pageRect.right - pageRect.width * 0.1, pageRect.center.dy),
      );
      await tester.pumpAndSettle();
      expect(find.textContaining('2 / '), findsOneWidget);

      // Desktop keyboard arrows turn pages left/right.
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.pumpAndSettle();
      expect(find.textContaining('3 / '), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
      await tester.pumpAndSettle();
      expect(find.textContaining('2 / '), findsOneWidget);

      // Open TOC and jump to chapter two.
      await tester.tap(find.byTooltip('Оглавление'));
      await tester.pumpAndSettle();
      expect(find.text('Первая глава'), findsWidgets);
      expect(find.text('Вторая глава'), findsWidgets);
      await tester.tap(find.text('Вторая глава').last);
      await tester.pumpAndSettle();
      expect(find.textContaining('2 / '), findsNothing);

      // Change theme and font size from reader settings.
      await tester.tap(find.byTooltip('Настройки чтения'));
      await tester.pumpAndSettle();
      expect(find.text('Настройки чтения'), findsOneWidget);
      final pageBeforeArrow = tester
          .widgetList<Text>(find.byType(Text))
          .map((t) => t.data ?? '')
          .firstWhere((t) => RegExp(r'^\d+ / \d+$').hasMatch(t));
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.pumpAndSettle();
      expect(find.text(pageBeforeArrow), findsOneWidget);
      await tester.tap(find.text('Сепия'));
      await tester.pumpAndSettle();
      expect(controller.settings.readerTheme, 'sepia');
      final slider = find.byType(Slider).last;
      await tester.drag(slider, const Offset(120, 0));
      await tester.pumpAndSettle();
      expect(controller.settings.readerFontSize, isNot(18));
      Navigator.of(tester.element(find.text('Настройки чтения'))).pop();
      await tester.pumpAndSettle();

      // Close reader and ensure progress was persisted.
      await tester.tap(find.byTooltip('Назад'));
      await waitFor(
        tester,
        () => find.byType(BooksScreen).evaluate().isNotEmpty,
      );
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 200)),
      );
      await tester.pumpAndSettle();
      final saved = controller.workspace.book(bookId)!.progress;
      expect(saved.percent, greaterThan(0));
      expect(saved.chapter, greaterThanOrEqualTo(1));

      // Reopen and verify restored chapter/progress is not the first page.
      await tester.tap(find.text('Тестовая книга для чтения'));
      await tester.pump();
      await waitFor(
        tester,
        () => find.byKey(const ValueKey('reader-pages')).evaluate().isNotEmpty,
      );
      await tester.pumpAndSettle();
      expect(find.textContaining('1 / '), findsNothing);
    },
  );

  testWidgets('FB2 Comments link is clickable and jumps to notes', (
    tester,
  ) async {
    enlargeView(tester, size: const Size(600, 900));
    final controller = await makeController(tester);
    final xml = '''<?xml version="1.0" encoding="utf-8"?>
<FictionBook xmlns="http://www.gribuser.ru/xml/fictionbook/2.0">
<description><title-info>
<author><first-name>Данте</first-name></author>
<book-title>Комедия</book-title><lang>ru</lang>
</title-info></description>
<body><section>
<title><p>Песнь первая</p></title>
<p>Земную жизнь пройдя до половины.</p>
<p><a type="note" l:href="#note_1">Комментарии</a></p>
</section></body>
<body name="notes"><title><p>Примечания</p></title>
<section id="note_1"><title><p>Примечание</p></title>
<p>Текст примечания к первой песне.</p></section></body>
</FictionBook>''';
    final file = File('${tempDir.path}/dante.fb2')..writeAsStringSync(xml);
    await tester.runAsync(() => controller.importBook(file));
    await tester.pumpWidget(
      MaterialApp(
        theme: NotesTheme.light(),
        home: BooksScreen(
          controller: controller,
          fileActions: _BooksFileActions(),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Комедия'));
    await tester.pump();
    await waitFor(
      tester,
      () => find.byKey(const ValueKey('reader-pages')).evaluate().isNotEmpty,
    );
    await tester.pumpAndSettle();
    expect(find.textContaining('1 / '), findsOneWidget);
    final linkFinder = find.byWidgetPredicate(
      (widget) =>
          widget is RichText && widget.text.toPlainText() == 'Комментарии',
    );
    expect(linkFinder, findsOneWidget);
    await tester.tap(linkFinder);
    await tester.pumpAndSettle();
    expect(
      find.textContaining(
        'Текст примечания к первой песне.',
        findRichText: true,
      ),
      findsOneWidget,
    );
    expect(find.textContaining('2 / '), findsOneWidget);
  });

  testWidgets('FB2 title Comments link jumps to the exact notes page', (
    tester,
  ) async {
    enlargeView(tester, size: const Size(600, 900));
    final controller = await makeController(tester);
    final xml = '''<?xml version="1.0" encoding="utf-8"?>
<FictionBook xmlns="http://www.gribuser.ru/xml/fictionbook/2.0">
<description><title-info>
<author><first-name>Данте</first-name></author>
<book-title>Комедия</book-title><lang>ru</lang>
</title-info></description>
<body><section>
<title><p>ПЕСНЬ ПЕРВАЯ <a type="note" l:href="#note_2">Комментарии</a></p></title>
<p>Земную жизнь пройдя до половины.</p>
</section></body>
<body name="notes"><title><p>Примечания</p></title>
<section id="note_1"><title><p>СОКРАЩЕНИЯ</p></title><p>Текст сокращений.</p></section>
<section id="note_2"><title><p>АД</p><p>ПЕСНЬ ПЕРВАЯ</p><p>Лес – Холм спасения</p></title>
<p>Текст комментария к первой песне.</p></section>
</body>
</FictionBook>''';
    final file = File('${tempDir.path}/dante-title.fb2')
      ..writeAsStringSync(xml);
    await tester.runAsync(() => controller.importBook(file));
    await tester.pumpWidget(
      MaterialApp(
        theme: NotesTheme.light(),
        home: BooksScreen(
          controller: controller,
          fileActions: _BooksFileActions(),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Комедия'));
    await tester.pump();
    await waitFor(
      tester,
      () => find.byKey(const ValueKey('reader-pages')).evaluate().isNotEmpty,
    );
    await tester.pumpAndSettle();

    final titleFinder = find.byWidgetPredicate(
      (widget) =>
          widget is RichText &&
          widget.text.toPlainText().contains('Комментарии'),
    );
    expect(titleFinder, findsWidgets);
    final pageTitleFinder = titleFinder.first;
    final richText = tester.widget<RichText>(pageTitleFinder);
    final plain = richText.text.toPlainText();
    final linkStart = plain.indexOf('Комментарии');
    final render = tester.renderObject<RenderParagraph>(pageTitleFinder);
    final caret = render.getOffsetForCaret(
      TextPosition(offset: linkStart),
      const Rect.fromLTWH(0, 0, 2, 20),
    );
    final origin = tester.getTopLeft(pageTitleFinder);
    await tester.tapAt(origin + caret + const Offset(12, 10));
    await tester.pumpAndSettle();

    expect(
      find.textContaining(
        'Текст комментария к первой песне.',
        findRichText: true,
      ),
      findsOneWidget,
    );
    expect(
      find.textContaining('Текст сокращений.', findRichText: true),
      findsNothing,
    );
  });

  testWidgets('progress slider jumps to any place in the book', (tester) async {
    enlargeView(tester, size: const Size(600, 900));
    final controller = await makeController(tester);
    final bookFile = File('${tempDir.path}/long.fb2')
      ..writeAsStringSync(_bookFb2());
    late String bookId;
    await tester.runAsync(() async {
      final meta = await controller.importBook(bookFile);
      bookId = meta.id;
    });
    await tester.pumpWidget(
      MaterialApp(
        theme: NotesTheme.light(),
        home: BooksScreen(
          controller: controller,
          fileActions: _BooksFileActions(),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Тестовая книга для чтения'));
    await tester.pump();
    await waitFor(
      tester,
      () => find.byKey(const ValueKey('reader-pages')).evaluate().isNotEmpty,
    );
    await tester.pumpAndSettle();

    final sliderFinder = find.byKey(const ValueKey('reader-progress'));
    expect(sliderFinder, findsOneWidget);
    final sliderRect = tester.getRect(sliderFinder);
    await tester.tapAt(
      Offset(sliderRect.left + sliderRect.width * 0.7, sliderRect.center.dy),
    );
    await tester.pumpAndSettle();
    final slider = tester.widget<Slider>(sliderFinder);
    expect(slider.value, greaterThan(0.5));
    final indicator = tester
        .widgetList<Text>(find.byType(Text))
        .map((t) => t.data ?? '')
        .firstWhere((t) => RegExp(r'^\d+ / \d+$').hasMatch(t));
    final currentPage = int.parse(indicator.split('/').first.trim());
    final totalPages = int.parse(indicator.split('/').last.trim());
    expect(currentPage, greaterThan(totalPages ~/ 2));

    // Progress from the slider is persisted when leaving the reader.
    await tester.tap(find.byTooltip('Назад'));
    await waitFor(tester, () => find.byType(BooksScreen).evaluate().isNotEmpty);
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 200)),
    );
    await tester.pumpAndSettle();
    expect(
      controller.workspace.book(bookId)!.progress.percent,
      greaterThan(0.4),
    );
  });
}
