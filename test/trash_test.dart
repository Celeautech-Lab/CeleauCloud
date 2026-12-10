import 'package:celeau_cloud/services/cloud/cloud_backend.dart';
import 'package:celeau_cloud/services/family/family_admin.dart';
import 'package:celeau_cloud/services/family/quota.dart';
import 'package:celeau_cloud/services/parity/parity.dart';
import 'package:celeau_cloud/services/trash/trash_service.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fakes/fake_filebrowser.dart';

void main() {
  late FakeFileBrowser server;
  late CloudBackend backend;
  late TrashService trash;
  const home = '/users/me';

  setUp(() async {
    server = await FakeFileBrowser.start();
    backend = server.adminClient();
    server.mkdirs(home);
    trash = TrashService(backend, home);
  });

  tearDown(() async {
    backend.close();
    await server.close();
  });

  Future<FbItem> item(String path) => backend.stat(path);

  test('delete then restore puts the file back', () async {
    server.putFile('$home/a/b.txt', 'data');
    final entry = await trash.moveToTrash(await item('$home/a/b.txt'));
    expect(server.exists('$home/a/b.txt'), isFalse);
    expect(server.readText(entry.storedPath), 'data');
    final listed = (await trash.list()).single;
    expect(listed.originalPath, '$home/a/b.txt');
    expect(await trash.restore(listed), '$home/a/b.txt');
    expect(server.readText('$home/a/b.txt'), 'data');
    expect(await trash.list(), isEmpty);
  });

  test('restore never overwrites and recreates folders', () async {
    server.putFile('$home/a/b.txt', 'old');
    final entry = await trash.moveToTrash(await item('$home/a/b.txt'));
    server.putFile('$home/a/b.txt', 'new');
    final path = await trash.restore(entry);
    expect(path, isNot('$home/a/b.txt'));
    expect(server.readText(path), 'old');
    expect(server.readText('$home/a/b.txt'), 'new');

    final folder = await trash.moveToTrash(await item('$home/a'));
    expect(await trash.restore(folder), '$home/a');
    expect(server.readText('$home/a/b.txt'), 'new');
  });

  test('same names do not collide in the trash', () async {
    for (var i = 0; i < 2; i++) {
      server.putFile('$home/x.txt', '$i');
      await trash.moveToTrash(await item('$home/x.txt'));
    }
    expect(await trash.list(), hasLength(2));
  });

  test('refuses the trash itself and the home folder', () async {
    server.putFile('$home/.trash/keep', 'k');
    for (final path in [home, '$home/.trash', '/users']) {
      await expectLater(
        trash.moveToTrash(await item(path)),
        throwsA(isA<CloudException>()),
        reason: path,
      );
    }
    expect(server.exists('$home/.trash/keep'), isTrue);
  });

  test('permanent deletion stays inside the trash', () async {
    server.putFile('$home/precious.txt', 'p');
    await expectLater(
      trash.deleteForever(
        const TrashEntry(
          folder: home,
          name: 'precious.txt',
          originalPath: '$home/precious.txt',
          isDir: false,
        ),
      ),
      throwsA(isA<CloudException>()),
    );
    expect(server.exists('$home/precious.txt'), isTrue);
  });

  test('purges after 30 days by the server clock only', () async {
    var now = DateTime.utc(2030, 1, 1, 12);
    server.now = () => now;
    server.putFile('$home/old.txt', 'o');
    await trash.moveToTrash(await item('$home/old.txt'));
    now = DateTime.utc(2030, 1, 20, 12);
    server.putFile('$home/recent.txt', 'r');
    await trash.moveToTrash(await item('$home/recent.txt'));
    // Something without a description is never purged on its own.
    server.putFile('$home/.trash/20000101T000000_aa/manual.txt', 'm');

    now = DateTime.utc(2030, 2, 5, 12);
    expect(await trash.purge(), 1);
    expect((await trash.list()).map((e) => e.name).toSet(), {
      'recent.txt',
      'manual.txt',
    });
  });

  test('empties on request', () async {
    server.putFile('$home/a.txt', 'a');
    await trash.moveToTrash(await item('$home/a.txt'));
    await trash.empty();
    expect(await trash.list(), isEmpty);
    expect(server.filesUnder('$home/.trash'), isEmpty);
  });

  test('parity: nothing is claimed protected without proof', () {
    final sync = DateTime.utc(2030, 1, 1, 3);
    FbItem file(DateTime? m) =>
        FbItem(path: '/a', name: 'a', isDir: false, modified: m);
    final before = sync.subtract(const Duration(hours: 1));
    expect(protectionOf(file(before), sync), Protection.protected);
    expect(protectionOf(file(sync), sync), Protection.pending);
    expect(protectionOf(file(before), null), Protection.unknown);
    expect(protectionOf(file(null), sync), Protection.unknown);
  });

  test('parity: only a run reporting "sync OK" counts', () {
    const log = '''
=== 2030-01-01 03:00:00 start ===
sync OK
=== 2030-01-02 03:00:00 start ===
sync FAILED
=== 2030-01-03 03:00:00 start ===
''';
    expect(lastSuccessfulSyncStart(log), '2030-01-01 03:00:00');
    expect(lastSuccessfulSyncStart('sync OK\n'), isNull);
  });

  test('parity date reaches members and never goes back', () async {
    final admin = FamilyAdmin(
      backend: backend,
      adminName: FakeFileBrowser.adminName,
      signInAs: server.client,
    );
    await admin.createMember(
      username: 'kid',
      password: 'member-password-1',
      actingPassword: FakeFileBrowser.adminPassword,
      quota: 100,
    );
    final newer = DateTime.utc(2030, 1, 2);
    await admin.publishParity(newer, ownHome: '/');
    await admin.publishParity(DateTime.utc(2030, 1, 1), ownHome: '/');
    final kid = await MemberFile.read(backend, '/users/kid');
    expect(kid.lastParitySync, newer);
    expect(kid.quota, 100);
    expect((await MemberFile.read(backend, '/')).lastParitySync, newer);
  });
}
