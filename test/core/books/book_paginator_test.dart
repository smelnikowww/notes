import 'package:flutter/painting.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notes/core/books/book_models.dart';
import 'package:notes/core/books/book_paginator.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const baseStyle = TextStyle(fontSize: 16, height: 1.4);

  test('splits a long paragraph across pages without losing text', () {
    final text = List.generate(80, (i) => 'слово$i').join(' ');
    final chapters = [
      BookChapter(
        title: 'Глава',
        blocks: [
          const BookBlock(
            type: BookBlockType.heading,
            text: 'Заголовок',
            level: 1,
          ),
          BookBlock(type: BookBlockType.paragraph, text: text),
        ],
      ),
    ];
    final pagination = BookPaginator.paginate(
      chapters: chapters,
      pageWidth: 280,
      pageHeight: 180,
      baseStyle: baseStyle,
    );
    expect(pagination.pages.length, greaterThan(2));
    final collected = StringBuffer();
    var lastBlock = -1;
    for (final page in pagination.pages) {
      expect(page.items, isNotEmpty);
      for (final item in page.items) {
        if (item.blockIndex == 1) {
          if (lastBlock == 1) {
            expect(item.startOffset, collected.length);
          }
          collected.write(item.block.text);
          lastBlock = 1;
        }
      }
    }
    expect(collected.toString(), text);
    for (var i = 1; i < pagination.pages.length; i++) {
      expect(
        pagination.pages[i - 1].start <= pagination.pages[i].start,
        isTrue,
      );
    }
  });

  test('keeps chapters separate, images within page and page positions', () {
    final image = BookBlock(
      type: BookBlockType.image,
      imageBytes: null,
      imageWidth: 400,
      imageHeight: 100,
    );
    final chapters = [
      BookChapter(
        title: '1',
        blocks: [
          const BookBlock(
            type: BookBlockType.heading,
            text: 'Глава 1',
            level: 1,
          ),
          const BookBlock(
            type: BookBlockType.paragraph,
            text: 'Короткий текст первой главы.',
          ),
          image,
          const BookBlock(type: BookBlockType.separator),
        ],
      ),
      BookChapter(
        title: '2',
        blocks: const [
          BookBlock(type: BookBlockType.heading, text: 'Глава 2', level: 1),
          BookBlock(
            type: BookBlockType.listItem,
            text: 'Пункт списка',
            marker: '•',
            level: 0,
          ),
          BookBlock(type: BookBlockType.spacer),
          BookBlock(type: BookBlockType.paragraph, text: 'Финал.'),
        ],
      ),
    ];
    final pagination = BookPaginator.paginate(
      chapters: chapters,
      pageWidth: 320,
      pageHeight: 220,
      baseStyle: baseStyle,
    );
    expect(pagination.pages, isNotEmpty);
    final chapterIndexes = pagination.pages.map((p) => p.chapterIndex).toList();
    expect(chapterIndexes, containsAll([0, 1]));
    expect(chapterIndexes, orderedEquals([...chapterIndexes]..sort()));
    for (final page in pagination.pages) {
      for (final item in page.items) {
        if (item.block.isImage) {
          expect(item.height, lessThanOrEqualTo(220));
          expect(item.width, lessThanOrEqualTo(320));
        }
      }
    }
    final listItem = pagination.pages
        .expand((page) => page.items)
        .firstWhere((item) => item.block.type == BookBlockType.listItem);
    expect(listItem.marker, '•');
    expect(listItem.block.text, 'Пункт списка');
  });

  test('progress percent and page lookup follow document position', () {
    final chapters = [
      BookChapter(
        title: '1',
        blocks: [BookBlock(type: BookBlockType.paragraph, text: 'a' * 100)],
      ),
      BookChapter(
        title: '2',
        blocks: [BookBlock(type: BookBlockType.paragraph, text: 'b' * 100)],
      ),
    ];
    final total = BookMetrics.totalWeight(chapters);
    expect(
      BookMetrics.percentFor(
        chapters,
        const BookPosition(chapter: 0, block: 0, offset: 0),
        total,
      ),
      0,
    );
    expect(
      BookMetrics.percentFor(
        chapters,
        const BookPosition(chapter: 0, block: 0, offset: 50),
        total,
      ),
      closeTo(0.25, 0.0001),
    );
    expect(
      BookMetrics.percentFor(
        chapters,
        const BookPosition(chapter: 1, block: 0, offset: 50),
        total,
      ),
      closeTo(0.75, 0.0001),
    );
    expect(
      BookMetrics.percentFor(
        chapters,
        const BookPosition(chapter: 1, block: 0, offset: 100),
        total,
      ),
      closeTo(1.0, 0.0001),
    );

    final pagination = BookPaginator.paginate(
      chapters: chapters,
      pageWidth: 240,
      pageHeight: 100,
      baseStyle: baseStyle,
    );
    expect(pagination.pageForPosition(const BookPosition(chapter: 0)), 0);
    expect(
      pagination.pageForPosition(const BookPosition(chapter: 1)),
      greaterThan(0),
    );
    expect(
      pagination.pageForPosition(
        const BookPosition(chapter: 1, block: 0, offset: 99),
      ),
      pagination.pages.length - 1,
    );
  });

  test('empty pages for zero viewport and empty blocks are safe', () {
    final chapters = [
      const BookChapter(
        title: 'Empty',
        blocks: [
          BookBlock(type: BookBlockType.paragraph, text: ''),
          BookBlock(type: BookBlockType.spacer),
        ],
      ),
    ];
    expect(
      BookPaginator.paginate(
        chapters: chapters,
        pageWidth: 0,
        pageHeight: 0,
        baseStyle: baseStyle,
      ).pages,
      isEmpty,
    );
    final pagination = BookPaginator.paginate(
      chapters: chapters,
      pageWidth: 200,
      pageHeight: 200,
      baseStyle: baseStyle,
    );
    expect(pagination.pages, hasLength(1));
    expect(
      const BookPosition(chapter: 0, block: 1, offset: 0) >
          const BookPosition(chapter: 0, block: 0, offset: 5),
      isTrue,
    );
  });

  test(
    'paginateIncremental reports progress and matches sync pagination',
    () async {
      final chapters = List.generate(
        10,
        (c) => BookChapter(
          title: 'Глава $c',
          blocks: [
            BookBlock(type: BookBlockType.heading, text: 'Глава $c', level: 1),
            BookBlock(
              type: BookBlockType.paragraph,
              text: List.generate(12, (i) => 'слово$i').join(' '),
            ),
          ],
        ),
      );
      final progress = <double>[];
      final incremental = await BookPaginator.paginateIncremental(
        chapters: chapters,
        pageWidth: 260,
        pageHeight: 180,
        baseStyle: baseStyle,
        chaptersPerBatch: 2,
        onProgress: (done, total) => progress.add(done / total),
      );
      final sync = BookPaginator.paginate(
        chapters: chapters,
        pageWidth: 260,
        pageHeight: 180,
        baseStyle: baseStyle,
      );
      expect(progress, [0.2, 0.4, 0.6, 0.8, 1.0]);
      expect(incremental.pages.length, sync.pages.length);
      expect(
        incremental.pages.map((p) => p.start.chapter).toList(),
        sync.pages.map((p) => p.start.chapter).toList(),
      );
    },
  );
}
