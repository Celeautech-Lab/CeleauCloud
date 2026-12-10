import 'dart:convert';

import 'package:celeau_cloud/data/models/node.dart';
import 'package:celeau_cloud/data/storage/host_key_store.dart';
import 'package:celeau_cloud/data/storage/secure_store.dart';
import 'package:celeau_cloud/providers/core_providers.dart';
import 'package:celeau_cloud/providers/lock_provider.dart';
import 'package:celeau_cloud/providers/session_provider.dart';
import 'package:celeau_cloud/providers/ssh_vault_provider.dart';
import 'package:celeau_cloud/services/family/session.dart';
import 'package:celeau_cloud/services/security/app_lock.dart';
import 'package:celeau_cloud/services/ssh/ssh_vault.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _server = 'http://100.64.0.1:8080';

final _profile = SshProfile(
  configs: const {
    NodeKind.nas: NodeConfig(host: 'nas.example', username: 'example'),
  },
  secrets: const {
    NodeKind.nas: {NodeSecret.privateKey: 'PRIVATE KEY BODY'},
  },
  hostKeys: {
    NodeKind.nas: TrustedHostKey(
      host: 'nas.example',
      port: 22,
      type: 'ssh-ed25519',
      fingerprint: 'SHA256:example',
      firstSeen: DateTime.utc(2026),
    ),
  },
);

/// Remembers everything written to secure storage.
class _Recording extends SecureStore {
  _Recording(this.writes);

  final List<String> writes;

  @override
  Future<void> write(String key, String? value) {
    if (value != null) writes.add(value);
    return super.write(key, value);
  }
}

/// The session, changed by hand.
class _Session extends SessionNotifier {
  @override
  SessionState build() => const SessionState();

  void signIn(String user, {required bool admin}) => state = SessionState(
    session: CloudSession(
      server: _server,
      username: user,
      role: admin ? CloudRole.admin : CloudRole.standard,
      home: '/',
    ),
  );

  void signOut() => state = const SessionState();
}

