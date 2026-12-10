import 'package:celeau_cloud/services/cloud/cloud_backend.dart';
import 'package:celeau_cloud/services/family/family_layout.dart';
import 'package:celeau_cloud/services/versions/version_service.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fakes/fake_filebrowser.dart';

void main() {
  late FakeFileBrowser server;
  late CloudBackend backend;
  late VersionService versions;
  const home = '/users/me';
  var clock = DateTime.utc(2030, 1, 1, 12);

  VersionService service({int max = 5, int days = 30}) =>
      VersionService(backend, home, maxVersions: max, keepDays: days);

  setUp(() async {
    server = await FakeFileBrowser.start();
    backend = server.adminClient();
    server.mkdirs(home);
    clock = DateTime.utc(2030, 1, 1, 12);
    server.now = () => clock;
    versions = service();
  });

  tearDown(() async {
    backend.close();
    await server.close();
  });

  /// Replaces [path] with [text], the way the app does: the new content is
  /// uploaded next to it, then put in place.
  Future<void> replaceWith(String path, String text, {String device = 'Windows'}) async {
    final temp = '$home/new-content.tmp';
    server.putFile(temp, text);
    await versions.replace(path, temp, device: device);
    clock = clock.add(const Duration(minutes: 1));
  }

  test('a replacement keeps the old content as a version', () async {
    server.putFile('$home/docs/a.txt', 'one');
    await replaceWith('$home/docs/a.txt', 'two');
    expect(server.readText('$home/docs/a.txt'), 'two');
    final list = await versions.list('$home/docs/a.txt');
    expect(list, hasLength(1));
    expect(server.readText(list.single.path), 'one');
    expect(list.single.name, endsWith('_a.txt'));
    expect(list.single.device, 'Windows');
    expect(list.single.replacedAt!.difference(DateTime.utc(2030, 1, 1, 12)).abs(), lessThan(const Duration(seconds: 5)));
    expect(list.single.size, 3);
    expect(server.exists('$home/new-content.tmp'), isFalse);
    expect(server.exists('$home/.versions/docs/a.txt/${list.single.name}.json'), isTrue);
  });

  test('newest first, and at most five are kept', () async {
    server.putFile('$home/a.txt', 'v0');
    for (var i = 1; i <= 7; i++) {
      await replaceWith('$home/a.txt', 'v$i');
    }
    final list = await versions.list('$home/a.txt');
    expect(list, hasLength(5));
    expect(server.readText(list.first.path), 'v6');
    expect(server.readText(list.last.path), 'v2');
    expect(server.readText('$home/a.txt'), 'v7');
  });

  test('two replacements in the same second are both kept', () async {
    server.putFile('$home/a.txt', 'v0');
    for (final t in ['v1', 'v2']) {
      server.putFile('$home/x.tmp', t);
      await versions.replace('$home/a.txt', '$home/x.tmp');
    }
    expect(await versions.list('$home/a.txt'), hasLength(2));
  });

  test('versions older than the limit are removed', () async {
    server.putFile('$home/a.txt', 'v0');
    await replaceWith('$home/a.txt', 'v1');
    clock = clock.add(const Duration(days: 31));
    expect(await versions.prune('$home/a.txt'), 1);
    expect(await versions.list('$home/a.txt'), isEmpty);
    expect(server.exists('$home/a.txt'), isTrue);
  });

  test('the whole history is purged with the trash', () async {
    server.putFile('$home/a/b.txt', 'v0');
    server.putFile('$home/c.txt', 'v0');
    await replaceWith('$home/a/b.txt', 'v1');
    await replaceWith('$home/c.txt', 'v1');
    clock = clock.add(const Duration(days: 40));
    await replaceWith('$home/c.txt', 'v2');
    // c.txt was already pruned by its own replacement.
    expect(await versions.purgeAll(), 1);
    expect(await versions.list('$home/a/b.txt'), isEmpty);
    expect((await versions.list('$home/c.txt')).map((v) => v.name), hasLength(1));
  });

  test('restoring keeps the current content as a version', () async {
    server.putFile('$home/a.txt', 'one');
    await replaceWith('$home/a.txt', 'two');
    final old = (await versions.list('$home/a.txt')).single;
    await versions.restore(old);
    expect(server.readText('$home/a.txt'), 'one');
    final list = await versions.list('$home/a.txt');
    expect(list, hasLength(1));
    expect(server.readText(list.single.path), 'two');
  });

  test('restoring a file that was deleted recreates it', () async {
    server.putFile('$home/d/a.txt', 'one');
    await replaceWith('$home/d/a.txt', 'two');
    final old = (await versions.list('$home/d/a.txt')).single;
    await backend.delete('$home/d');
    await versions.restore(old);
    expect(server.readText('$home/d/a.txt'), 'one');
  });

  test('a replacement that fails puts the old content back', () async {
    server.putFile('$home/a.txt', 'one');
    await expectLater(
      versions.replace('$home/a.txt', '$home/missing.tmp'),
      throwsA(isA<CloudException>()),
    );
    expect(server.readText('$home/a.txt'), 'one');
    expect(await versions.list('$home/a.txt'), isEmpty);
  });

  test('a file named like a description is still a version', () async {
    server.putFile('$home/a.json', 'one');
    await replaceWith('$home/a.json', 'two');
    final list = await versions.list('$home/a.json');
    expect(list, hasLength(1));
    expect(list.single.name, endsWith('_a.json'));
  });

  test('only files of the home, never the history itself', () async {
    expect(() => versions.folderOf('/Family/a.txt'), throwsA(isA<CloudException>()));
    expect(() => versions.folderOf('/users/other/a.txt'), throwsA(isA<CloudException>()));
    expect(
      () => versions.folderOf('$home/.versions/a/x'),
      throwsA(isA<CloudException>()),
    );
    expect(FamilyLayout.isAppPath('$home/.versions/a'), isTrue);
    expect(FamilyLayout.isVisible('$home/.versions/a', 'me'), isFalse);
  });

  test('the history counts toward the quota', () async {
    // The quota is the size of everything in the home but the app's own data
    // (.celeau): the history is not in it.
    server.putFile('$home/a.txt', 'one');
    await replaceWith('$home/a.txt', 'twotwo');
    final all = await backend.listRecursive(home);
    final bytes = all
        .where((i) => !i.isDir && !i.path.contains('/.celeau/') && !i.path.endsWith('.json'))
        .fold<int>(0, (s, i) => s + (i.size ?? 0));
    expect(bytes, 'two'.length + 'twotwo'.length);
  });
}
