import 'dart:io';

import 'package:celeau_cloud/services/usb/usb_backup.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('units and alerts', () {
    test('only relative folders without app names are units', () {
      expect(validBackupUnit('.'), isTrue);
      expect(validBackupUnit('users/alice'), isTrue);
      expect(validBackupUnit('Family'), isTrue);
      for (final bad in [
        '',
        '/etc',
        '../x',
        'a/../b',
        'a//b',
        '.trash',
        'users/.versions',
        '.celeau-admin',
        'a\nb',
        'a\tb',
      ]) {
        expect(validBackupUnit(bad), isFalse, reason: bad);
      }
      expect(
        () => usbBackupScript(
          cloudRoot: '/c',
          mount: '/m',
          units: ['../x'],
          job: 'j',
          stopFlag: '/s',
        ),
        throwsArgumentError,
      );
      expect(
        () => usbBackupScript(
          cloudRoot: '/c',
          mount: '/m',
          units: [],
          job: 'j',
          stopFlag: '/s',
        ),
        throwsArgumentError,
      );
    });

    test('alert only after the first backup, past the limit', () {
      final now = DateTime.utc(2030, 3, 1);
      expect(usbBackupAlerts(lastBackup: '', now: now), isEmpty);
      expect(usbBackupAlerts(lastBackup: 'junk', now: now), isEmpty);
      expect(
        usbBackupAlerts(lastBackup: '2030-02-10T00:00:00Z', now: now),
        isEmpty,
      );
      final late = usbBackupAlerts(
        lastBackup: '2030-01-20T00:00:00Z',
        now: now,
      );
      expect(late, hasLength(1));
      expect(late.single.message, contains('40 days'));
      expect(
        usbBackupAlerts(
          lastBackup: '2030-01-20T00:00:00Z',
          now: now,
          maxDays: 0,
        ),
        isEmpty,
      );
      expect(
        usbBackupAlerts(
          lastBackup: '2030-01-20T00:00:00Z',
          now: now,
          maxDays: 60,
        ),
        isEmpty,
      );
    });
  });

  group('the script, run by a real shell with a fake rsync', () {
    late Directory temp;
    String path(String r) => '${temp.path}/$r'.replaceAll(r'\', '/');
    File file(String r) => File(path(r));

    // Stands in for rsync: -n prints stats, else copies and honours --exclude.
    // Sizes are pretended: a file named *.big is "over 4 GiB", so that
    // --min-size and --max-size can be played without writing one.
    const fakeRsync = r'''#!/bin/sh
set -f
  echo "$*" >>"$FAKE/args"
  [ -n "$FAKE_RSYNC_CODE" ] && { echo "rsync: send_files failed to open \"/secret/name.txt\": Permission denied (13)" >&2; exit "$FAKE_RSYNC_CODE"; }
  plan=0; ex=""; only=0; skip=0
  for a; do
    case "$a" in
      -n) plan=1 ;;
      --min-size=4294967296) only=1 ;;
      --max-size=4294967295) skip=1 ;;
      --exclude=*) ex="$ex ${a#--exclude=}" ;;
    esac
  done
  eval "last=\${$#}; prev=\${$(($# - 1))}"
  src=$prev; dst=$last
  if [ $plan = 1 ]; then
    if [ $only = 1 ]; then
      depth=99
      case " $ex " in *" */ "*) depth=1 ;; esac
      case " $ex " in
        *" .trash "*) n=$(find "$src" -maxdepth $depth -type f -name '*.big' ! -path '*/.trash/*' | wc -l) ;;
        *) n=$(find "$src" -maxdepth $depth -type f -name '*.big' | wc -l) ;;
      esac
      echo "Number of regular files transferred: $(echo $n)"
      exit 0
    fi
    n=$(find "$src" -type f ! -path '*/.trash/*' | wc -l | tr -d ' ')
    echo "Number of regular files transferred: $n"
    echo "Total transferred file size: ${FAKE_BYTES:-10} bytes"
    exit 0
  fi
  mkdir -p "$dst"
  case " $ex " in
    *" */ "*) set +f; for x in "$src"* "$src".[!.]*; do [ -f "$x" ] && cp "$x" "$dst"; done; set -f ;;
    *) cp -R "$src." "$dst" 2>/dev/null ;;
  esac
  for e in $ex; do case "$e" in '*/'|'.celeau-*') ;; *) find "$dst" -name "$e" -prune -exec rm -rf {} + ;; esac; done
  find "$dst" -name '.celeau-*' -prune -exec rm -rf {} +
  [ $skip = 1 ] && find "$dst" -name '*.big' -exec rm -f {} +
  exit 0
''';

    Future<ProcessResult> run(
      List<String> units, {
      bool mirror = false,
      bool trash = false,
      String env = '',
      String stubs = '',
      String? mount,
      bool fat32 = false,
    }) => Process.run('sh', [
      '-c',
      [
        'FAKE="${path('fake')}"; export FAKE',
        'PATH="\$(cd "\$FAKE/bin" && pwd):\$PATH"',
        env,
        'mountpoint() { true; }',
        'df() { echo Filesystem; echo "x 0 0 \${FAKE_FREE:-1000000000} 0% /"; }',
        stubs,
        usbBackupScript(
          cloudRoot: path('cloud'),
          mount: mount ?? path('usb'),
          units: units,
          job: 'test',
          stopFlag: path('stop'),
          mirrorDeletions: mirror,
          includeTrash: trash,
          fat32: fat32,
        ),
      ].join('\n'),
    ]);

    Future<ProcessResult> countBig(List<String> units, {bool trash = false}) =>
        Process.run('sh', [
          '-c',
          [
            'FAKE="${path('fake')}"; export FAKE',
            'PATH="\$(cd "\$FAKE/bin" && pwd):\$PATH"',
            usbBigFilesScript(
              cloudRoot: path('cloud'),
              units: units,
              includeTrash: trash,
            ),
          ].join('\n'),
        ]);

    Future<void> addBigFiles() async {
      for (final f in [
        'cloud/Family/film.big',
        'cloud/users/alice/disk.big',
        'cloud/users/alice/.trash/gone.big',
      ]) {
        await file(f).writeAsString('pretend');
      }
    }

    String args() => file('fake/args').existsSync()
        ? file('fake/args').readAsStringSync()
        : '';

    setUp(() async {
      temp = await Directory.systemTemp.createTemp('celeau_backup');
      await file('fake/bin/rsync').create(recursive: true);
      await file('fake/bin/rsync').writeAsString(fakeRsync);
      // Without the executable bit, Linux skips the fake and runs the real rsync
      // of the machine (or none): the tests would not test the script.
      if (!Platform.isWindows) {
        await Process.run('chmod', ['+x', path('fake/bin/rsync')]);
      }
      await Directory(path('fake')).create(recursive: true);
      await Directory(path('usb')).create(recursive: true);
      for (final f in [
        'cloud/users/alice/photo.jpg',
        'cloud/users/alice/.trash/old.txt',
        'cloud/users/alice/.versions/v.txt',
        'cloud/Family/doc.txt',
        'cloud/top.txt',
        'cloud/.celeau/activity.json',
      ]) {
        await file(f).create(recursive: true);
        await file(f).writeAsString(f);
      }
    });

    tearDown(() => temp.delete(recursive: true));

    test(
      'copies per unit, never deletes, leaves the app folders out',
      () async {
        final r = await run(['users/alice', 'Family', '.']);
        expect(r.exitCode, 0, reason: '${r.stdout}${r.stderr}');
        expect(
          file('usb/$usbBackupFolder/users/alice/photo.jpg').existsSync(),
          isTrue,
        );
        expect(
          file('usb/$usbBackupFolder/Family/doc.txt').existsSync(),
          isTrue,
        );
        expect(file('usb/$usbBackupFolder/top.txt').existsSync(), isTrue);
        expect(
          Directory(path('usb/$usbBackupFolder/users/alice/.trash'))
              .existsSync(),
          isFalse,
        );
        expect(
          Directory(path('usb/$usbBackupFolder/users/alice/.versions'))
              .existsSync(),
          isFalse,
        );
        expect(
          Directory(path('usb/$usbBackupFolder/.celeau')).existsSync(),
          isFalse,
        );
        expect(
          file('usb/$usbBackupFolder/$usbBackupMarker').existsSync(),
          isTrue,
        );
        expect(args(), isNot(contains('--delete')));
        expect(args(), contains('--exclude=.trash'));
        expect(args(), contains('--exclude=.versions'));
        expect(r.stdout, contains('[users/alice] done'));
        expect(r.stdout, contains('Backup complete'));
        // Nothing is written outside the backup folder.
        expect(
          Directory(path('usb'))
              .listSync()
              .map((e) => e.path.split(RegExp(r'[\\/]')).last),
          [usbBackupFolder],
        );
      },
    );

    test('the trash option keeps .trash and .versions in', () async {
      await run(['users/alice'], trash: true);
      expect(args(), isNot(contains('--exclude=.trash')));
      expect(args(), contains('--exclude=.celeau'));
    });

    test('mirroring deletes only when asked, and after copying', () async {
      await run(['Family'], mirror: true);
      expect(args(), contains('--delete-after'));
    });

    test(
      'mirroring skips an empty source instead of emptying the backup',
      () async {
        await Directory(path('cloud/Empty')).create();
        final r = await run(['Empty'], mirror: true);
        expect(r.exitCode, 1);
        expect(r.stderr, contains('is empty'));
        expect(
          file('usb/$usbBackupFolder/$usbBackupMarker').existsSync(),
          isFalse,
        );
      },
    );

    test('refuses when the space is short, before copying', () async {
      final r = await run(
        ['Family'],
        env:
            'FAKE_BYTES=500000000; FAKE_FREE=1000; export FAKE_BYTES FAKE_FREE',
      );
      expect(r.exitCode, usbBackupNoSpace);
      expect(r.stderr, contains('Not enough space'));
      expect(file('usb/$usbBackupFolder/Family/doc.txt').existsSync(), isFalse);
    });

    test('counts what FAT32 cannot hold, without touching anything', () async {
      await addBigFiles();
      final r = await countBig(['users/alice', 'Family', '.']);
      expect(r.exitCode, 0, reason: '${r.stdout}${r.stderr}');
      expect(parseBigFiles('${r.stdout}'), 2);
      expect('${r.stdout}${r.stderr}', isNot(contains('.big')));
      expect(Directory(path('usb/$usbBackupFolder')).existsSync(), isFalse);
      final all = await countBig(['users/alice'], trash: true);
      expect(parseBigFiles('${all.stdout}'), 2);
      expect(parseBigFiles('nothing here'), isNull);
    });

    test('on FAT32, copies the rest and says the backup is incomplete', () async {
      await addBigFiles();
      final r = await run(['users/alice', 'Family'], fat32: true);
      expect(r.exitCode, 1, reason: '${r.stdout}${r.stderr}');
      expect(r.stdout, contains('2 file(s) over 4 GiB were not copied'));
      expect(r.stdout, contains('The backup is incomplete'));
      expect('${r.stdout}${r.stderr}', isNot(contains('film')));
      expect(file('usb/$usbBackupFolder/Family/doc.txt').existsSync(), isTrue);
      expect(file('usb/$usbBackupFolder/Family/film.big').existsSync(), isFalse);
      expect(
        file('usb/$usbBackupFolder/$usbBackupMarker').existsSync(),
        isFalse,
      );
    });

    test('on FAT32 without large files, the backup is complete', () async {
      final r = await run(['Family'], fat32: true);
      expect(r.exitCode, 0, reason: '${r.stdout}${r.stderr}');
      expect(args(), contains('--max-size=4294967295'));
      expect(
        file('usb/$usbBackupFolder/$usbBackupMarker').existsSync(),
        isTrue,
      );
    });

    test('other drives take large files', () async {
      await addBigFiles();
      final r = await run(['Family']);
      expect(r.exitCode, 0, reason: '${r.stdout}${r.stderr}');
      expect(args(), isNot(contains('-size=')));
      expect(file('usb/$usbBackupFolder/Family/film.big').existsSync(), isTrue);
    });

    test('says so when rsync is missing', () async {
      final r = await run(['Family'], stubs: 'command() { return 1; }');
      expect(r.exitCode, usbBackupNoRsync);
      expect(r.stderr, contains('rsync is not installed'));
    });

    test('errors are reported by cause, never with file names', () async {
      final r = await run([
        'Family',
      ], env: 'FAKE_RSYNC_CODE=23; export FAKE_RSYNC_CODE');
      expect(r.exitCode, 1);
      final out = '${r.stdout}${r.stderr}';
      expect(out, contains('Permission denied (13)'));
      expect(out, isNot(contains('secret')));
      expect(out, isNot(contains('name.txt')));
      expect(
        file('usb/$usbBackupFolder/$usbBackupMarker').existsSync(),
        isFalse,
      );
    });

    test('refuses a drive that holds the cloud folder', () async {
      final r = await run(['Family'], mount: path('cloud'));
      expect(r.exitCode, 10);
      expect(Directory(path('cloud/$usbBackupFolder')).existsSync(), isFalse);
    });

    test(
      'a stop request ends it with 99 and leaves no temporary folder',
      () async {
        await Directory(path('stop')).create();
        final r = await run(['Family']);
        expect(r.exitCode, 99);
        expect(
          Directory(path('usb/$usbBackupFolder/.celeau-tmp')).existsSync(),
          isFalse,
        );
      },
    );
  }, skip: _hasShell() ? false : 'no POSIX shell here');
}

bool _hasShell() {
  try {
    return Process.runSync('sh', ['-c', 'command -v realpath']).exitCode == 0;
  } on ProcessException {
    return false;
  }
}
