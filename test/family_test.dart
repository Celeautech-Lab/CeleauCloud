import 'package:celeau_cloud/services/cloud/cloud_backend.dart';
import 'package:celeau_cloud/services/family/family_admin.dart';
import 'package:celeau_cloud/services/family/family_layout.dart';
import 'package:celeau_cloud/services/family/quota.dart';
import 'package:celeau_cloud/services/family/session.dart';
import 'package:celeau_cloud/services/health/health.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fakes/fake_filebrowser.dart';

const _password = 'member-password-1';

void main() {
  group('rules of the layout', () {
    test('user names are safe folder names', () {
      for (final ok in ['alex', 'a.b-c_9']) {
        expect(FamilyLayout.validateUsername(ok), isNull, reason: ok);
      }
      for (final bad in ['', 'a', '.a', 'a.', 'a..b', 'a/b', 'a b', '..']) {
        expect(FamilyLayout.validateUsername(bad), isNotNull, reason: bad);
      }
    });

    test('nobody browses the folder of someone else', () {
      expect(FamilyLayout.isVisible('/users/me/a', 'me'), isTrue);
      expect(FamilyLayout.isVisible('/Family', 'me'), isTrue);
      expect(FamilyLayout.isVisible('/users', 'me'), isFalse);
      expect(FamilyLayout.isVisible('/users/other/a', 'me'), isFalse);
      expect(FamilyLayout.isVisible('/users/me-too', 'me'), isFalse);
      expect(FamilyLayout.isVisible('/users/me/.trash', 'me'), isFalse);
      expect(FamilyLayout.isVisible('/users/me/.celeau/member.json', 'me'), isFalse);
      expect(FamilyLayout.isVisible('/.celeau-admin', 'me'), isFalse);
    });

    test('isolation is judged from the server settings', () {
      CloudUser user({String scope = '/', List<CloudRule>? rules}) => CloudUser(
        id: 2,
        username: 'kid',
        permissions: CloudPermissions.member,
        scope: scope,
        rules: rules ?? FamilyLayout.memberRules('kid'),
      );
      expect(isolationOf(user()), Isolation.isolated);
      expect(isolationOf(user(rules: [])), Isolation.exposed);
      expect(
        isolationOf(
          user(rules: [...FamilyLayout.memberRules('kid'), const CloudRule.allow('/users')]),
        ),
        Isolation.exposed,
      );
      expect(isolationOf(user(scope: '/photos', rules: [])), Isolation.restricted);
      expect(isolationOf(user(scope: '/users', rules: [])), Isolation.exposed);
      expect(isolationOf(user(scope: '/users/other', rules: [])), Isolation.exposed);
    });
  });

  group('quotas', () {
    test('parses GB and TB', () {
      expect(parseQuota('', terabytes: false), isNull);
      expect(parseQuota('1,5', terabytes: false), (1.5 * gibibyte).round());
      expect(parseQuota('2', terabytes: true), 2 * tebibyte);
      for (final bad in ['0', '-1', 'abc', 'NaN', 'Infinity']) {
        expect(() => parseQuota(bad, terabytes: false), throwsFormatException);
      }
    });

    test('blocks only what would exceed the limit', () {
      ensureFits(area: 'x', limit: 10, used: 4, needed: 6);
      ensureFits(area: 'x', limit: null, used: 4, needed: 1 << 40);
      expect(
        () => ensureFits(area: 'x', limit: 10, used: 4, needed: 7),
        throwsA(isA<QuotaExceeded>()),
      );
    });
  });

  group('with a server', () {
    late FakeFileBrowser server;
    late CloudBackend backend;
    late FamilyAdmin admin;

    setUp(() async {
      server = await FakeFileBrowser.start();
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

    Future<CloudSession> sessionOf(String name) async {
      final client = server.client(name, _password);
      addTearDown(client.close);
      return CloudSession.resolve(client, name);
    }

    test('a member only reaches their folder and Family', () async {
      await create('kid');
      await create('other');
      server.putFile('/users/other/secret.txt', 's');
      final client = server.client('kid', _password);
      addTearDown(client.close);
      for (final path in ['/', '/users', '/users/other', '/.celeau-admin']) {
        await expectLater(client.list(path), throwsA(isA<CloudException>()));
      }
      await expectLater(
        client.readBytes('/users/other/secret.txt'),
        throwsA(isA<CloudException>()),
      );
      await expectLater(
        client.moveTo('/users/other/secret.txt', '/users/kid/stolen.txt'),
        throwsA(isA<CloudException>()),
      );
      await client.list('/users/kid');
      await client.list('/Family');
    });

    test('the role comes from the server', () async {
      await create('kid');
      final member = await sessionOf('kid');
      expect(member.role, CloudRole.standard);
      expect(member.home, '/users/kid');
      expect(member.shared, '/Family');
      expect(member.views.map((v) => v.root), ['/users/kid', '/Family']);
      expect(member.canBrowse('/'), isFalse);
      expect(member.canBrowse('/users/other'), isFalse);
      final owner = await CloudSession.resolve(backend, FakeFileBrowser.adminName);
      expect(owner.role, CloudRole.admin);
      expect(owner.views.map((v) => v.label), ['My files', 'Family']);
      // No view of the whole server, for anyone.
      expect(owner.canBrowse('/'), isFalse);
      expect(owner.canBrowse('/users/kid'), isFalse);
    });

    test('a cached role is bound to its server and account', () async {
      final owner = await CloudSession.resolve(backend, FakeFileBrowser.adminName);
      final raw = '{"server":"${owner.server}","username":"x","role":"admin"}';
      expect(CloudSession.fromCache(raw, owner.server, 'x')!.isAdmin, isTrue);
      expect(CloudSession.fromCache(raw, owner.server, 'y'), isNull);
      expect(CloudSession.fromCache(raw, 'http://127.0.0.1:1', 'x'), isNull);
      expect(CloudSession.fromCache('{', owner.server, 'x'), isNull);
    });

    test('an account without any folder is not signed in', () async {
      server.addUser('lost', _password, rules: [
        {'path': '/', 'allow': false, 'regex': false},
      ]);
      await expectLater(sessionOf('lost'), throwsA(isA<CloudException>()));
    });

    test('quotas are stored on the server and enforced', () async {
      await create('kid', quota: 100);
      server.putFile('/users/kid/old.bin', List.filled(60, 0));
      server.putFile('/users/kid/.trash/x/gone.bin', List.filled(20, 0));
      final client = server.client('kid', _password);
      addTearDown(client.close);
      final guard = QuotaGuard(client, await sessionOf('kid'));
      await expectLater(
        guard.checkRoom('/users/kid/sub', 21),
        throwsA(isA<QuotaExceeded>()),
      );
      await guard.checkRoom('/users/kid', 20);
      // The accepted bytes are counted for the next file of the batch.
      server.putFile('/users/kid/new.bin', List.filled(20, 0));
      await expectLater(
        guard.checkRoom('/users/kid', 1),
        throwsA(isA<QuotaExceeded>()),
      );
      await guard.checkRoom('/Family', 1000);
      await admin.setFamilyQuota(10);
      await expectLater(
        guard.checkRoom('/Family', 11),
        throwsA(isA<QuotaExceeded>()),
      );
    });

    test('a damaged quota file blocks uploads', () async {
      await create('kid', quota: 100);
      server.putFile('/users/kid/.celeau/member.json', 'not json');
      final client = server.client('kid', _password);
      addTearDown(client.close);
      final guard = QuotaGuard(client, await sessionOf('kid'));
      await expectLater(
        guard.checkRoom('/users/kid', 1),
        throwsA(isA<CloudException>()),
      );
    });

    test('the overview only reports totals', () async {
      await create('kid', quota: 5000);
      server.putFile('/users/kid/a', 'abc');
      server.putFile('/Family/b', 'ab');
      final overview = await admin.overview();
      final kid = overview.members.firstWhere((m) => m.user.username == 'kid');
      expect(kid.used, greaterThanOrEqualTo(3));
      expect(kid.quota, 5000);
      expect(kid.isolation, Isolation.isolated);
      expect(overview.sharedUsed, 2);
    });

    test('an existing folder is not silently given away', () async {
      server.putFile('/users/kid/old.txt', 'private');
      await expectLater(create('kid'), throwsA(isA<FolderNotEmpty>()));
      expect(server.userNamed('kid'), isNull);
    });

    test('names differing only by capitals are refused', () async {
      await create('kid');
      await expectLater(create('Kid'), throwsA(isA<CloudException>()));
    });

    test('an account that is not isolated is removed again', () async {
      final leaky = FamilyAdmin(
        backend: backend,
        adminName: FakeFileBrowser.adminName,
        // The probe sees everything, as if the rules had not been applied.
        signInAs: (_, _) => server.adminClient(),
      );
      await expectLater(
        leaky.createMember(
          username: 'kid',
          password: _password,
          actingPassword: FakeFileBrowser.adminPassword,
        ),
        throwsA(isA<CloudException>()),
      );
      expect(server.userNamed('kid'), isNull);
    });

    test('deleting an account keeps its files and protects admins', () async {
      await create('kid', quota: 10);
      server.putFile('/users/kid/a.txt', 'a');
      final users = await backend.listUsers();
      await expectLater(
        admin.deleteMember(users.first, actingPassword: FakeFileBrowser.adminPassword),
        throwsA(isA<CloudException>()),
      );
      await admin.deleteMember(
        users.firstWhere((u) => u.username == 'kid'),
        actingPassword: FakeFileBrowser.adminPassword,
      );
      expect(server.userNamed('kid'), isNull);
      expect(server.exists('/users/kid/a.txt'), isTrue);
    });

    Future<CloudUser> account(String name) async =>
        (await backend.listUsers()).firstWhere((u) => u.username == name);

    Future<void> deleteWithFiles(CloudUser user) => admin.deleteMember(
      user,
      actingPassword: FakeFileBrowser.adminPassword,
      deleteFiles: true,
    );

    test('the files go with the account when asked, and only those', () async {
      for (final name in ['bob', 'bobby']) {
        await create(name, quota: 1000);
        server.putFile('/users/$name/a.txt', 'a');
      }
      server.putFile('/users/bob/.trash/x/b.txt', 'b');
      server.putFile('/users/bob/.versions/a.txt/1', 'c');
      server.putFile('/Family/from-bob.txt', 'd');
      await deleteWithFiles(await account('bob'));
      expect(server.userNamed('bob'), isNull);
      expect(server.exists('/users/bob'), isFalse);
      expect(server.filesUnder('/users/bob'), isEmpty);
      expect(server.exists('/users/bobby/a.txt'), isTrue);
      expect(server.exists('/Family/from-bob.txt'), isTrue);
      expect((await admin.readBook()).users.keys, ['bobby']);
      expect((await admin.overview()).leftovers, isEmpty);
    });

    test('a folder that is already gone is not an error', () async {
      await create('kid');
      final kid = await account('kid');
      await backend.delete('/users/kid');
      await deleteWithFiles(kid);
      expect(server.userNamed('kid'), isNull);
    });

    test('files used by another account block everything', () async {
      await create('kid');
      server.putFile('/users/kid/sub/a.txt', 'a');
      final kid = await account('kid');

      final scoped = server.addUser('scoped', _password, scope: '/users/kid/sub');
      await expectLater(deleteWithFiles(kid), throwsA(isA<CloudException>()));
      server.users.remove(scoped.id);

      final ruled = server.addUser('ruled', _password, rules: [
        {'path': '/', 'allow': false, 'regex': false},
        {'path': '/users/kid', 'allow': true, 'regex': false},
      ]);
      await expectLater(deleteWithFiles(kid), throwsA(isA<CloudException>()));
      server.users.remove(ruled.id);

      final twin = server.addUser('KID', _password);
      await expectLater(deleteWithFiles(kid), throwsA(isA<CloudException>()));
      server.users.remove(twin.id);

      expect(server.userNamed('kid'), isNotNull, reason: 'nothing changed');
      expect(server.exists('/users/kid/sub/a.txt'), isTrue);
    });

    test('only a personal folder without an account can be deleted', () async {
      await create('kid');
      server.putFile('/users/kid/a.txt', 'a');
      server.putFile('/Family/b.txt', 'b');
      server.putFile('/users/${FakeFileBrowser.adminName}/c.txt', 'c');
      final before = server.nodes.length;
      for (final name in [
        '', '.', '..', '/', 'kid/', '../Family', 'kid/a.txt', '.celeau',
        'kid', 'Kid', FakeFileBrowser.adminName,
      ]) {
        await expectLater(
          admin.deleteLeftover(name),
          throwsA(isA<CloudException>()),
          reason: name,
        );
      }
      expect(server.nodes.length, before);
    });

    test('files that could not be deleted are listed, for another try', () async {
      await create('kid');
      server.putFile('/users/kid/a.txt', 'abc');
      final kid = await account('kid');
      server.refuseDeletes = true;
      await expectLater(deleteWithFiles(kid), throwsA(isA<FilesNotDeleted>()));
      expect(server.userNamed('kid'), isNull);

      server.refuseDeletes = false;
      final left = (await admin.overview()).leftovers.single;
      expect(left.name, 'kid');
      expect(left.used, 3);
      await admin.deleteLeftover('kid');
      expect(server.exists('/users/kid'), isFalse);
      expect((await admin.overview()).leftovers, isEmpty);
    });

    test('an exposed account can be isolated', () async {
      server.addUser('old', _password);
      final user = (await backend.listUsers()).last;
      expect(isolationOf(user), Isolation.exposed);
      await admin.isolate(user, actingPassword: FakeFileBrowser.adminPassword);
      await admin.verifyIsolation('old', _password);
    });
  });

  group('health', () {
    const healthy = '''
@@TEMP
48000
@@DF
Filesystem 1024-blocks Used Available Capacity Mounted on
/dev/sda1 100 50 50 50% /srv/data
@@SMART
DISK sda
SMART overall-health self-assessment test result: PASSED
194 Temperature_Celsius 0x0022 117 100 000 Old_age Always - 33 (Min/Max 20/45)
@@SNAPRAID
No error detected.
@@END
''';

    test('says nothing when all is well', () {
      expect(parseHealth(healthy), isEmpty);
    });

    test('reports heat, full disks, SMART and SnapRAID problems', () {
      final alerts = parseHealth('''
@@TEMP
81000
@@DF
Filesystem 1024-blocks Used Available Capacity Mounted on
/dev/sda1 100 95 5 95% /srv/data disk
@@SMART
DISK sdb
SMART overall-health self-assessment test result: FAILED!
  5 Reallocated_Sector_Ct 0x0033 100 100 036 Pre-fail Always - 8
194 Temperature_Celsius 0x0022 117 100 000 Old_age Always - 55
@@SNAPRAID
DANGER! In the array there are 3 errors!
@@END
''');
      final text = alerts.map((a) => a.message).join('\n');
      expect(text, contains('CPU temperature is 81'));
      expect(text, contains('/srv/data disk is 95% full'));
      expect(text, contains('sdb fails its SMART test'));
      expect(text, contains('Reallocated Sector Ct = 8'));
      expect(text, contains('sdb is at 55'));
      expect(text, contains('SnapRAID reports errors'));
    });

    test('an unfinished check is not "healthy"', () {
      expect(parseHealth('@@TEMP\n'), isNotEmpty);
    });
  });
}
