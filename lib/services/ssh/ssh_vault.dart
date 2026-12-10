/// SSH settings of each administrator account of this device: connection
/// settings, keys, passwords and trusted host keys.
///
/// One entry of secure storage per account. When the account has an App Lock,
/// the entry is encrypted (AES-256-GCM) with a key derived from its PIN or
/// password, with a salt of its own: the stored lock hash never opens it.
/// Without a lock, the entry relies on the secure storage of the system only.
///
/// An entry is erased only when its account is no longer an administrator, when
/// the user removes that account and chooses so, or by "Reset app". It goes
/// back to clear only if the user turns the lock off.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:isolate';
import 'dart:math';
import 'dart:typed_data';

import 'package:pointycastle/export.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../data/models/node.dart';
import '../../data/storage/host_key_store.dart';
import '../../data/storage/secure_store.dart';

/// Everything SSH of one account. Immutable.
class SshProfile {
  const SshProfile({
    this.configs = const {},
    this.secrets = const {},
    this.hostKeys = const {},
  });

  final Map<NodeKind, NodeConfig> configs;
  final Map<NodeKind, Map<NodeSecret, String>> secrets;
  final Map<NodeKind, TrustedHostKey> hostKeys;

  bool get isEmpty => configs.isEmpty && secrets.isEmpty && hostKeys.isEmpty;

  NodeConfig configOf(NodeKind node) => configs[node] ?? const NodeConfig();

  NodeSecrets secretsOf(NodeKind node) {
    final values = secrets[node] ?? const {};
    return NodeSecrets(
      privateKey: values[NodeSecret.privateKey],
      passphrase: values[NodeSecret.passphrase],
      password: values[NodeSecret.password],
      sudoPassword: values[NodeSecret.sudoPassword],
    );
  }

  SshProfile withConfig(NodeKind node, NodeConfig config) => SshProfile(
    configs: {...configs, node: config},
    secrets: secrets,
    hostKeys: hostKeys,
  );

  /// A null or empty [value] removes the secret.
  SshProfile withSecret(NodeKind node, NodeSecret secret, String? value) {
    final values = {...?secrets[node]};
    if (value == null || value.isEmpty) {
      values.remove(secret);
    } else {
      values[secret] = value;
    }
    final all = {...secrets, node: values};
    if (values.isEmpty) all.remove(node);
    return SshProfile(configs: configs, secrets: all, hostKeys: hostKeys);
  }

  SshProfile withHostKey(NodeKind node, TrustedHostKey? key) {
    final keys = {...hostKeys};
    if (key == null) {
      keys.remove(node);
    } else {
      keys[node] = key;
    }
    return SshProfile(configs: configs, secrets: secrets, hostKeys: keys);
  }

  /// [other] replaces this profile for every machine it has settings of.
  SshProfile mergedWith(SshProfile other) {
    var result = this;
    for (final node in NodeKind.values) {
      final config = other.configs[node];
      if (config != null) {
        result = SshProfile(
          configs: {...result.configs, node: config},
          secrets: {...result.secrets}..remove(node),
          hostKeys: {...result.hostKeys}..remove(node),
        );
      }
      for (final e in (other.secrets[node] ?? const {}).entries) {
        result = result.withSecret(node, e.key, e.value);
      }
      final key = other.hostKeys[node];
      if (key != null) result = result.withHostKey(node, key);
    }
    return result;
  }

  Map<String, Object?> toJson() => {
    for (final node in NodeKind.values)
      node.name: {
        'config': ?configs[node]?.toJson(),
        'secrets': {
          for (final e in (secrets[node] ?? const {}).entries)
            e.key.name: e.value,
        },
        'hostKey': ?hostKeys[node]?.toJson(),
      },
  };

  factory SshProfile.fromJson(Map<String, Object?> json) {
    var profile = const SshProfile();
    for (final node in NodeKind.values) {
      final entry = json[node.name];
      if (entry is! Map) continue;
      final config = entry['config'];
      if (config is Map) {
        profile = profile.withConfig(
          node,
          NodeConfig.fromJson(config.cast<String, Object?>()),
        );
      }
      final values = entry['secrets'];
      if (values is Map) {
        for (final secret in NodeSecret.values) {
          final value = values[secret.name];
          if (value is String) {
            profile = profile.withSecret(node, secret, value);
          }
        }
      }
      final key = entry['hostKey'];
      if (key is Map) {
        profile = profile.withHostKey(
          node,
          TrustedHostKey.tryParse(jsonEncode(key)),
        );
      }
    }
    return profile;
  }

