import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import '../models/node.dart';

/// Credentials of the FileBrowser account used by the Cloud tab.
enum FileBrowserSecret { username, password }

/// The only place where secrets are persisted: SSH private keys, passphrases,
/// passwords, FileBrowser credentials and the App Lock hash.
///
/// Backends: Android Keystore, iOS / macOS Keychain, Windows Credential
/// Manager (DPAPI), Linux Secret Service (libsecret / GNOME Keyring / KWallet).
class SecureStore {
  SecureStore([FlutterSecureStorage? storage])
    : _storage =
          storage ??
          const FlutterSecureStorage(
            // The legacy (file based) keychain works for unsigned / ad-hoc
            // signed builds, which is what public CI produces. The data
            // protection keychain would require a provisioning profile.
            mOptions: MacOsOptions(usesDataProtectionKeychain: false),
            // iOS: readable once the device is unlocked, never synced to
            // iCloud Keychain nor restored on another device from a backup.
            iOptions: IOSOptions(accessibility: KeychainAccessibility.unlocked_this_device),
          );

  final FlutterSecureStorage _storage;

  static const _prefix = 'celeaucloud.';

  Future<String?> read(String key) => _storage.read(key: '$_prefix$key');

  /// Writes [value]; a null or empty value deletes the entry.
  Future<void> write(String key, String? value) async {
    if (value == null || value.isEmpty) {
      await _storage.delete(key: '$_prefix$key');
    } else {
      await _storage.write(key: '$_prefix$key', value: value);
    }
  }

  Future<void> delete(String key) => _storage.delete(key: '$_prefix$key');

  // --- Node secrets -----------------------------------------------------------

  static String nodeKey(NodeKind node, NodeSecret secret) =>
      'node.${node.name}.${secret.name}';


  // --- FileBrowser credentials --------------------------------------------------

  static String fileBrowserKey(FileBrowserSecret secret) => 'filebrowser.${secret.name}';

  Future<({String? username, String? password})> readFileBrowserCredentials() async {
    final values = await Future.wait([
      for (final s in FileBrowserSecret.values) read(fileBrowserKey(s)),
    ]);
    return (
      username: values[FileBrowserSecret.username.index],
      password: values[FileBrowserSecret.password.index],
    );
  }

  Future<void> writeFileBrowserSecret(FileBrowserSecret secret, String? value) =>
      write(fileBrowserKey(secret), value);

  Future<void> deleteFileBrowserCredentials() async {
    for (final s in FileBrowserSecret.values) {
      await delete(fileBrowserKey(s));
    }
  }

  /// Removes everything CeleauCloud stored (used by "Reset app").
  Future<void> wipe() async {
    final all = await _storage.readAll();
    for (final key in all.keys) {
      if (key.startsWith(_prefix)) await _storage.delete(key: key);
    }
  }
}
