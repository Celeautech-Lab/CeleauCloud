import 'dart:convert';

import 'package:celeau_cloud/data/models/node.dart';
import 'package:celeau_cloud/data/storage/secure_store.dart';
import 'package:celeau_cloud/services/config/config_bundle.dart';
import 'package:celeau_cloud/services/config/config_crypto.dart';
import 'package:celeau_cloud/services/ssh/ssh_vault.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _passphrase = 'correct horse battery';
const _rounds = ConfigCrypto.minIterations;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('encryption', () {
    late String file;

    setUpAll(() {
      file = ConfigCrypto.encrypt('top secret', _passphrase, rounds: _rounds);
    });

    test('round trips and hides the content', () {
      expect(file, isNot(contains('top secret')));
      expect(ConfigCrypto.decrypt(file, _passphrase), 'top secret');
    });

    test('uses many iterations by default', () {
      expect(ConfigCrypto.iterations, greaterThanOrEqualTo(600000));
    });

    test('rejects a wrong passphrase and any modification', () {
      expect(
        () => ConfigCrypto.decrypt(file, 'another passphrase'),
        throwsA(isA<ConfigFileException>()),
      );
      final json = jsonDecode(file) as Map<String, Object?>;
      for (final change in [
        {'data': base64.encode(List.filled(40, 1))},
        {'iterations': _rounds + 1},
        {'iterations': 1},
        {'salt': base64.encode(List.filled(16, 0))},
        {'format': 'other'},
      ]) {
        expect(
          () => ConfigCrypto.decrypt(
            jsonEncode({...json, ...change}),
            _passphrase,
          ),
          throwsA(isA<ConfigFileException>()),
          reason: '$change',
        );
      }
    });

    test('same input gives different files', () {
      final other = ConfigCrypto.encrypt('top secret', _passphrase, rounds: _rounds);
      expect(other, isNot(file));
    });

    test('refuses a short passphrase', () {
      expect(
        () => ConfigCrypto.encrypt('x', 'short'),
        throwsA(isA<ConfigFileException>()),
      );
    });
  });

  group('content', () {
    late SharedPreferences prefs;
    late SecureStore store;
    late SshVault vault;

    const ssh = SshProfile(
      configs: {NodeKind.nas: NodeConfig(host: 'nas.example', username: 'example')},
      secrets: {
        NodeKind.nas: {
          NodeSecret.privateKey: 'PRIVATE KEY BODY',
          NodeSecret.sudoPassword: 'sudo-secret',
        },
      },
    );

    String account(String server, String username) => '$server|$username';

    Future<void> apply(ConfigBundle bundle) =>
        bundle.apply(prefs, store, vault: vault, accountOf: account);

    Future<void> reset(
      Map<String, Object> values,
      Map<String, String> secrets,
    ) async {
      SharedPreferences.setMockInitialValues(values);
      prefs = await SharedPreferences.getInstance();
      await prefs.reload();
      FlutterSecureStorage.setMockInitialValues({
        for (final e in secrets.entries) 'celeaucloud.${e.key}': e.value,
      });
      store = SecureStore();
      vault = SshVault(store, prefs, rounds: 1000);
    }

    setUp(
      () => reset(
        {
          'filebrowser.url': 'http://100.64.0.1:8080',
          'wake.url': 'http://192.0.2.2:8787',
          'settings.v1':
              '{"themeMode":"dark","updateCommand":"run me","cloudStartPath":"/x"}',
        },
        {
          'filebrowser.username': 'boss',
          'filebrowser.password': 'boss-password',
          'wake.token': 'example-token',
        },
      ),
    );

    Future<ConfigBundle> collect(ConfigKind kind) => ConfigBundle.collect(
      kind: kind,
      prefs: prefs,
      store: store,
      ssh: ssh,
      familyUser: 'kid',
    );

    test('a family profile carries no SSH nor admin secret', () async {
      final text = (await collect(ConfigKind.family)).encode();
      for (final secret in [
        'PRIVATE KEY BODY',
        'sudo-secret',
        'boss',
        'nas.example',
        'run me',
        'node.',
      ]) {
        expect(text, isNot(contains(secret)), reason: secret);
      }
      final bundle = ConfigBundle.decode(text);
      expect(bundle.secrets.values, containsAll(['kid', 'example-token']));
      expect(bundle.display, {'themeMode': 'dark'});
    });

    test('a family profile sets up the wake service on a new device', () async {
      final text = (await collect(ConfigKind.family)).encode();
      await reset({}, {});
      await apply(ConfigBundle.decode(text));
      expect(prefs.getString('wake.url'), 'http://192.0.2.2:8787');
      expect(await store.read('wake.token'), 'example-token');
    });

    test('a forged family profile cannot bring SSH settings', () {
      final bundle = ConfigBundle.decode(
        jsonEncode({
          'kind': 'family',
          'prefs': {'node.nas.config': '{}', 'applock.enabled': 'x'},
          'secrets': {'node.nas.privateKey': 'k', 'filebrowser.password': 'p'},
        }),
      );
      expect(bundle.prefs, isEmpty);
      expect(bundle.secrets, isEmpty);
    });

    test('a full export restores on an empty device', () async {
      final text = (await collect(ConfigKind.admin)).encode();
      await reset({}, {});
      final bundle = ConfigBundle.decode(text);
      expect(bundle.summary().join(), isNot(contains('PRIVATE KEY BODY')));
      expect(bundle.summary().join(), isNot(contains('boss-password')));
      await apply(bundle);
      final restored = await vault.read('http://100.64.0.1:8080|boss');
      expect(restored!.configOf(NodeKind.nas).host, 'nas.example');
      expect(restored.secretsOf(NodeKind.nas).privateKey, 'PRIVATE KEY BODY');
      // Nothing is left in the device-wide places of earlier versions.
      expect(prefs.getString('node.nas.config'), isNull);
      expect(await store.read('node.nas.privateKey'), isNull);
      expect(await store.read('filebrowser.password'), 'boss-password');
    });

    test('an old password is not sent to a new server', () async {
      await vault.update('someone', (_) => ssh);
      await apply(
        const ConfigBundle(
          kind: ConfigKind.family,
          prefs: {'filebrowser.url': 'http://192.0.2.9:8080'},
          display: {'themeMode': 'light'},
        ),
      );
      expect(await store.read('filebrowser.password'), isNull);
      expect(await vault.read('someone'), isNotNull);
      final settings = jsonDecode(prefs.getString('settings.v1')!) as Map;
      expect(settings['themeMode'], 'light');
      expect(settings['updateCommand'], 'run me');
    });
  });
}