  /// The same settings under the names of earlier versions and of exported
  /// files: `node.<m>.config` and `hostkey.<m>` (JSON), `node.<m>.<secret>`.
  static SshProfile fromFlat(
    String? Function(String key) pref,
    Map<String, String> secretValues,
  ) {
    var profile = const SshProfile();
    for (final node in NodeKind.values) {
      final config = pref('node.${node.name}.config');
      if (config != null) {
        try {
          profile = profile.withConfig(
            node,
            NodeConfig.fromJson(jsonDecode(config) as Map<String, Object?>),
          );
        } catch (_) {
          // Damaged settings are as good as absent.
        }
      }
      for (final secret in NodeSecret.values) {
        final value = secretValues[SecureStore.nodeKey(node, secret)];
        if (value != null) {
          profile = profile.withSecret(node, secret, value);
        }
      }
      final key = TrustedHostKey.tryParse(pref('hostkey.${node.name}'));
      if (key != null) profile = profile.withHostKey(node, key);
    }
    return profile;
  }

  @override
  String toString() => 'SshProfile(<redacted>)';
}

/// The entry is encrypted and the App Lock has not been passed yet.
class SshVaultLocked implements Exception {
  const SshVaultLocked();

  @override
  String toString() =>
      'The SSH settings of this account are locked. Enter its PIN.';
}

/// The entry cannot be opened with the PIN of the account, or is damaged.
class SshVaultUnreadable implements Exception {
  const SshVaultUnreadable();

  @override
  String toString() =>
      'The SSH settings stored for this account cannot be opened. Enter them '
      'again, or import a settings file.';
}

typedef _VaultKey = ({Uint8List bytes, String salt, int rounds});

class SshVault {
  SshVault(this._store, this._prefs, {this.rounds = 120000});

  final SecureStore _store;
  final SharedPreferences _prefs;
  final int rounds;

  /// Keys derived since the app started, kept in memory only.
  final Map<String, _VaultKey> _keys = {};
  final Set<String> _unreadable = {};
  final Map<String, Future<void>> _queue = {};
  final StreamController<String> _changes = StreamController.broadcast();

  /// Accounts whose entry was opened, replaced or erased.
  Stream<String> get changes => _changes.stream;

  static String _entry(String account) => 'ssh.$account';

  /// The entry under the former lock, while the lock is being changed.
  static String _previous(String account) => 'ssh.$account.previous';

  /// One operation at a time per account, in the order asked.
  Future<T> _serial<T>(String account, Future<T> Function() action) {
    final result = (_queue[account] ?? Future<void>.value()).then(
      (_) => action(),
    );
    _queue[account] = result.then<void>((_) {}, onError: (Object _) {});
    return result;
  }

  Future<Map<String, Object?>?> _raw(String account) async {
    final text = await _store.read(_entry(account));
    if (text == null) return null;
    try {
      return jsonDecode(text) as Map<String, Object?>;
    } catch (_) {
      throw const SshVaultUnreadable();
    }
  }

  static Uint8List _random(int length) {
    final random = Random.secure();
    return Uint8List.fromList(List.generate(length, (_) => random.nextInt(256)));
  }

  static Future<Uint8List> _derive(String secret, String salt, int rounds) {
    final bytes = Uint8List.fromList(utf8.encode(secret));
    final saltBytes = base64.decode(salt);
    return Isolate.run(() {
      final kdf = PBKDF2KeyDerivator(HMac(SHA256Digest(), 64))
        ..init(Pbkdf2Parameters(saltBytes, rounds, 32));
      return kdf.process(bytes);
    });
  }

  static Uint8List _gcm(
    bool encrypt,
    Uint8List key,
    Uint8List nonce,
    String account,
    Uint8List input,
  ) {
    // The account is authenticated: an entry cannot be moved to another one.
    final cipher = GCMBlockCipher(AESEngine())
      ..init(
        encrypt,
        AEADParameters(
          KeyParameter(key),
          128,
          nonce,
          Uint8List.fromList(utf8.encode('celeau-ssh|1|$account')),
        ),
      );
    return cipher.process(input);
  }

