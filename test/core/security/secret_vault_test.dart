import 'package:flutter_test/flutter_test.dart';
import 'package:notes/core/security/secret_vault.dart';

import '../../helpers/memory_vault.dart';

void main() {
  test('stores, reads and deletes secrets through backend', () async {
    final backend = MemorySecretBackend();
    final vault = SecureStorageVault(backend: backend);
    expect(await vault.isAvailable(), isTrue);
    expect(await vault.read(), isNull);

    const secrets = VaultSecrets(
      archivePassword: 'pw',
      gitToken: 'token',
      pinKey: 'key',
    );
    await vault.write(secrets);
    final read = await vault.read();
    expect(read!.archivePassword, 'pw');
    expect(read.gitToken, 'token');
    expect(read.pinKey, 'key');
    expect(backend.values.keys, contains(SecureStorageVault.storageKey));

    await vault.delete();
    expect(await vault.read(), isNull);
  });

  test('reports unavailable keyring with install hint', () async {
    final backend = MemorySecretBackend(fail: true);
    final vault = SecureStorageVault(backend: backend);
    expect(await vault.isAvailable(), isFalse);
    await expectLater(
      vault.read(),
      throwsA(
        isA<SecretStoreUnavailable>().having(
          (error) => error.hint,
          'hint',
          allOf(contains('gnome-keyring'), contains('libsecret')),
        ),
      ),
    );
    await expectLater(
      vault.write(
        const VaultSecrets(archivePassword: 'a', gitToken: 'b', pinKey: 'c'),
      ),
      throwsA(isA<SecretStoreUnavailable>()),
    );
  });

  test('malformed blob yields null instead of crashing', () async {
    final backend = MemorySecretBackend();
    backend.values[SecureStorageVault.storageKey] = 'not-json';
    final vault = SecureStorageVault(backend: backend);
    expect(await vault.read(), isNull);
  });
}
