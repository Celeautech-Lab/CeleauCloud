import 'dart:convert';
import 'dart:io';

import 'package:celeau_cloud/services/cloud/cloud_backend.dart';
import 'package:celeau_cloud/services/family/quota.dart';
import 'package:celeau_cloud/services/ssh/remote_command.dart';
import 'package:celeau_cloud/services/usb/usb_scanner.dart';
import 'package:celeau_cloud/services/usb/usb_scripts.dart';
import 'package:celeau_cloud/services/usb/usb_service.dart';
import 'package:flutter_test/flutter_test.dart';

Map<String, Object?> _disk(
  String name, {
  String tran = 'usb',
  List<Map<String, Object?>> parts = const [],
}) => {
  'name': name,
  'path': '/dev/$name',
  'maj:min': '8:0',
  'type': 'disk',
  'tran': tran,
  'size': 64000000000,
  'model': 'Example',
  'children': parts,
};

Map<String, Object?> _part(
  String name, {
  String? fs = 'exfat',
  String? uuid,
  String? label,
  String? mount,
}) => {
  'name': name,
  'path': '/dev/$name',
  'maj:min': '8:${name.codeUnitAt(2)}',
  'type': 'part',
  'size': 64000000000,
  'fstype': fs,
  'uuid': uuid ?? 'uuid-$name',
  'label': label,
  'mountpoint': mount,
};

String _output(
  List<Map<String, Object?>> disks, {
  String fstab = '',
  String units = '',
  String snapraid = '',
  String df = '',
}) =>
    '@@LSBLK\n${jsonEncode({'blockdevices': disks})}\n@@MOUNTS\n@@DF\n$df\n'
    '@@FSTAB\n$fstab\n@@UNITS\n$units\n@@SNAPRAID\n$snapraid\n@@END\n';

List<String> _devices(UsbScan scan) => [for (final v in scan.volumes) v.device];