  static SshProfile _open(
    String account,
    Map<String, Object?> raw,
    Uint8List key,
  ) {
    try {
      final plain = _gcm(
        false,
        key,
        base64.decode(raw['nonce']! as String),
        account,
        base64.decode(raw['data']! as String),
      );
      return SshProfile.fromJson(
        jsonDecode(utf8.decode(plain)) as Map<String, Object?>,
      );
    } catch (_) {
      throw const SshVaultUnreadable();
    }
  }

  Future<bool> _sealedEntry(String account) async {
    try {
      final raw = await _raw(account);
      return raw != null && raw['profile'] == null;
    } on SshVaultUnreadable {
      return false;
    }
  }

  /// Encrypted when a key of this account is known. An encrypted entry is never
  /// replaced by a clear one, unless the lock is [turningOff].
  Future<void> _write(
    String account,
    SshProfile profile, {
    bool turningOff = false,
  }) async {
    final key = _keys[account];
    final Map<String, Object?> entry;
    if (key == null) {
      if (!turningOff && await _sealedEntry(account)) {
        throw const SshVaultLocked();
      }
      entry = {'v': 1, 'profile': profile.toJson()};
    } else {
      final nonce = _random(12);
      entry = {
        'v': 1,
        'salt': key.salt,
        'rounds': key.rounds,
        'nonce': base64.encode(nonce),
        'data': base64.encode(
          _gcm(
            true,
            key.bytes,
            nonce,
            account,
            Uint8List.fromList(utf8.encode(jsonEncode(profile.toJson()))),
          ),
        ),
      };
    }
    await _store.write(_entry(account), jsonEncode(entry));
  }

  Future<SshProfile?> _read(String account) async {
    final raw = await _raw(account);
    if (raw == null) return null;
    if (raw['profile'] case final Map<String, Object?> profile) {
      return SshProfile.fromJson(profile);
    }
    if (_unreadable.contains(account)) throw const SshVaultUnreadable();
    final key = _keys[account];
    if (key == null) throw const SshVaultLocked();
    return _open(account, raw, key.bytes);
  }

  Future<bool> exists(String account) async =>
      (await _store.read(_entry(account))) != null;

  /// Null when the account has no SSH settings yet. Throws [SshVaultLocked] or
  /// [SshVaultUnreadable].
  Future<SshProfile?> read(String account) =>
      _serial(account, () => _read(account));

  /// Changes the entry. Never overwrites one that cannot be read, except an
  /// unreadable one, which is replaced.
  Future<SshProfile> update(
    String account,
    SshProfile Function(SshProfile current) change,
  ) => _serial(account, () async {
    SshProfile current;
    try {
      current = await _read(account) ?? const SshProfile();
    } on SshVaultUnreadable {
      current = const SshProfile();
    }
    final next = change(current);
    await _write(account, next);
    _unreadable.remove(account);
    return next;
  });

  /// Imported settings: merged into what can be read, machine by machine. What
  /// cannot be read is replaced; a locked entry throws [SshVaultLocked].
  Future<void> import(String account, SshProfile incoming) =>
      _serial(account, () async {
        SshProfile current;
        try {
          current = await _read(account) ?? const SshProfile();
        } on SshVaultUnreadable {
          current = const SshProfile();
        }
        await _write(account, current.mergedWith(incoming));
        _unreadable.remove(account);
        _changes.add(account);
      });

  /// The App Lock of [account] was passed (or just set) with [secret].
  Future<void> unlock(String account, String secret) =>
      _serial(account, () async {
        _unreadable.remove(account);
        Map<String, Object?>? raw;
        try {
          raw = await _raw(account);
        } on SshVaultUnreadable {
          // Whatever replaces it is encrypted.
          _keys[account] = await _newKey(secret);
          _unreadable.add(account);
          _changes.add(account);
          return;
        }
        if (raw != null && raw['profile'] == null) {
          var key = await _keyFor(account, raw, secret);
          if (key == null) {
            // A change of lock that was interrupted: the former lock still
            // opens the copy kept for that case.
            final former = await _store.read(_previous(account));
            if (former != null) {
              key = await _keyFor(
                account,
                jsonDecode(former) as Map<String, Object?>,
                secret,
              );
              if (key != null) await _store.write(_entry(account), former);
            }
          }
          if (key == null) {
            // Whatever replaces it is encrypted with this secret.
            _keys[account] = await _newKey(secret);
            _unreadable.add(account);
            _changes.add(account);
            return;
          }
          _keys[account] = key;
        } else {
          // Stored in clear until now: encrypted from this point.
          final profile = raw == null ? null : await _read(account);
          _keys[account] = await _newKey(secret);
          if (profile != null) await _write(account, profile);
        }
        await _store.delete(_previous(account));
        _changes.add(account);
      });

