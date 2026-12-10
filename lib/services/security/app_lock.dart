import 'dart:convert';
import 'dart:isolate';
import 'dart:math';
import 'dart:typed_data';

import 'package:pointycastle/export.dart';

import '../../data/storage/secure_store.dart';

enum LockType {
  pin('PIN'),
  password('Password');

  const LockType(this.label);
  final String label;
}

/// App Lock credential storage, one credential per account of this device.
///
/// The PIN / password itself is never stored: only a PBKDF2-HMAC-SHA256 hash
/// with a random salt, in secure storage. A null account is the single lock of
/// earlier versions, given to the first account that signs in.
class AppLockService {
  AppLockService(this._store);

  final SecureStore _store;

  static const _hash = 'hash';
  static const _salt = 'salt';
  static const _rounds = 'iterations';
  static const _type = 'type';
  static const iterations = 120000;

  /// Identifies an account (server address and user name) without putting
  /// either in a storage key.
  static String accountId(String server, String username) {
    final key = '${server.replaceFirst(RegExp(r'/+$'), '')}\n$username';
    return SHA256Digest()
        .process(Uint8List.fromList(utf8.encode(key)))
        .map((b) => b.toRadixString(16).padLeft(2, '0'))
        .join();
  }

  static String _key(String? account, String name) =>
      account == null ? 'applock.$name' : 'applock.$account.$name';

  Future<bool> isConfigured(String? account) async =>
      (await _store.read(_key(account, _hash))) != null;

  Future<void> setCredential(String? account, LockType type, String secret) async {
    final salt = _randomBytes(16);
    final hash = await _derive(secret, salt, iterations);
    await _store.write(_key(account, _salt), base64.encode(salt));
    await _store.write(_key(account, _rounds), '$iterations');
    await _store.write(_key(account, _type), type.name);
    await _store.write(_key(account, _hash), base64.encode(hash));
  }

  Future<bool> verify(String? account, String secret) async {
    final hashB64 = await _store.read(_key(account, _hash));
    final saltB64 = await _store.read(_key(account, _salt));
    if (hashB64 == null || saltB64 == null) return false;
    final rounds =
        int.tryParse(await _store.read(_key(account, _rounds)) ?? '') ??
        iterations;
    final expected = base64.decode(hashB64);
    final actual = await _derive(secret, base64.decode(saltB64), rounds);
    return _constantTimeEquals(expected, actual);
  }

  /// Gives the lock of an earlier version to [account], unless it has one.
  Future<void> adopt(String account) async {
    if (!await isConfigured(account)) {
      for (final name in [_salt, _rounds, _type, _hash]) {
        await _store.write(_key(account, name), await _store.read(_key(null, name)));
      }
    }
    await clear(null);
  }

  Future<void> clear(String? account) async {
    for (final name in [_hash, _salt, _rounds, _type]) {
      await _store.delete(_key(account, name));
    }
  }

  static Future<Uint8List> _derive(String secret, Uint8List salt, int rounds) {
    final secretBytes = Uint8List.fromList(utf8.encode(secret));
    return Isolate.run(() {
      final kdf = PBKDF2KeyDerivator(HMac(SHA256Digest(), 64))
        ..init(Pbkdf2Parameters(salt, rounds, 32));
      return kdf.process(secretBytes);
    });
  }

  static Uint8List _randomBytes(int n) {
    final rnd = Random.secure();
    return Uint8List.fromList(List.generate(n, (_) => rnd.nextInt(256)));
  }

  static bool _constantTimeEquals(List<int> a, List<int> b) {
    if (a.length != b.length) return false;
    var diff = 0;
    for (var i = 0; i < a.length; i++) {
      diff |= a[i] ^ b[i];
    }
    return diff == 0;
  }
}
