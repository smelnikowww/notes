import 'dart:convert';
import 'dart:math';

import 'package:crypto/crypto.dart';

import '../settings/local_settings.dart';

enum PinCheckStatus { ok, wrong, locked, invalidFormat }

class PinCheckResult {
  const PinCheckResult(this.status, {this.remainingLockout});

  final PinCheckStatus status;
  final Duration? remainingLockout;
}

/// App-level PIN gate. The PIN is not used to encrypt the archive.
class PinService {
  PinService({required this.settingsStore, DateTime Function()? clock})
    : _clock = clock ?? DateTime.now;

  static const int pinLength = 4;
  static const int maxFreeAttempts = 5;
  static const Duration baseLockout = Duration(seconds: 30);
  static const Duration maxLockout = Duration(minutes: 5);

  final LocalSettingsStore settingsStore;
  final DateTime Function() _clock;

  static bool isValidPinFormat(String pin) => RegExp(r'^\d{4}$').hasMatch(pin);

  static String generateKey() {
    final random = Random.secure();
    final bytes = List<int>.generate(32, (_) => random.nextInt(256));
    return base64.encode(bytes);
  }

  Future<void> setPin(String pin, {String? keyBase64}) async {
    if (!isValidPinFormat(pin)) {
      throw ArgumentError('PIN должен состоять из 4 цифр.');
    }
    final random = Random.secure();
    final saltBytes = List<int>.generate(16, (_) => random.nextInt(256));
    final salt = base64.encode(saltBytes);
    final usesKey = keyBase64 != null && keyBase64.isNotEmpty;
    final verifier = _computeVerifier(
      pin: pin,
      salt: salt,
      keyBase64: usesKey ? keyBase64 : null,
    );
    final settings = settingsStore.settings;
    settings.pinSalt = salt;
    settings.pinVerifier = verifier;
    settings.pinUsesKey = usesKey;
    settings.failedPinAttempts = 0;
    settings.pinLockedUntil = null;
    await settingsStore.save();
  }

  Future<PinCheckResult> verifyPin(String pin, {String? keyBase64}) async {
    final settings = settingsStore.settings;
    final now = _clock();
    final lockedUntil = settings.pinLockedUntil;
    if (lockedUntil != null && lockedUntil.isAfter(now)) {
      return PinCheckResult(
        PinCheckStatus.locked,
        remainingLockout: lockedUntil.difference(now),
      );
    }
    if (!isValidPinFormat(pin)) {
      return const PinCheckResult(PinCheckStatus.invalidFormat);
    }
    if (settings.pinVerifier.isEmpty || settings.pinSalt.isEmpty) {
      return const PinCheckResult(PinCheckStatus.wrong);
    }
    final effectiveKey = settings.pinUsesKey ? keyBase64 : null;
    if (settings.pinUsesKey && (effectiveKey == null || effectiveKey.isEmpty)) {
      return const PinCheckResult(PinCheckStatus.wrong);
    }
    final candidate = _computeVerifier(
      pin: pin,
      salt: settings.pinSalt,
      keyBase64: effectiveKey,
    );
    if (_constantTimeEquals(candidate, settings.pinVerifier)) {
      settings.failedPinAttempts = 0;
      settings.pinLockedUntil = null;
      await settingsStore.save();
      return const PinCheckResult(PinCheckStatus.ok);
    }

    settings.failedPinAttempts++;
    if (settings.failedPinAttempts >= maxFreeAttempts) {
      final overflow = settings.failedPinAttempts - maxFreeAttempts;
      var duration = baseLockout * (1 << overflow.clamp(0, 4));
      if (duration > maxLockout) {
        duration = maxLockout;
      }
      settings.pinLockedUntil = now.add(duration);
    }
    await settingsStore.save();
    final locked = settings.pinLockedUntil;
    return PinCheckResult(
      PinCheckStatus.wrong,
      remainingLockout: locked != null && locked.isAfter(now)
          ? locked.difference(now)
          : null,
    );
  }

  Future<void> clearAttempts() async {
    final settings = settingsStore.settings;
    settings.failedPinAttempts = 0;
    settings.pinLockedUntil = null;
    await settingsStore.save();
  }

  String _computeVerifier({
    required String pin,
    required String salt,
    String? keyBase64,
  }) {
    final input = utf8.encode('notes-pin-v1:$salt:$pin');
    if (keyBase64 != null) {
      final key = base64.decode(keyBase64);
      final digest = Hmac(sha256, key).convert(input).bytes;
      return base64.encode(digest);
    }
    // Fallback without OS keychain: slow down offline guessing a little.
    var bytes = sha256.convert(input).bytes;
    final saltBytes = utf8.encode(salt);
    for (var i = 0; i < 5000; i++) {
      bytes = sha256.convert([...bytes, ...saltBytes]).bytes;
    }
    return base64.encode(bytes);
  }

  bool _constantTimeEquals(String a, String b) {
    final aBytes = utf8.encode(a);
    final bBytes = utf8.encode(b);
    if (aBytes.length != bBytes.length) {
      return false;
    }
    var diff = 0;
    for (var i = 0; i < aBytes.length; i++) {
      diff |= aBytes[i] ^ bBytes[i];
    }
    return diff == 0;
  }
}
