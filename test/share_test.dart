import 'package:celeau_cloud/services/cloud/cloud_backend.dart';
import 'package:celeau_cloud/services/family/family_admin.dart';
import 'package:celeau_cloud/services/family/family_layout.dart';
import 'package:celeau_cloud/services/family/session.dart';
import 'package:celeau_cloud/services/family/share_rules.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fakes/fake_filebrowser.dart';

const _password = 'example-password';

const _kid = CloudSession(
  server: 'http://127.0.0.1:1',
  username: 'kid',
  role: CloudRole.standard,
  home: '/users/kid',
  shared: '/Family',
);

void main() {
  test('whole top folders cannot be shared', () {
    for (final path in ['/', '/users', '/users/kid', '/users/teen/x', '/users/kid/.trash/a']) {
      expect(shareProblem(_kid, path), isNotNull, reason: path);
    }
    for (final path in ['/users/kid/a.txt', '/Family', '/Family/trip']) {
      expect(shareProblem(_kid, path), isNull, reason: path);
    }
  });

  group('against the server', () {
    late FakeFileBrowser fake;
    late CloudBackend admin;
    late CloudBackend kid;
    late CloudBackend teen;

    setUp(() async {
      fake = await FakeFileBrowser.start();
      for (final name in ['kid', 'teen']) {
        fake.addUser(
          name,
          _password,
          perm: {...FakeUser.memberPerm, 'share': true},
          rules: [
            for (final r in FamilyLayout.memberRules(name)) r.toJson(),
          ],
        );
      }
      fake.putFile('/Family/trip/a b.txt', 'x');
      fake.putFile('/users/kid/note.txt', 'x');
      admin = fake.adminClient();
      kid = fake.client('kid', _password);
      teen = fake.client('teen', _password);
    });

    tearDown(() async {
      admin.close();
      kid.close();
      teen.close();
      await fake.close();
    });

    test('permanent, timed and protected links', () async {
      var share = await kid.createShare('/Family/trip/a b.txt');
      expect(fake.lastShareBody, {'password': '', 'expires': '', 'unit': 'hours'});
      expect(share.path, '/Family/trip/a b.txt');
      expect(share.expires, isNull);
      expect(share.hasPassword, isFalse);
      expect(kid.shareUrl(share).path, '/share/${share.hash}');

      share = await kid.createShare(
        '/users/kid/note.txt',
        lifetime: const Duration(days: 7),
        password: 'secret',
      );
      expect(fake.lastShareBody, {'password': 'secret', 'expires': '7', 'unit': 'days'});
      expect(share.hasPassword, isTrue);
      expect(share.expires, isNotNull);

      await kid.createShare('/users/kid/note.txt', lifetime: const Duration(hours: 1));
      expect(fake.lastShareBody!['expires'], '1');
      expect(fake.lastShareBody!['unit'], 'hours');
    });

    test('a member only sees and revokes their own links', () async {
      final share = await kid.createShare('/users/kid/note.txt');
      expect(await teen.listShares(), isEmpty);
      await expectLater(
        teen.deleteShare(share.hash),
        throwsA(isA<CloudException>().having((e) => e.isForbidden, '403', isTrue)),
      );
      expect(await kid.listShares(), hasLength(1));
      expect(await admin.listShares(), hasLength(1));
      await kid.deleteShare(share.hash);
      expect(await admin.listShares(), isEmpty);
    });

    test('links go with what is renamed or deleted, and below', () async {
      await kid.createShare('/Family/trip/a b.txt');
      await teen.createShare('/Family/trip');
      final kept = await kid.createShare('/users/kid/note.txt');
      // A member only removes their own.
      expect(await revokeSharesUnder(kid, ['/Family/trip']), 1);
      // An administrator removes the others'.
      expect(await revokeSharesUnder(admin, ['/Family/trip']), 1);
      expect([for (final s in await admin.listShares()) s.hash], [kept.hash]);
      expect(await revokeSharesUnder(admin, ['/Family/tri']), 0);
    });

    test('an account without the right is told so, and has nothing to remove', () async {
      fake.userNamed('kid')!.perm = {...FakeUser.memberPerm};
      await expectLater(
        kid.createShare('/users/kid/note.txt'),
        throwsA(isA<CloudException>().having((e) => e.isForbidden, '403', isTrue)),
      );
      expect(await revokeSharesUnder(kid, ['/users/kid/note.txt']), 0);

      // The administrator allows it again.
      final family = FamilyAdmin(
        backend: admin,
        adminName: FakeFileBrowser.adminName,
        signInAs: fake.client,
      );
      final user = (await admin.listUsers()).firstWhere((u) => u.username == 'kid');
      expect(user.permissions.canShare, isFalse);
      await family.setSharing(
        user,
        allowed: true,
        actingPassword: FakeFileBrowser.adminPassword,
      );
      expect(fake.userNamed('kid')!.perm['share'], isTrue);
      expect(fake.userNamed('kid')!.rules, hasLength(3));
      await kid.createShare('/users/kid/note.txt');

      // Deleting the account removes its links.
      await family.deleteMember(user, actingPassword: FakeFileBrowser.adminPassword);
      expect(fake.shares, isEmpty);
    });
  });
}