  /// The key of [secret] if it opens [sealed], else null.
  Future<_VaultKey?> _keyFor(
    String account,
    Map<String, Object?> sealed,
    String secret,
  ) async {
    final salt = sealed['salt'] as String? ?? '';
    final count = (sealed['rounds'] as num?)?.toInt() ?? rounds;
    final bytes = await _derive(secret, salt, count);
    try {
      _open(account, sealed, bytes);
    } on SshVaultUnreadable {
      return null;
    }
    return (bytes: bytes, salt: salt, rounds: count);
  }

  Future<_VaultKey> _newKey(String secret) async {
    final salt = base64.encode(_random(16));
    return (
      bytes: await _derive(secret, salt, rounds),
      salt: salt,
      rounds: rounds,
    );
  }

  /// Whether the entry of [account] exists and is encrypted.
  Future<bool> isSealed(String account) =>
      _serial(account, () => _sealedEntry(account));

  /// Before the lock changes: an entry encrypted with the former one goes
  /// straight to the new key, never through clear text. The former entry is
  /// kept until [unlock] is called with the new lock, so that an interruption
  /// loses nothing. A clear entry is left for [unlock] to encrypt.
  Future<void> rekey(String account, String secret) =>
      _serial(account, () async {
        if (!_keys.containsKey(account) || !await _sealedEntry(account)) return;
        final former = await _store.read(_entry(account));
        final SshProfile? profile;
        try {
          profile = await _read(account);
        } on SshVaultUnreadable {
          return;
        }
        if (profile == null) return;
        await _store.write(_previous(account), former);
        _keys[account] = await _newKey(secret);
        await _write(account, profile);
        _changes.add(account);
      });

  /// The administrator turned the lock off: from now on the entry relies on the
  /// secure storage of the system only. Used for nothing else.
  Future<void> removeLock(String account) => _serial(account, () async {
    if (_keys.containsKey(account)) {
      SshProfile? profile;
      try {
        profile = await _read(account);
      } on SshVaultUnreadable {
        profile = null;
      }
      _keys.remove(account);
      if (profile != null) await _write(account, profile, turningOff: true);
    }
  });

  /// Closes the entry of [account] until its next [unlock].
  void forgetKey(String account) {
    _keys.remove(account);
    _unreadable.remove(account);
  }

  Future<void> erase(String account) => _serial(account, () async {
    await _store.delete(_entry(account));
    await _store.delete(_previous(account));
    _keys.remove(account);
    _unreadable.remove(account);
    _changes.add(account);
  });

  void forgetKeys() {
    _keys.clear();
    _unreadable.clear();
  }

  /// Settings of earlier versions, one set for the whole device.
  Future<SshProfile> _legacy() async {
    final secrets = <String, String>{};
    for (final node in NodeKind.values) {
      for (final secret in NodeSecret.values) {
        final key = SecureStore.nodeKey(node, secret);
        final value = await _store.read(key);
        if (value != null) secrets[key] = value;
      }
    }
    return SshProfile.fromFlat(_prefs.getString, secrets);
  }

  /// Gives the settings of earlier versions to [account], an administrator,
  /// unless it has its own. They are removed only once the copy is readable.
  Future<bool> adoptLegacy(String account) => _serial(account, () async {
    if (await _store.read(_entry(account)) != null) return false;
    final legacy = await _legacy();
    if (legacy.isEmpty) return false;
    await _write(account, legacy);
    await _read(account);
    for (final node in NodeKind.values) {
      for (final secret in NodeSecret.values) {
        await _store.delete(SecureStore.nodeKey(node, secret));
      }
      await _prefs.remove('node.${node.name}.config');
      await _prefs.remove('hostkey.${node.name}');
    }
    return true;
  });
}