void main() {
  late SharedPreferences prefs;
  late SecureStore store;

  Future<void> reset([
    Map<String, Object> values = const {},
    Map<String, String> secrets = const {},
  ]) async {
    SharedPreferences.setMockInitialValues(values);
    prefs = await SharedPreferences.getInstance();
    await prefs.reload();
    FlutterSecureStorage.setMockInitialValues({
      for (final e in secrets.entries) 'celeaucloud.${e.key}': e.value,
    });
    store = SecureStore();
  }

  setUp(reset);

  SshVault vault() => SshVault(store, prefs, rounds: 1000);

  Future<String> everything() async =>
      jsonEncode(await const FlutterSecureStorage().readAll());

  String? key(SshProfile? p) => p?.secretsOf(NodeKind.nas).privateKey;

  group('the vault', () {
    test('keeps one set of settings per account', () async {
      final v = vault();
      await v.update('alice', (_) => _profile);
      final read = (await v.read('alice'))!;
      expect(key(read), 'PRIVATE KEY BODY');
      expect(read.configOf(NodeKind.nas).host, 'nas.example');
      expect(read.hostKeys[NodeKind.nas]!.fingerprint, 'SHA256:example');
      expect(await v.read('bob'), isNull);
    });

    test('is encrypted with the PIN of the account', () async {
      await vault().update('alice', (_) => _profile);
      final first = vault();
      await first.unlock('alice', '1111');
      final raw = await everything();
      expect(raw, isNot(contains('PRIVATE KEY BODY')));
      expect(raw, isNot(contains('nas.example')));
      expect(key(await first.read('alice')), 'PRIVATE KEY BODY');

      // Next launch: closed until the PIN is given.
      final next = vault();
      await expectLater(next.read('alice'), throwsA(isA<SshVaultLocked>()));
      await expectLater(
        next.update('alice', (p) => const SshProfile()),
        throwsA(isA<SshVaultLocked>()),
      );
      await next.unlock('alice', '1111');
      expect(key(await next.read('alice')), 'PRIVATE KEY BODY');
    });

    test('a wrong PIN opens nothing and destroys nothing', () async {
      final v = vault();
      await v.update('alice', (_) => _profile);
      await v.unlock('alice', '1111');
      final other = vault();
      await other.unlock('alice', '2222');
      await expectLater(
        other.read('alice'),
        throwsA(isA<SshVaultUnreadable>()),
      );
      await other.unlock('alice', '1111');
      expect(key(await other.read('alice')), 'PRIVATE KEY BODY');
    });

    test('cannot be moved to another account', () async {
      final v = vault();
      await v.update('alice', (_) => _profile);
      await v.unlock('alice', '1111');
      await store.write('ssh.mallory', await store.read('ssh.alice'));
      final other = vault();
      await other.unlock('mallory', '1111');
      await expectLater(
        other.read('mallory'),
        throwsA(isA<SshVaultUnreadable>()),
      );
    });

    test('survives removing and changing the lock', () async {
      final v = vault();
      await v.update('alice', (_) => _profile);
      await v.unlock('alice', '1111');
      await v.removeLock('alice');
      expect(key(await vault().read('alice')), 'PRIVATE KEY BODY');
      await v.unlock('alice', '3333');
      final next = vault();
      await next.unlock('alice', '3333');
      expect(key(await next.read('alice')), 'PRIVATE KEY BODY');
    });

    test('a change of lock never goes through clear text', () async {
      final writes = <String>[];
      final v = SshVault(_Recording(writes), prefs, rounds: 1000);
      await v.update('alice', (_) => _profile);
      await v.unlock('alice', '1111');
      writes.clear();
      await v.rekey('alice', '2222');
      await v.unlock('alice', '2222');
      expect(writes, isNotEmpty);
      expect(writes.join(), isNot(contains('PRIVATE KEY BODY')));
      expect(await everything(), isNot(contains('.previous')));
      final next = vault();
      await next.unlock('alice', '2222');
      expect(key(await next.read('alice')), 'PRIVATE KEY BODY');
    });

    test('an interrupted change of lock loses nothing', () async {
      final v = vault();
      await v.update('alice', (_) => _profile);
      await v.unlock('alice', '1111');
      // The new lock was never saved: the former one is still asked.
      await v.rekey('alice', '2222');
      final next = vault();
      await next.unlock('alice', '1111');
      expect(key(await next.read('alice')), 'PRIVATE KEY BODY');
      expect(await everything(), isNot(contains('.previous')));
    });

    test('an encrypted entry is never replaced by a clear one', () async {
      final v = vault();
      await v.update('alice', (_) => _profile);
      await v.unlock('alice', '1111');
      final closed = vault();
      await expectLater(
        closed.import('alice', _profile),
        throwsA(isA<SshVaultLocked>()),
      );
      await expectLater(
        closed.update('alice', (p) => p),
        throwsA(isA<SshVaultLocked>()),
      );
      expect(await closed.isSealed('alice'), isTrue);
      // Another PIN: what replaces the unreadable entry is encrypted too.
      await closed.unlock('alice', '2222');
      await closed.update('alice', (_) => _profile);
      expect(await closed.isSealed('alice'), isTrue);
      expect(await everything(), isNot(contains('PRIVATE KEY BODY')));
    });

    test('takes over the settings of earlier versions, once', () async {
      await reset(
        {'node.nas.config': '{"host":"nas.example","username":"example"}'},
        {'node.nas.privateKey': 'PRIVATE KEY BODY'},
      );
      final v = vault();
      expect(await v.adoptLegacy('alice'), isTrue);
      expect(key(await v.read('alice')), 'PRIVATE KEY BODY');
      expect(prefs.getString('node.nas.config'), isNull);
      expect(await store.read('node.nas.privateKey'), isNull);
      expect(await v.adoptLegacy('bob'), isFalse);
      expect(await v.read('bob'), isNull);
    });
  });

  group('with the signed in account', () {
    ProviderContainer container() {
      final app = ProviderContainer.test(
        overrides: [
          sharedPreferencesProvider.overrideWithValue(prefs),
          secureStoreProvider.overrideWithValue(store),
          sshVaultProvider.overrideWithValue(vault()),
          sessionProvider.overrideWith(_Session.new),
        ],
      );
      app.listen(sshProfileProvider, (_, _) {});
      return app;
    }

    _Session session(ProviderContainer app) =>
        app.read(sessionProvider.notifier) as _Session;

    Future<SshAccess> settle(ProviderContainer app) async {
      await Future<void>.delayed(const Duration(milliseconds: 20));
      return app.read(sshProfileProvider.notifier).ready();
    }

    final alice = AppLockService.accountId(_server, 'alice');

    test('a member signing in neither sees nor erases them', () async {
      final app = container();
      session(app).signIn('alice', admin: true);
      await settle(app);
      await app.read(sshProfileProvider.notifier).edit((_) => _profile);

      session(app).signOut();
      session(app).signIn('kid', admin: false);
      var access = await settle(app);
      expect(access.status, SshAccessStatus.closed);
      expect(access.profile.isEmpty, isTrue);
      await expectLater(
        app.read(sshProfileProvider.notifier).edit((p) => p),
        throwsUnsupportedError,
      );

      session(app).signIn('alice', admin: true);
      access = await settle(app);
      expect(key(access.profile), 'PRIVATE KEY BODY');
    });

    test('another administrator does not get them', () async {
      final app = container();
      session(app).signIn('alice', admin: true);
      await settle(app);
      await app.read(sshProfileProvider.notifier).edit((_) => _profile);
      session(app).signIn('carol', admin: true);
      expect((await settle(app)).profile.isEmpty, isTrue);
    });

    test('they are erased when this account loses its rights', () async {
      final app = container();
      session(app).signIn('alice', admin: true);
      await settle(app);
      await app.read(sshProfileProvider.notifier).edit((_) => _profile);
      session(app).signIn('alice', admin: false);
      await settle(app);
      expect(await vault().exists(alice), isFalse);
    });

    test('the App Lock encrypts them and opens them again', () async {
      var app = container();
      session(app).signIn('alice', admin: true);
      await settle(app);
      await app.read(sshProfileProvider.notifier).edit((_) => _profile);
      var lock = app.read(appLockProvider.notifier);
      await lock.signedInAs(alice);
      await lock.enable(LockType.pin, '1111');
      expect(await everything(), isNot(contains('PRIVATE KEY BODY')));

      // Next launch: nothing is readable before the PIN.
      app = container();
      session(app).signIn('alice', admin: true);
      expect((await settle(app)).status, SshAccessStatus.locked);
      lock = app.read(appLockProvider.notifier);
      expect(await lock.unlock('1111'), UnlockResult.success);
      expect(key((await settle(app)).profile), 'PRIVATE KEY BODY');

      await lock.disable();
      expect(key(await vault().read(alice)), 'PRIVATE KEY BODY');
    });

    Future<ProviderContainer> locked() async {
      final app = container();
      session(app).signIn('alice', admin: true);
      await settle(app);
      await app.read(sshProfileProvider.notifier).edit((_) => _profile);
      final lock = app.read(appLockProvider.notifier);
      await lock.signedInAs(alice);
      await lock.enable(LockType.pin, '1111');
      return app;
    }

    test('removing the account deletes its SSH settings by default', () async {
      final app = await locked();
      await app.read(appLockProvider.notifier).forgetAccount(account: alice);
      expect(await vault().exists(alice), isFalse);
      expect(await everything(), isNot(contains(alice)));
    });

    test('or keeps them encrypted, behind the same PIN', () async {
      var app = await locked();
      var lock = app.read(appLockProvider.notifier);
      expect(await lock.sealFor(alice, '9999'), isFalse);
      expect(await lock.sealFor(alice, '1111'), isTrue);
      await lock.forgetAccount(account: alice, keepSsh: true);
      expect(await everything(), isNot(contains('PRIVATE KEY BODY')));
      expect(await vault().exists(alice), isTrue);

      app = container();
      lock = app.read(appLockProvider.notifier);
      await lock.signedInAs(alice);
      expect(app.read(appLockProvider).locked, isTrue);
      session(app).signIn('alice', admin: true);
      await settle(app);
      expect(await lock.unlock('1111'), UnlockResult.success);
      expect(key((await settle(app)).profile), 'PRIVATE KEY BODY');
    });

    test('never keeps them in clear', () async {
      final app = container();
      session(app).signIn('alice', admin: true);
      await settle(app);
      await app.read(sshProfileProvider.notifier).edit((_) => _profile);
      // No lock: nothing encrypts them, so they cannot be kept.
      await expectLater(
        app
            .read(appLockProvider.notifier)
            .forgetAccount(account: alice, keepSsh: true),
        throwsStateError,
      );
    });
  });
}