void main() {
  group('which drives are offered', () {
    final key = _disk('sdb', parts: [_part('sdb1', label: 'PHOTOS', mount: '/media/usb0')]);

    test('only USB disks, never internal ones even if removable', () {
      final sata = _disk('sda', tran: 'sata', parts: [_part('sda1', fs: 'ext4')])
        ..['rm'] = true
        ..['hotplug'] = true;
      final scan = UsbScanner.parse(
        _output(
          [sata, key],
          df:
              'Filesystem 1-blocks Used Available Capacity Mounted on\n'
              '/dev/sdb1 64000000000 16000000000 48000000000 25% /media/usb0',
        ),
      );
      expect(_devices(scan), ['/dev/sdb1']);
      expect(scan.volumes.single.usedBytes, 16000000000);
      expect(scan.volumes.single.displayName, 'PHOTOS · Example');
    });

    test('a system disk on USB is left out, with all its partitions', () {
      for (final mount in ['/', '/boot/efi', '[SWAP]']) {
        final system = _disk(
          'sdc',
          parts: [_part('sdc1'), _part('sdc2', fs: 'ext4', mount: mount)],
        );
        final scan = UsbScanner.parse(_output([system, key]));
        expect(_devices(scan), ['/dev/sdb1'], reason: mount);
        expect(scan.protectedDisks, 1);
      }
    });

    test('SnapRAID data, parity and content disks are left out', () {
      final disk = _disk('sdc', parts: [_part('sdc1', fs: 'ext4', uuid: 'abc')]);
      for (final conf in [
        'data d1 /srv/dev-disk-by-uuid-abc/',
        'parity /srv/dev-disk-by-uuid-abc/snapraid.parity',
        '2-parity /x/p,/srv/dev-disk-by-uuid-abc/snapraid.2-parity',
        'content /srv/dev-disk-by-uuid-abc/snapraid.content',
      ]) {
        // Even when it is not mounted at the moment.
        expect(
          _devices(UsbScanner.parse(_output([disk, key], snapraid: conf))),
          ['/dev/sdb1'],
          reason: conf,
        );
      }
      // A folder that only looks alike protects nothing.
      expect(
        _devices(
          UsbScanner.parse(
            _output([disk], snapraid: 'data d1 /srv/dev-disk-by-uuid-abcdef/'),
          ),
        ),
        ['/dev/sdc1'],
      );
    });

    test('disks found through fstab, mergerfs and the cloud folder', () {
      final disk = _disk('sdc', parts: [_part('sdc1', fs: 'ext4', uuid: 'abc')]);
      bool kept(String output, [List<String> protected = const []]) =>
          UsbScanner.parse(output, protected: protected).volumes.isEmpty;
      expect(
        kept(
          _output(
            [disk],
            fstab: 'UUID=abc /mnt/my\\040disk ext4 defaults 0 2',
            snapraid: 'data d1 /mnt/my disk/files',
          ),
        ),
        isTrue,
      );
      expect(
        kept(
          _output(
            [disk],
            fstab: '/srv/dev-disk-by* /srv/pool fuse.mergerfs defaults 0 0',
          ),
        ),
        isTrue,
      );
      expect(
        kept(
          _output(
            [disk],
            units:
                '@@UNIT\n[Mount]\nWhat=/srv/other:/srv/dev-disk-by-uuid-abc=RW\n'
                'Where=/srv/pool\nType=fuse.mergerfs',
          ),
        ),
        isTrue,
      );
      expect(kept(_output([disk]), ['/srv/dev-disk-by-uuid-abc/cloud']), isTrue);
      expect(kept(_output([disk]), ['']), isFalse);
    });

    test('RAID and encrypted members are left out', () {
      for (final fs in ['linux_raid_member', 'LVM2_member', 'crypto_LUKS']) {
        final disk = _disk('sdc', parts: [_part('sdc1', fs: fs)]);
        expect(UsbScanner.parse(_output([disk])).volumes, isEmpty, reason: fs);
      }
    });

    test('nothing is offered when it cannot be checked', () {
      for (final output in [
        _output([key], snapraid: '@@UNREADABLE'),
        '@@LSBLK\n@@MOUNTS\n@@DF\n@@FSTAB\n@@UNITS\n@@SNAPRAID\n@@END\n',
        '@@LSBLK\n{"blockdevices": []}',
      ]) {
        final scan = UsbScanner.parse(output);
        expect(scan.volumes, isEmpty);
        expect(scan.problem, isNotNull);
      }
    });

    test('announces new drives once', () {
      final arrivals = UsbArrivals();
      UsbVolume volume(String uuid, {String? mount}) => UsbVolume(
        device: '/dev/sdb1',
        disk: '/dev/sdb',
        uuid: uuid,
        fsType: 'vfat',
        mountPoint: mount,
      );
      // At the start, an already mounted drive stays silent.
      expect(arrivals.update([volume('a', mount: '/media/a')]), isEmpty);
      expect(arrivals.update([volume('a'), volume('b')]).single.uuid, 'b');
      // Ejected but still plugged in: silent.
      expect(arrivals.update([volume('a'), volume('b')]), isEmpty);
      arrivals.update([]);
      expect(arrivals.update([volume('a')]).single.uuid, 'a');
      expect(UsbArrivals().update([volume('c')]).single.uuid, 'c');
    });
  });

  group('mount and eject', () {
    UsbVolume volume(String fs, {String? label}) => UsbVolume(
      device: '/dev/sdb1',
      disk: '/dev/sdb',
      uuid: 'AB-12',
      label: label,
      fsType: fs,
    );

    test('safe folder name and options', () {
      expect(usbMountName(volume('vfat', label: r'../a b$(x)')), 'a_b_x');
      expect(usbMountName(volume('vfat', label: '..')), 'AB-12');
      for (final fs in usbFileSystems) {
        expect(usbMountScript(volume(fs)), contains('nosuid,nodev,noexec'));
      }
      expect(usbMountScript(volume('ext4')), isNot(contains('umask')));
      expect(usbMountScript(volume('ntfs')), contains('ntfs-3g'));
      expect(() => usbMountScript(volume('apfs')), throwsUnsupportedError);
    });

    test('says which driver is missing', () {
      expect(
        usbMountError("mount: unknown filesystem type 'exfat'.", 'exfat'),
        contains('exfatprogs'),
      );
      expect(usbMountError('mount: bad superblock', 'ext4'), contains('bad superblock'));
    });

    test('eject writes first and unmounts only what the app mounted', () {
      final script = usbEjectScript(['/media/celeau-usb/a', '/media/other']);
      expect(script.startsWith('sync'), isTrue);
      expect(script, contains("rmdir -- '/media/celeau-usb/a'"));
      expect(script, isNot(contains('/media/other')));
    });

    test('a drive mounted twice lists the NAS mount first', () {
      final scan = UsbScanner.parse(
        '@@LSBLK\n${jsonEncode({
          'blockdevices': [
            _disk('sdb', parts: [_part('sdb1', mount: '/media/celeau-usb/a')]),
          ],
        })}\n@@MOUNTS\n'
        '1 2 8:98 / /media/celeau-usb/a-2 rw - exfat /dev/sdb1 rw\n'
        '3 2 8:98 / /srv/mine rw - exfat /dev/sdb1 rw\n'
        '4 2 8:98 /sub /srv/bound rw - exfat /dev/sdb1 rw\n'
        '@@DF\n@@FSTAB\n@@UNITS\n@@SNAPRAID\n@@END\n',
      );
      expect(scan.volumes.single.mountPoints, [
        '/srv/mine',
        '/media/celeau-usb/a',
        '/media/celeau-usb/a-2',
      ]);
    });
  });

  group('mount scripts, run by a real shell', () {
    late Directory temp;
    late String base;

    setUp(() async {
      temp = await Directory.systemTemp.createTemp('celeau_mount');
      base = '${temp.path}/media'.replaceAll(r'\', '/');
      await Directory(base).create();
    });

    tearDown(() => temp.delete(recursive: true));

    /// A NAS made of shell functions: `/dev/sdb1` and `/dev/sdc1` exist,
    /// `/dev/gone` was unplugged. Returns the commands that would have changed
    /// something, and what the script printed.
    Future<({List<String> calls, String printed})> run(
      String script,
      List<String> mounts,
    ) async {
      final info = '${temp.path}/mountinfo'.replaceAll(r'\', '/');
      await File(info).writeAsString('${mounts.join('\n')}\n');
      final calls = '${temp.path}/calls'.replaceAll(r'\', '/');
      await File(calls).writeAsString('');
      final result = await Process.run('sh', [
        '-c',
        '''
lsblk() {
  for last; do :; done
  case "\$*" in
    *UUID*) echo AB-12 ;;
    *) case "\$last" in /dev/sdb1) echo "  8:17" ;; /dev/sdc1) echo "  8:33" ;; *) return 1 ;; esac ;;
  esac
}
flock() { true; }
umount() { echo "umount \$*" >> '$calls'; }
mount() { echo "mount \$*" >> '$calls'; }
mountpoint() { grep -qF " \$2 " '$info'; }
${script.replaceAll('/proc/self/mountinfo', info)}''',
      ]);
      expect(result.exitCode, 0, reason: '${result.stderr}');
      return (
        calls: (await File(calls).readAsString())
            .split('\n')
            .where((l) => l.isNotEmpty)
            .toList(),
        printed: '${result.stdout}'.trim(),
      );
    }

    String line(String device, String id, String folder) =>
        '1 2 $id / $folder rw - exfat $device rw';

    const volume = UsbVolume(
      device: '/dev/sdb1',
      disk: '/dev/sdb',
      uuid: 'AB-12',
      label: 'KEY',
      fsType: 'exfat',
    );

    test('tidies duplicates and leftovers, nothing of the NAS', () async {
      for (final name in ['KEY', 'KEY-2', 'KEY-3', 'OLD', 'empty', 'KEEP']) {
        await Directory('$base/$name').create();
      }
      await File('$base/KEEP/file').writeAsString('x');
      final done = await run(
        usbCleanupBody(base: base, mountInfo: '/proc/self/mountinfo'),
        [
          line('/dev/sdb1', '8:17', '$base/KEY'),
          line('/dev/sdb1', '8:17', '$base/KEY-2'),
          line('/dev/sdb1', '8:17', '$base/KEY-3'),
          line('/dev/gone', '8:49', '$base/OLD'),
          line('/dev/sda1', '8:1', '/srv/disk'),
        ],
      );
      expect(done.calls, [
        'umount -- $base/KEY-2',
        'umount -- $base/KEY-3',
        'umount -l -- $base/OLD',
      ]);
      expect(Directory('$base/empty').existsSync(), isFalse);
      expect(Directory('$base/KEY').existsSync(), isTrue);
      expect(File('$base/KEEP/file').existsSync(), isTrue);
    });

    test('drops its own mount when the NAS has the drive mounted', () async {
      final done = await run(
        usbCleanupBody(base: base, mountInfo: '/proc/self/mountinfo'),
        [
          line('/dev/sdb1', '8:17', '/srv/mine'),
          line('/dev/sdb1', '8:17', '$base/KEY'),
        ],
      );
      expect(done.calls, ['umount -- $base/KEY']);
    });

    test('reuses a mount instead of mounting again', () async {
      for (final folder in ['$base/KEY', '/srv/mine']) {
        final done = await run(
          usbMountScript(volume, base: base),
          [line('/dev/sdb1', '8:17', folder)],
        );
        expect(done.printed, folder);
        expect(done.calls, isEmpty);
      }
    });

    test('mounts a drive that is not mounted, beside another one', () async {
      final done = await run(
        usbMountScript(volume, base: base),
        [line('/dev/sdc1', '8:33', '$base/KEY')],
      );
      expect(done.printed, '$base/KEY-2');
      expect(done.calls.single, startsWith('mount -t exfat'));
    });
  }, skip: _hasShell() ? false : 'no POSIX shell here');

  test('quota that applies to a cloud folder', () {
    final book = QuotaBook(users: {'kid': 10}, family: 20);
    expect(quotaAreaOf(book, '/users/kid/photos')!.limit, 10);
    expect(quotaAreaOf(book, '/users/kid')!.area, '/users/kid');
    expect(quotaAreaOf(book, '/users/teen/x')!.limit, isNull);
    expect(quotaAreaOf(book, '/Family/a')!.limit, 20);
    expect(quotaAreaOf(book, '/Familyx'), isNull);
    expect(quotaAreaOf(book, '/users'), isNull);
  });

  group('the service', () {
    test('refuses a drive that changed and a wrong cloud folder', () async {
      final shell = _FakeShell(
        _output([
          _disk('sdb', parts: [_part('sdb1', uuid: 'new', mount: '/media/x')]),
        ]),
      );
      final service = UsbService(shell, cloudRoot: '/srv/cloud', transfersAsRoot: false);
      const gone = UsbVolume(device: '/dev/sdb1', disk: '/dev/sdb', uuid: 'old', mountPoint: '/media/x');
      await expectLater(
        service.importToCloud(gone, ['/media/x/a'], '/users/kid', job: 'j'),
        throwsA(isA<UsbException>()),
      );
      await expectLater(service.eject(gone), throwsA(isA<UsbException>()));
      expect(shell.streamed, isEmpty);

      expect(service.hostPath('/users/kid'), '/srv/cloud/users/kid');
      expect(service.hostPath('/'), '/srv/cloud');
      expect(() => service.hostPath('/a', root: 'relative'), throwsA(isA<UsbException>()));
      shell.listing = 'd\td\t0\t0\tusers\u0000d\td\t0\t0\tFamily\u0000';
      await service.checkCloudRoot(['users', 'Family']);
      await expectLater(service.checkCloudRoot(['users', 'other']), throwsA(isA<UsbException>()));
      await expectLater(service.checkCloudRoot([]), throwsA(isA<UsbException>()));
      await expectLater(service.checkCloudRoot(['users'], root: '/'), throwsA(isA<UsbException>()));
    });
  });

  group('the import script, run by a real shell', () {
    late Directory temp;
    String path(String relative) => '${temp.path}/$relative'.replaceAll(r'\', '/');
    File file(String relative) => File(path(relative));
    Directory folder(String relative) => Directory(path(relative));

    /// There is no drive to mount here: `mountpoint` is stood in for.
    Future<ProcessResult> sh(String script, {String stubs = ''}) => Process.run(
      'sh',
      ['-c', 'mountpoint() { true; }\n$stubs\n$script'],
    );

    setUp(() async {
      temp = await Directory.systemTemp.createTemp('celeau_usb');
      for (final f in [
        'usb/album/one.txt',
        'usb/album/.trash/old.txt',
        "usb/it's \$here.txt",
        'cloud/dest/keep.txt',
      ]) {
        await file(f).create(recursive: true);
        await file(f).writeAsString(f);
      }
    });

    tearDown(() => temp.delete(recursive: true));

    Future<ProcessResult> import(
      List<UsbItem> items, {
      String into = 'cloud/dest',
      String stubs = '',
    }) => sh(
      usbImportScript(
        cloudRoot: path('cloud'),
        folder: path(into),
        mount: path('usb'),
        items: items,
        job: 'test',
        stopFlag: path('stop'),
      ),
      stubs: stubs,
    );

    /// Hidden names left by an unfinished copy.
    Iterable<String> leftovers() => folder('cloud/dest')
        .listSync()
        .map((e) => e.path.replaceAll(r'\', '/').split('/').last)
        .where((name) => name.startsWith('.celeau-import'));

    test('copies, never overwrites, only reads the drive', () async {
      final odd = "it's \$here.txt";
      var result = await import([
        (source: path('usb/album'), name: 'album'),
        (source: path('usb/$odd'), name: odd),
      ]);
      expect(result.exitCode, 0, reason: '${result.stdout}${result.stderr}');
      expect(result.stdout, contains('[2/2] $odd'));
      expect(file('cloud/dest/album/one.txt').existsSync(), isTrue);
      expect(file('cloud/dest/$odd').existsSync(), isTrue);
      expect(folder('cloud/dest/album/.trash').existsSync(), isFalse);
      expect(file('usb/album/one.txt').existsSync(), isTrue);
      expect(leftovers(), isEmpty);

      await file('cloud/dest/album/one.txt').writeAsString('mine');
      result = await import([(source: path('usb/album'), name: 'album')]);
      expect(result.exitCode, 1);
      expect(file('cloud/dest/album/one.txt').readAsStringSync(), 'mine');
      expect(leftovers(), isEmpty);
    });

    test('stays between the drive and the cloud folder', () async {
      var result = await import([(source: path('usb/album'), name: 'a')], into: 'usb');
      expect(result.exitCode, 11);
      result = await import([(source: path('cloud/dest/keep.txt'), name: 'k')]);
      expect(result.exitCode, 1);
      expect(file('cloud/dest/k').existsSync(), isFalse);
      for (final name in ['..', 'a/b', '.celeau']) {
        result = await import([(source: path('usb/album'), name: name)]);
        expect(result.exitCode, 1, reason: name);
      }
      expect(leftovers(), isEmpty);
    });

    test('a copy FileBrowser could not use is removed', () async {
      // Stands in for a chown refused: the owner stays another one.
      final result = await import(
        [(source: path('usb/album'), name: 'album')],
        stubs: 'find() { case "\$*" in *"! -user"*) echo wrong ;; *) command find "\$@" ;; esac; }',
      );
      expect(result.exitCode, 1);
      expect(result.stderr, contains('Removed again'));
      expect(folder('cloud/dest/album').existsSync(), isFalse);
      expect(leftovers(), isEmpty);
    });

    test('stopping ends the running copy and removes the unfinished item', () async {
      // A copy that never ends: writes a first file, then waits.
      const slow = r'''
rsync() {
  for last; do :; done
  mkdir -p "$last" && echo part > "$last/part"
  exec sleep 60
}''';
      final running = import(
        [
          (source: path('usb/album'), name: 'album'),
          (source: path("usb/it's \$here.txt"), name: 'second'),
        ],
        stubs: slow,
      );
      // Wait for the copy to be under way.
      while (leftovers().isEmpty) {
        await Future<void>.delayed(const Duration(milliseconds: 50));
      }
      final stop = await Process.run('sh', ['-c', usbStopCommand(path('stop'))]);
      expect(stop.exitCode, 0);
      final result = await running.timeout(const Duration(seconds: 20));
      expect(result.exitCode, usbStoppedExitCode, reason: '${result.stderr}');
      expect(folder('cloud/dest/album').existsSync(), isFalse);
      expect(file('cloud/dest/second').existsSync(), isFalse);
      expect(leftovers(), isEmpty);
      expect(folder('stop').existsSync(), isFalse);
      expect(file('cloud/dest/keep.txt').existsSync(), isTrue);
    });
  }, skip: _hasShell() ? false : 'no POSIX shell here');

  test('the quota is checked against the whole selection', () async {
    final backend = FakeQuotaBackend(used: 70);
    final book = QuotaBook(users: {'kid': 100});
    await ensureImportFits(backend, book, '/users/kid/photos', 30);
    await expectLater(
      ensureImportFits(backend, book, '/users/kid/photos', 31),
      throwsA(isA<QuotaExceeded>()),
    );
    // No quota there: nothing is even listed.
    await ensureImportFits(backend, book, '/Family', 1 << 40);
    expect(backend.listed, 2);
  });
}

/// A folder holding [used] bytes.
class FakeQuotaBackend implements CloudBackend {
  FakeQuotaBackend({required this.used});

  final int used;
  int listed = 0;

  @override
  Future<bool> exists(String path) async => true;

  @override
  Future<List<FbItem>> listRecursive(String path) async {
    listed++;
    return [FbItem(path: '$path/a', name: 'a', isDir: false, size: used)];
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

bool _hasShell() {
  try {
    return Process.runSync('sh', ['-c', 'command -v realpath']).exitCode == 0;
  } on ProcessException {
    return false;
  }
}

class _FakeShell implements UsbShell {
  _FakeShell(this.scanOutput);

  final String scanOutput;
  String listing = '';
  final streamed = <String>[];

  @override
  Future<CommandResult> run(String script, {required bool asRoot}) async =>
      CommandResult(
        exitCode: 0,
        stdout: script.startsWith('find ') ? listing : scanOutput,
        stderr: '',
      );

  @override
  Future<LiveCommand> stream(String script, {required bool asRoot}) {
    streamed.add(script);
    throw UnimplementedError();
  }
}
