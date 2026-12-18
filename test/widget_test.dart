import 'dart:io';
import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:notes/app/app_controller.dart';
import 'package:notes/core/app/notes_service.dart';
import 'package:notes/core/archive/archive_service.dart';
import 'package:notes/core/archive/seven_zip.dart';
import 'package:notes/core/editor/draft_store.dart';
import 'package:notes/core/security/pin_service.dart';
import 'package:notes/ui/notes_app.dart';

import 'helpers/memory_vault.dart';

void main() {
  testWidgets('fresh start shows setup screen', (tester) async {
    tester.view.physicalSize = const Size(1000, 2400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    late Directory tempDir;
    late AppController controller;
    await tester.runAsync(() async {
      tempDir = await Directory.systemTemp.createTemp('notes_widget_');
      final service = await NotesService.open(
        appDataDir: tempDir,
        archiveService: ArchiveService(SevenZipService(executable: '7z')),
        vault: MemoryVault(),
      );
      controller = AppController(
        service: service,
        pinService: PinService(settingsStore: service.settingsStore),
        drafts: DraftStore(service.draftsDir),
      );
    });
    addTearDown(() async {
      await tester.runAsync(() => tempDir.delete(recursive: true));
    });

    await tester.pumpWidget(NotesApp(controller: controller));
    await tester.pumpAndSettle();

    expect(find.text('Первый запуск'), findsOneWidget);
    expect(find.text('URL репозитория'), findsOneWidget);
    expect(find.text('Подключиться'), findsOneWidget);
  });
}
