import 'package:celeau_cloud/providers/core_providers.dart';
import 'package:celeau_cloud/providers/lock_provider.dart';
import 'package:celeau_cloud/services/cloud/cloud_backend.dart';
import 'package:celeau_cloud/services/family/family_admin.dart';
import 'package:celeau_cloud/services/family/password.dart';
import 'package:celeau_cloud/services/family/quota.dart';
import 'package:celeau_cloud/services/security/app_lock.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'fakes/fake_filebrowser.dart';

const _password = 'member-password-1';

void main() {
  group('quota allocation', () {
    const room = Allocation(
      capacity: 1000 * gibibyte,
      margin: 32 * gibibyte,
      assigned: 900 * gibibyte,
    );

    test('only increases are limited, by the space still free', () {
      ensureAllocatable(room, previous: null, next: 68 * gibibyte);
      expect(
        () => ensureAllocatable(room, previous: null, next: 68 * gibibyte + 1),
        throwsA(isA<OverAllocation>()),
      );
      // What the account already has stays available to it.
      ensureAllocatable(room, previous: 100 * gibibyte, next: 168 * gibibyte);
      expect(
        () => ensureAllocatable(
          room,
          previous: 100 * gibibyte,
          next: 169 * gibibyte,
        ),
        throwsA(
          isA<OverAllocation>().having(
            (e) => e.message,
            'message',
            contains('at most 168'),
          ),
        ),
      );
      ensureAllocatable(room, previous: 100, next: null);
    });

    test('a removed disk warns but still lets quotas go down', () {
      const shrunk = Allocation(
        capacity: 500 * gibibyte,
        margin: 32 * gibibyte,
        assigned: 900 * gibibyte,
      );
      expect(shrunk.overcommitted, isTrue);
      expect(room.overcommitted, isFalse);
      ensureAllocatable(shrunk, previous: 100 * gibibyte, next: 50 * gibibyte);
      expect(
        () => ensureAllocatable(shrunk, previous: null, next: 1),
        throwsA(isA<OverAllocation>()),
      );
    });

    test('an unknown capacity refuses to promise anything', () {
      const unknown = Allocation(capacity: 0, margin: 0, assigned: 0);
      expect(
        () => ensureAllocatable(unknown, previous: null, next: 1),
        throwsA(isA<OverAllocation>()),
      );
    });

    test('the margin is kept with the quotas', () {
      final book = QuotaBook(users: {'a': 1, 'gone': 5}, family: 2, margin: 0);
      final copy = QuotaBook.decode(book.encode());
      expect(copy.margin, 0);
      expect(copy.assignedTo(['a', 'b']), 3); // a deleted account is ignored
    });
  });

  group('on the server', () {
    late FakeFileBrowser server;
    late CloudBackend backend;
    late FamilyAdmin admin;

    setUp(() async {
      server = await FakeFileBrowser.start();
      server.diskTotal = 100 * gibibyte;
      backend = server.adminClient();
      admin = FamilyAdmin(
        backend: backend,
        adminName: FakeFileBrowser.adminName,
        signInAs: server.client,
      );
    });

    tearDown(() async {
      backend.close();
      await server.close();
    });

    Future<void> create(String name, {int? quota}) => admin.createMember(
      username: name,
      password: _password,
      actingPassword: FakeFileBrowser.adminPassword,
      quota: quota,
    );

    test('quotas never add up beyond the capacity minus the margin', () async {
      await create('kid', quota: 40 * gibibyte);
      // 100 - 32 - 40 = 28 left.
      await expectLater(
        create('teen', quota: 29 * gibibyte),
        throwsA(isA<OverAllocation>()),
      );
      expect(server.userNamed('teen'), isNull, reason: 'nothing is created');
      await expectLater(
        admin.setFamilyQuota(29 * gibibyte),
        throwsA(isA<OverAllocation>()),
      );
      await admin.setQuota(FakeFileBrowser.adminName, 28 * gibibyte);
      await expectLater(
        admin.setQuota('kid', 41 * gibibyte),
        throwsA(isA<OverAllocation>()),
      );

      // A disk is added: read again, nothing to configure.
      server.diskTotal = 200 * gibibyte;
      await admin.setQuota('kid', 60 * gibibyte);

      // A disk is removed: warned, nothing deleted.
      server.diskTotal = 50 * gibibyte;
      final overview = await admin.overview();
      expect(overview.allocation.overcommitted, isTrue);
      expect(overview.members.map((m) => m.quota), contains(60 * gibibyte));

      await admin.setMargin(0);
      expect((await admin.allocation()).margin, 0);
    });

    test('files without an account are not promised again', () async {
      await create('kid', quota: 40 * gibibyte);
      server.putFile('/users/kid/a.bin', List.filled(1000, 0));
      await admin.deleteMember(
        (await backend.listUsers()).firstWhere((u) => u.username == 'kid'),
        actingPassword: FakeFileBrowser.adminPassword,
      );
      final after = await admin.allocation();
      expect(after.leftover, 1000);
      expect(after.assignable, 68 * gibibyte - 1000);
      await expectLater(
        create('teen', quota: 68 * gibibyte),
        throwsA(isA<OverAllocation>()),
      );
      // The account that takes the folder back does not pay for it twice.
      await admin.createMember(
        username: 'kid',
        password: _password,
        actingPassword: FakeFileBrowser.adminPassword,
        quota: 68 * gibibyte,
        useExistingFolder: true,
      );
      expect((await admin.allocation()).leftover, 0);
    });

    test('a new member must replace the provisional password', () async {
      await create('kid');
      final kid = server.client('kid', _password);
      addTearDown(kid.close);
      Future<bool> mustChange(CloudBackend b) async =>
          (await MemberFile.read(b, '/users/kid')).mustChangePassword;
      expect(await mustChange(kid), isTrue);
      // Publishing something else keeps the flag.
      await admin.publishAll(parity: DateTime.utc(2026));
      expect(await mustChange(kid), isTrue);

      String? remembered;
      await changeOwnPassword(
        kid,
        current: _password,
        next: 'my-own-password-1',
        home: '/users/kid',
        remember: (p) async => remembered = p,
      );
      expect(remembered, 'my-own-password-1');
      expect(server.userNamed('kid')!.password, 'my-own-password-1');
      expect(await mustChange(kid), isFalse);

      // A reset by the administrator is provisional again, and unlocks.
      server.userNamed('kid')!.lockPassword = true;
      final user = (await backend.listUsers()).firstWhere((u) => u.username == 'kid');
      await admin.setPassword(
        user,
        password: 'reset-password-123',
        actingPassword: FakeFileBrowser.adminPassword,
      );
      expect(server.userNamed('kid')!.lockPassword, isFalse);
      final again = server.client('kid', 'reset-password-123');
      addTearDown(again.close);
      expect(await mustChange(again), isTrue);
    });

    test('a wrong current password changes nothing', () async {
      await create('kid');
      final kid = server.client('kid', _password);
      addTearDown(kid.close);
      var remembered = false;
      await expectLater(
        changeOwnPassword(
          kid,
          current: 'not-the-password',
          next: 'my-own-password-1',
          home: '/users/kid',
          remember: (_) async => remembered = true,
        ),
        throwsA(isA<CloudException>()),
      );
      expect(remembered, isFalse);
      expect(server.userNamed('kid')!.password, _password);
    });
  });

  group('App Lock per account', () {
    final alice = AppLockService.accountId('http://example.test', 'alice');
    final bob = AppLockService.accountId('http://example.test', 'bob');
    late SharedPreferences prefs;

    ProviderContainer container() {
      final c = ProviderContainer(
        retry: (_, _) => null,
        overrides: [sharedPreferencesProvider.overrideWithValue(prefs)],
      );
      addTearDown(c.dispose);
      return c;
    }

    setUp(() async {
      TestWidgetsFlutterBinding.ensureInitialized();
      SharedPreferences.setMockInitialValues({});
      FlutterSecureStorage.setMockInitialValues({});
      prefs = await SharedPreferences.getInstance();
    });

    test('the identifier depends on the server and the user', () {
      expect(alice, isNot(bob));
      expect(AppLockService.accountId('http://example.test/', 'alice'), alice);
      expect(
        AppLockService.accountId('http://other.test', 'alice'),
        isNot(alice),
      );
      expect(alice, isNot(contains('alice')));
    });

    test('each account has its own PIN', () async {
      var app = container();
      AppLockNotifier lock() => app.read(appLockProvider.notifier);
      AppLockState state() => app.read(appLockProvider);

      await lock().signedInAs(alice);
      expect(state().offerSetup, isTrue);
      await lock().enable(LockType.pin, '1111');

      // Bob signs in on the same device: no lock yet, one is offered.
      await lock().signedInAs(bob);
      expect(state().enabled, isFalse);
      expect(state().offerSetup, isTrue);
      await lock().enable(LockType.pin, '2222');

      // Back to Alice: her PIN is asked at once, Bob's does not open.
      await lock().signedInAs(alice);
      expect(state().locked, isTrue);
      expect(await lock().unlock('2222'), UnlockResult.wrong);
      expect(await lock().unlock('1111'), UnlockResult.success);

      // At the next launch the lock of the last account is asked.
      app = container();
      expect(state().locked, isTrue);
      expect(await lock().unlock('2222'), UnlockResult.wrong);
      expect(await lock().unlock('1111'), UnlockResult.success);
    });

    test('refusing a PIN is remembered for that account only', () async {
      final app = container();
      final lock = app.read(appLockProvider.notifier);
      await lock.signedInAs(alice);
      await lock.declineSetup();
      await lock.signedInAs(bob);
      expect(app.read(appLockProvider).offerSetup, isTrue);
      await lock.signedInAs(alice);
      expect(app.read(appLockProvider).offerSetup, isFalse);
      expect(app.read(appLockProvider).enabled, isFalse);
    });

    test('switching accounts never opens a locked app', () async {
      var app = container();
      await app.read(appLockProvider.notifier).signedInAs(alice);
      await app.read(appLockProvider.notifier).enable(LockType.pin, '1111');
      app = container();
      await app.read(appLockProvider.notifier).signedInAs(bob);
      expect(app.read(appLockProvider).locked, isTrue);
      expect(app.read(appLockProvider).account, alice);
    });

    test('the old single PIN goes to the account that signs in', () async {
      await AppLockService(
        container().read(secureStoreProvider),
      ).setCredential(null, LockType.pin, '3333');
      await prefs.setBool('applock.enabled', true);
      await prefs.setString('applock.type', 'pin');
      var app = container();
      expect(app.read(appLockProvider).locked, isTrue);
      await app.read(appLockProvider.notifier).signedInAs(alice);
      expect(app.read(appLockProvider).locked, isTrue);
      app = container();
      expect(app.read(appLockProvider).account, alice);
      expect(
        await app.read(appLockProvider.notifier).unlock('3333'),
        UnlockResult.success,
      );
      expect(prefs.getBool('applock.enabled'), isNull);
    });

    test('removing the account removes its PIN', () async {
      final app = container();
      final lock = app.read(appLockProvider.notifier);
      await lock.signedInAs(alice);
      await lock.enable(LockType.pin, '1111');
      await lock.forgetAccount();
      await lock.signedInAs(alice);
      expect(app.read(appLockProvider).enabled, isFalse);
      expect(
        await AppLockService(app.read(secureStoreProvider)).isConfigured(alice),
        isFalse,
      );
    });
  });
}
