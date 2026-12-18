import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:notes/core/security/pin_service.dart';
import 'package:notes/core/settings/local_settings.dart';

void main() {
  late Directory tempDir;
  late LocalSettingsStore store;
  late DateTime now;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('notes_pin_');
    store = await LocalSettingsStore.open(tempDir);
    now = DateTime.utc(2026, 12, 18, 10);
  });

  tearDown(() async {
    await tempDir.delete(recursive: true);
  });

  PinService service() => PinService(settingsStore: store, clock: () => now);

  test('accepts only 4-digit pins', () async {
    expect(PinService.isValidPinFormat('1234'), isTrue);
    expect(PinService.isValidPinFormat('123'), isFalse);
    expect(PinService.isValidPinFormat('12a4'), isFalse);
    expect(PinService.isValidPinFormat('١٢٣٤'), isFalse);
  });

  test('sets and verifies PIN with OS key', () async {
    final key = PinService.generateKey();
    final pin = service();
    await pin.setPin('1234', keyBase64: key);

    expect(
      (await pin.verifyPin('1234', keyBase64: key)).status,
      PinCheckStatus.ok,
    );
    expect(
      (await pin.verifyPin('9999', keyBase64: key)).status,
      PinCheckStatus.wrong,
    );
    expect((await pin.verifyPin('1234')).status, PinCheckStatus.wrong);
    expect(store.settings.pinVerifier, isNot(contains('1234')));
  });

  test('fallback verifier works without key', () async {
    final pin = service();
    await pin.setPin('4321');
    expect(store.settings.pinUsesKey, isFalse);
    expect((await pin.verifyPin('4321')).status, PinCheckStatus.ok);
    expect((await pin.verifyPin('0000')).status, PinCheckStatus.wrong);
  });

  test('throttles attempts and unlocks after time passes', () async {
    final key = PinService.generateKey();
    final pin = service();
    await pin.setPin('1234', keyBase64: key);

    for (var i = 0; i < 4; i++) {
      final result = await pin.verifyPin('0000', keyBase64: key);
      expect(result.status, PinCheckStatus.wrong);
      expect(result.remainingLockout, isNull);
    }
    final fifth = await pin.verifyPin('0000', keyBase64: key);
    expect(fifth.status, PinCheckStatus.wrong);
    expect(fifth.remainingLockout, isNotNull);
    expect(store.settings.pinLockedUntil, isNotNull);

    final duringLock = await pin.verifyPin('1234', keyBase64: key);
    expect(duringLock.status, PinCheckStatus.locked);
    expect(duringLock.remainingLockout, isNotNull);

    now = store.settings.pinLockedUntil!.add(const Duration(seconds: 1));
    final afterLock = await pin.verifyPin('1234', keyBase64: key);
    expect(afterLock.status, PinCheckStatus.ok);
    expect(store.settings.failedPinAttempts, 0);
    expect(store.settings.pinLockedUntil, isNull);
  });

  test('lockout grows and is capped', () async {
    final pin = service();
    await pin.setPin('1234');
    for (var i = 0; i < 5; i++) {
      await pin.verifyPin('0000');
    }
    final firstLock = store.settings.pinLockedUntil!;
    expect(firstLock.difference(now), const Duration(seconds: 30));

    now = firstLock.add(const Duration(seconds: 1));
    await pin.verifyPin('0000');
    final secondLock = store.settings.pinLockedUntil!;
    expect(secondLock.difference(now), const Duration(seconds: 60));

    for (var i = 0; i < 20; i++) {
      now = store.settings.pinLockedUntil!.add(const Duration(seconds: 1));
      await pin.verifyPin('0000');
      final lock = store.settings.pinLockedUntil!;
      expect(
        lock.difference(now),
        lessThanOrEqualTo(const Duration(minutes: 5)),
      );
    }
  });

  test('invalid format returns invalidFormat', () async {
    final pin = service();
    await pin.setPin('1234');
    expect((await pin.verifyPin('12')).status, PinCheckStatus.invalidFormat);
  });
}
