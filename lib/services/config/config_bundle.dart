/// What goes into an exported settings file. Both directions use fixed lists:
/// nothing outside them is ever read or written.
library;

import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import '../../data/models/node.dart';
import '../../data/storage/secure_store.dart';
import '../ssh/ssh_vault.dart';
import 'config_crypto.dart';

enum ConfigKind {
  admin('Admin (full)'),
  family('Family profile');

  const ConfigKind(this.label);
  final String label;
}

const _urlKey = 'filebrowser.url';
const _wakeUrlKey = 'wake.url';
const _wakeTokenKey = 'wake.token';
const _settingsKey = 'settings.v1';
const _displayKeys = ['themeMode', 'cloudGridView', 'showHiddenFiles'];

final _userKey = SecureStore.fileBrowserKey(FileBrowserSecret.username);
final _passwordKey = SecureStore.fileBrowserKey(FileBrowserSecret.password);

List<String> get _nodePrefs => [
  for (final n in NodeKind.values) ...['node.${n.name}.config', 'hostkey.${n.name}'],
];

List<String> get _nodeSecrets => [
  for (final n in NodeKind.values)
    for (final s in NodeSecret.values) SecureStore.nodeKey(n, s),
];

class ConfigBundle {
  const ConfigBundle({
    required this.kind,
    this.prefs = const {},
    this.secrets = const {},
    this.display = const {},
  });

  final ConfigKind kind;
  final Map<String, String> prefs;
  final Map<String, String> secrets;

  /// Appearance settings of a family profile.
  final Map<String, Object?> display;

  static Map<String, Object?> _settings(SharedPreferences prefs) {
    try {
      return (jsonDecode(prefs.getString(_settingsKey) ?? '{}') as Map)
          .cast<String, Object?>();
    } catch (_) {
      return {};
    }
  }

  /// [familyUser] is the member the family profile is meant for: no password
  /// is ever put in such a profile, and no SSH setting. [ssh] are the settings
  /// of the administrator signed in, for a full export.
  static Future<ConfigBundle> collect({
    required ConfigKind kind,
    required SharedPreferences prefs,
    required SecureStore store,
    SshProfile ssh = const SshProfile(),
    String familyUser = '',
  }) async {
    final values = <String, String>{};
    final secrets = <String, String>{};
    Future<void> secret(String key) async {
      final v = await store.read(key);
      if (v != null && v.isNotEmpty) secrets[key] = v;
    }

    for (final key in [_urlKey, _wakeUrlKey]) {
      final v = prefs.getString(key);
      if (v != null) values[key] = v;
    }
    await secret(_wakeTokenKey);
    if (kind == ConfigKind.family) {
      if (familyUser.trim().isNotEmpty) secrets[_userKey] = familyUser.trim();
      final all = _settings(prefs);
      return ConfigBundle(
        kind: kind,
        prefs: values,
        secrets: secrets,
        display: {
          for (final k in _displayKeys)
            if (all.containsKey(k)) k: all[k],
        },
      );
    }
    for (final n in NodeKind.values) {
      final config = ssh.configs[n];
      if (config != null) {
        values['node.${n.name}.config'] = jsonEncode(config.toJson());
      }
      final hostKey = ssh.hostKeys[n];
      if (hostKey != null) {
        values['hostkey.${n.name}'] = jsonEncode(hostKey.toJson());
      }
      for (final e in (ssh.secrets[n] ?? const {}).entries) {
        secrets[SecureStore.nodeKey(n, e.key)] = e.value;
      }
    }
    final settings = _settings(prefs)..remove('downloadDirectory');
    if (settings.isNotEmpty) values[_settingsKey] = jsonEncode(settings);
    for (final key in [_userKey, _passwordKey]) {
      await secret(key);
    }
    return ConfigBundle(kind: kind, prefs: values, secrets: secrets);
  }

  String encode() => jsonEncode({
    'kind': kind.name,
    'prefs': prefs,
    'secrets': secrets,
    'display': display,
  });

