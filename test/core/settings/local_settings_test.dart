import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:notes/core/settings/local_settings.dart';

void main() {
  late Directory tempDir;
  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('notes_settings_');
  });
  tearDown(() async {
    await tempDir.delete(recursive: true);
  });

  test('defaults when settings file is missing and round-trips', () async {
    final store = await LocalSettingsStore.open(tempDir);
    expect(store.settings.initialized, isFalse);
    expect(store.settings.branch, 'main');
    expect(store.settings.localDirty, isFalse);
    expect(store.settings.showLineNumbers, isFalse);
    expect(store.settings.alternateLineBackgrounds, isFalse);
    expect(store.settings.readerFontSize, 18);
    expect(store.settings.readerTheme, 'day');

    store.settings
      ..initialized = true
      ..repoUrl = 'https://example.com/repo.git'
      ..branch = 'notes/dev'
      ..pinSalt = 'salt'
      ..pinVerifier = 'verifier'
      ..failedPinAttempts = 2
      ..pinLockedUntil = DateTime.utc(2026, 12, 18, 12)
      ..localDirty = true
      ..lastSyncAt = DateTime.utc(2026, 12, 18, 11)
      ..showLineNumbers = true
      ..alternateLineBackgrounds = true
      ..readerFontSize = 24
      ..readerTheme = 'night';
    await store.save();

    final reopened = await LocalSettingsStore.open(tempDir);
    expect(reopened.settings.initialized, isTrue);
    expect(reopened.settings.repoUrl, 'https://example.com/repo.git');
    expect(reopened.settings.branch, 'notes/dev');
    expect(reopened.settings.failedPinAttempts, 2);
    expect(reopened.settings.pinLockedUntil, DateTime.utc(2026, 12, 18, 12));
    expect(reopened.settings.localDirty, isTrue);
    expect(reopened.settings.showLineNumbers, isTrue);
    expect(reopened.settings.alternateLineBackgrounds, isTrue);
    expect(reopened.settings.readerFontSize, 24);
    expect(reopened.settings.readerTheme, 'night');
  });

  test('rejects corrupted settings', () async {
    File('${tempDir.path}/settings.json').writeAsStringSync('{broken');
    await expectLater(
      LocalSettingsStore.open(tempDir),
      throwsA(isA<SettingsException>()),
    );
  });
}
