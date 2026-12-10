import 'package:celeau_cloud/providers/cloud_providers.dart';
import 'package:celeau_cloud/providers/core_providers.dart';
import 'package:celeau_cloud/providers/session_provider.dart';
import 'package:celeau_cloud/services/family/family_admin.dart';
import 'package:celeau_cloud/services/family/session.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fakes/fake_filebrowser.dart';

const _password = 'example-password';

/// The account signed in, without the stored credentials.
class _SignedIn extends SessionNotifier {
  _SignedIn(this.start);

  final CloudSession start;

  @override
  SessionState build() => SessionState(session: start);
}

void main() {
  late FakeFileBrowser fake;

  setUp(() async {
    FlutterSecureStorage.setMockInitialValues({});
    fake = await FakeFileBrowser.start();
  });

  tearDown(() => fake.close());

  test('a new member may share, and the session follows the server', () async {
    final owner = fake.adminClient();
    addTearDown(owner.close);
    final admin = FamilyAdmin(
      backend: owner,
      adminName: FakeFileBrowser.adminName,
      signInAs: fake.client,
    );
    await admin.createMember(
      username: 'kid',
      password: _password,
      actingPassword: FakeFileBrowser.adminPassword,
    );
    expect(fake.userNamed('kid')!.perm['share'], isTrue);
    expect(fake.userNamed('kid')!.perm['download'], isTrue);

    final kid = fake.client('kid', _password);
    addTearDown(kid.close);
    final start = await CloudSession.resolve(kid, 'kid');
    expect(start.canShare, isTrue);

    final app = ProviderContainer(
      retry: (_, _) => null,
      overrides: [
        cloudBackendProvider.overrideWithValue(kid),
        sessionProvider.overrideWith(() => _SignedIn(start)),
      ],
    );
    addTearDown(app.dispose);
    CloudSession now() => app.read(sessionProvider).session!;
    final notifier = app.read(sessionProvider.notifier);

    // Nothing changed: the very same session, so nothing is rebuilt.
    await notifier.refreshPermissions();
    expect(identical(now(), start), isTrue);

    // The administrator takes the right away while the app is open.
    fake.userNamed('kid')!.perm['share'] = false;
    await notifier.refreshPermissions();
    expect(now().canShare, isFalse);
    expect(now().home, '/users/kid');
    final cached = CloudSession.fromCache(
      await app.read(secureStoreProvider).read(SessionNotifier.cacheKey),
      start.server,
      'kid',
    );
    expect(cached!.canShare, isFalse);

    fake.userNamed('kid')!.perm['share'] = true;
    await notifier.refreshPermissions();
    expect(now().canShare, isTrue);

    // The server needs "download" too.
    fake.userNamed('kid')!.perm['download'] = false;
    await notifier.refreshPermissions();
    expect(now().canShare, isFalse);

    // No answer to be had: what is known stays.
    fake.users.removeWhere((_, u) => u.username == 'kid');
    await notifier.refreshPermissions();
    expect(now().canShare, isFalse);
  });
}