  /// Keys that the kind does not allow are dropped.
  factory ConfigBundle.decode(String text) {
    try {
      final j = jsonDecode(text) as Map<String, Object?>;
      final kind = ConfigKind.values.byName(j['kind']! as String);
      final family = kind == ConfigKind.family;
      final allowedPrefs = {
        _urlKey,
        _wakeUrlKey,
        if (!family) ...[_settingsKey, ..._nodePrefs],
      };
      final allowedSecrets = {
        _userKey,
        _wakeTokenKey,
        if (!family) ...[_passwordKey, ..._nodeSecrets],
      };
      Map<String, String> filtered(Object? map, Set<String> allowed) => {
        for (final e in (map as Map? ?? const {}).entries)
          if (allowed.contains(e.key) && e.value is String)
            e.key as String: e.value as String,
      };
      return ConfigBundle(
        kind: kind,
        prefs: filtered(j['prefs'], allowedPrefs),
        secrets: filtered(j['secrets'], allowedSecrets),
        display: {
          for (final e in (j['display'] as Map? ?? const {}).entries)
            if (_displayKeys.contains(e.key)) e.key as String: e.value,
        },
      );
    } catch (_) {
      throw const ConfigFileException('The settings in this file are damaged.');
    }
  }

  /// Human readable list of what will change. No secret value is shown.
  List<String> summary() {
    String has(String key, String label) =>
        secrets.containsKey(key) ? label : '';
    return [
      'Type: ${kind.label}',
      if (prefs[_urlKey] != null) 'FileBrowser address: ${prefs[_urlKey]}',
      if (secrets[_userKey] != null) 'User name: ${secrets[_userKey]}',
      has(_passwordKey, 'FileBrowser password'),
      if (prefs[_wakeUrlKey] != null) 'Wake service: ${prefs[_wakeUrlKey]}',
      has(_wakeTokenKey, 'Wake service token'),
      for (final n in NodeKind.values) ...[
        if (prefs['node.${n.name}.config'] != null) '${n.label}: SSH connection',
        if (_nodeSecrets.any(
          (k) => k.startsWith('node.${n.name}.') && secrets.containsKey(k),
        ))
          '${n.label}: SSH key and/or passwords',
        if (prefs['hostkey.${n.name}'] != null) '${n.label}: trusted host key',
      ],
      if (prefs[_settingsKey] != null)
        'All app settings, including commands run on your servers',
      if (display.isNotEmpty) 'Display preferences',
    ].where((l) => l.isNotEmpty).toList();
  }

  /// SSH settings go to the vault of the account the file describes (or of the
  /// one already set up here). [accountOf] names it from the server address and
  /// the user name. Without any account yet, they wait for the first
  /// administrator who signs in.
  ///
  /// False when they were left out: that account already has SSH settings
  /// encrypted on this device, which only its PIN can change.
  Future<bool> apply(
    SharedPreferences target,
    SecureStore store, {
    required SshVault vault,
    required String Function(String server, String username) accountOf,
  }) async {
    // A saved secret is never sent to a server the file replaces.
    if (prefs[_urlKey] != null && prefs[_urlKey] != target.getString(_urlKey) ||
        secrets[_userKey] != null &&
            secrets[_userKey] != await store.read(_userKey)) {
      await store.delete(_passwordKey);
    }
    if (prefs[_wakeUrlKey] != null &&
        prefs[_wakeUrlKey] != target.getString(_wakeUrlKey)) {
      await store.delete(_wakeTokenKey);
    }
    // Forget the cached role: the server decides again.
    await store.delete('cloud.session');
    final sshPrefs = _nodePrefs.toSet();
    final sshSecrets = _nodeSecrets.toSet();
    for (final e in prefs.entries) {
      if (!sshPrefs.contains(e.key)) await target.setString(e.key, e.value);
    }
    for (final e in secrets.entries) {
      if (!sshSecrets.contains(e.key)) await store.write(e.key, e.value);
    }
    final ssh = SshProfile.fromFlat((key) => prefs[key], secrets);
    var sshImported = true;
    if (!ssh.isEmpty) {
      final server = target.getString(_urlKey) ?? '';
      final user = await store.read(_userKey) ?? '';
      if (server.isNotEmpty && user.isNotEmpty) {
        try {
          await vault.import(accountOf(server, user), ssh);
        } on SshVaultLocked {
          sshImported = false;
        }
      } else {
        // Where earlier versions kept them: see `SshVault.adoptLegacy`.
        for (final e in prefs.entries) {
          if (sshPrefs.contains(e.key)) await target.setString(e.key, e.value);
        }
        for (final e in secrets.entries) {
          if (sshSecrets.contains(e.key)) await store.write(e.key, e.value);
        }
      }
    }
    if (display.isNotEmpty) {
      await target.setString(
        _settingsKey,
        jsonEncode(_settings(target)..addAll(display)),
      );
    }
    return sshImported;
  }
}
