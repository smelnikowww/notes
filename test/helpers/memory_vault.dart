import 'package:notes/core/security/secret_vault.dart';

class MemorySecretBackend implements SecretStorageBackend {
  MemorySecretBackend({this.fail = false});
  bool fail;
  final Map<String, String> values = {};

  @override
  Future<String?> read(String key) async {
    if (fail) throw StateError('keyring unavailable');
    return values[key];
  }

  @override
  Future<void> write(String key, String value) async {
    if (fail) throw StateError('keyring unavailable');
    values[key] = value;
  }

  @override
  Future<void> delete(String key) async {
    if (fail) throw StateError('keyring unavailable');
    values.remove(key);
  }
}

class MemoryVault implements SecretVault {
  MemoryVault({this.available = true, this.stored});
  bool available;
  VaultSecrets? stored;

  @override
  Future<bool> isAvailable() async => available;

  @override
  Future<VaultSecrets?> read() async => stored;

  @override
  Future<void> write(VaultSecrets secrets) async {
    if (!available) {
      throw const SecretStoreUnavailable(
        reason: 'unavailable',
        hint: 'install keyring',
      );
    }
    stored = secrets;
  }

  @override
  Future<void> delete() async {
    stored = null;
  }
}
