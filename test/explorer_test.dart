import 'dart:io';

import 'package:celeau_cloud/services/cloud/cloud_backend.dart';
import 'package:celeau_cloud/services/cloud/explorer.dart';
import 'package:celeau_cloud/services/parity/parity.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fakes/fake_filebrowser.dart';

FbItem _file(String path, {int? size, DateTime? modified}) => FbItem(
  path: path,
  name: fbPath.basename(path),
  isDir: false,
  size: size,
  modified: modified,
);

FbItem _dir(String path) =>
    FbItem(path: path, name: fbPath.basename(path), isDir: true);

void main() {
  test('sort: folders first, then the chosen column', () {
    final items = [
      _file('/b.txt', size: 1, modified: DateTime.utc(2026, 3)),
      _file('/A.zip', size: 30, modified: DateTime.utc(2026, 1)),
      _dir('/zoo'),
      _file('/c.pdf', size: 2, modified: DateTime.utc(2026, 2)),
    ];
    List<String> names(CloudSort sort, {bool ascending = true}) => [
      for (final i in sortItems(items, sort, ascending: ascending)) i.name,
    ];
    expect(names(CloudSort.name), ['zoo', 'A.zip', 'b.txt', 'c.pdf']);
    expect(names(CloudSort.name, ascending: false), ['zoo', 'c.pdf', 'b.txt', 'A.zip']);
    expect(names(CloudSort.date), ['zoo', 'A.zip', 'c.pdf', 'b.txt']);
    expect(names(CloudSort.size, ascending: false), ['zoo', 'A.zip', 'c.pdf', 'b.txt']);
    expect(names(CloudSort.type), ['zoo', 'c.pdf', 'b.txt', 'A.zip']);
  });

  test('selection: toggle, Shift range, all, retain', () {
    final visible = [for (final n in 'abcde'.split('')) _file('/$n')];
    final selection = ItemSelection()..toggle(visible[1]);
    selection.range(visible, visible[3]);
    expect(selection.toList.map((i) => i.name), ['b', 'c', 'd']);
    // The range restarts from the same anchor.
    selection.range(visible, visible[0]);
    expect(selection.toList.map((i) => i.name), ['a', 'b']);
    selection.toggle(visible[0]);
    expect(selection.toList.map((i) => i.name), ['b']);
    selection.selectAll(visible);
    expect(selection.length, 5);
    selection.retain(visible.take(2));
    expect(selection.length, 2);
    selection.clear();
    selection.range(visible, visible[2]); // no anchor: a plain toggle
    expect(selection.toList.map((i) => i.name), ['c']);
  });

  test('archives are asked from the closest common folder', () {
    final one = archiveRequest([_file('/a/b/x'), _dir('/a/b/y')]);
    expect(one.folder, '/a/b');
    expect(one.names, ['x', 'y']);
    final spread = archiveRequest([_file('/a/b/x'), _file('/a/c/y')]);
    expect(spread.folder, '/a');
    expect(spread.names, ['b/x', 'c/y']);
    expect(archiveName([_dir('/a/photos')]), 'photos.zip');
    expect(archiveName([_file('/x'), _file('/y')]), 'CeleauCloud (2 items).zip');
    expect(needsArchive([_file('/x')]), isFalse);
    expect(needsArchive([_dir('/x')]), isTrue);
  });

  test('programs are never opened straight from the cloud', () {
    for (final name in ['setup.EXE', 'a.pdf.bat', 'run.sh', 'x.apk', 'y.exe. ']) {
      expect(isRiskyToOpen(name), isTrue, reason: name);
    }
    for (final name in ['report.pdf', 'photo.jpg', 'sheet.xlsx', 'exe', 'a.zip']) {
      expect(isRiskyToOpen(name), isFalse, reason: name);
    }
  });

  test('a recent file without any recorded sync is not protected yet', () {
    final now = DateTime.utc(2026, 5, 10, 12);
    final recent = _file('/a', modified: now.subtract(const Duration(hours: 1)));
    final old = _file('/b', modified: DateTime.utc(2026, 1));
    expect(protectionOf(recent, null, now: now), Protection.pending);
    expect(protectionOf(old, null, now: now), Protection.unknown);
    expect(protectionOf(old, DateTime.utc(2026, 2), now: now), Protection.protected);
    expect(protectionOf(recent, DateTime.utc(2026, 2), now: now), Protection.pending);
    expect(
      Protection.pending.label,
      'Not protected yet (waiting for the next sync)',
    );
  });

  group('archive download', () {
    late FakeFileBrowser server;
    late CloudBackend admin;
    late Directory temp;

    setUp(() async {
      server = await FakeFileBrowser.start();
      admin = server.adminClient();
      temp = await Directory.systemTemp.createTemp('celeau-zip');
      server.putFile('/docs/a, b+c%.txt', 'x');
    });

    tearDown(() async {
      admin.close();
      await server.close();
      await temp.delete(recursive: true);
    });

    test('names survive the double decoding of the server', () async {
      final target = File('${temp.path}/out.zip');
      const names = ['a, b+c%.txt', 'sub dir/é & ?.pdf'];
      await admin.downloadArchive(
        folder: '/docs',
        names: names,
        target: target,
        onProgress: (_) {},
        cancel: CancelToken(),
      );
      expect(server.archiveRequests.single.$1, '/docs');
      expect(server.archiveRequests.single.$2, names);
      expect(hasZipEnd(await target.readAsBytes()), isTrue);
    });

    test('a cut archive has no end record', () async {
      server.cutArchives = true;
      final target = File('${temp.path}/out.zip');
      await admin.downloadArchive(
        folder: '/docs',
        names: const [],
        target: target,
        onProgress: (_) {},
        cancel: CancelToken(),
      );
      expect(hasZipEnd(await target.readAsBytes()), isFalse);
    });
  });
}
