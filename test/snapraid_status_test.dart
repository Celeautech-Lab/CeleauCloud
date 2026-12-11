import 'dart:io';

import 'package:celeau_cloud/data/models/app_settings.dart';
import 'package:celeau_cloud/services/health/sync_alerts.dart';
import 'package:celeau_cloud/services/parity/parity.dart';
import 'package:celeau_cloud/services/parity/sync_log.dart';
import 'package:celeau_cloud/services/snapraid/snapraid_config.dart';
import 'package:celeau_cloud/services/snapraid/snapraid_status.dart';
import 'package:flutter_test/flutter_test.dart';

bool _hasShell() {
  try {
    return Process.runSync('sh', ['-c', 'true']).exitCode == 0;
  } on ProcessException {
    return false;
  }
}

// The 'serveur injoignable' line below is the French wording written by the
// CeleauCloud 3.0 script; it is kept on purpose to test old journals.
const _log = '''
=== 2030-01-01 03:00:00 start ===
Some SnapRAID output that is not for the app
sync OK
=== 2030-01-01 03:20:00 end ===
=== 2030-01-02 03:00:00 start ===
sync FAILED (2)
smart WARNING sda 197 Current_Pending_Sector = 2
disk FULL /srv/example/pool 93%
=== 2030-01-02 03:05:00 end ===
=== 2030-01-03 03:00:00 start ===
sync FAILED (serveur injoignable)
=== 2030-01-03 03:15:00 end ===
=== 2030-01-04 03:00:00 start ===
sync OK
scrub FAILED (1)
=== 2030-01-04 03:30:00 end ===
=== 2030-01-05 03:00:00 start ===
sync FAILED
''';

void main() {
  group('sync log', () {
    test('reads the runs, the outcomes and the codes', () {
      final runs = parseSyncLog(_log);
      expect(runs, hasLength(5));
      expect(runs.first.start, DateTime.utc(2030, 1, 1, 3));
      expect(runs.first.end, DateTime.utc(2030, 1, 1, 3, 20));
      // The last run was cut short: no end marker.
      expect(runs.last.end, isNull);

      final second = runs[1].events;
      expect(second.map((e) => e.kind), [
        SyncKind.sync,
        SyncKind.smart,
        SyncKind.disk,
      ]);
      expect(second[0].ok, isFalse);
      expect(second[0].code, '2');
      expect(second[1].subject, 'sda');
      expect(second[1].detail, startsWith('WARNING 197'));
      expect(second[2].subject, '/srv/example/pool');
      expect(second[2].detail, '93');

      // The code can be words.
      // Written by the 3.0 script: the app uses the same code for both.
      expect(runs[2].events.single.code, serverUnreachableCode);
      // And can be missing.
      expect(runs.last.events.single.code, isNull);
    });

    test('reads the disks that could not be read', () {
      final events = parseSyncLog('''
=== 2030-01-01 03:00:00 start ===
smart UNREADABLE sda
disk UNREADABLE /srv/example/data1
smart UNREADABLE
=== 2030-01-01 03:20:00 end ===
''').single.events;
      expect(events.map((e) => (e.kind, e.subject, e.ok, e.unreadable)), [
        (SyncKind.smart, 'sda', false, true),
        (SyncKind.disk, '/srv/example/data1', false, true),
      ]);
      expect(syncLogFormatHelp, contains('smart UNREADABLE <disk>'));
      expect(syncLogFormatHelp, contains('disk UNREADABLE <mount point>'));
    });

    test('summary: last success, last failure, still current or not', () {
      final summary = summarizeSync(parseSyncLog(_log));
      expect(summary.lastSyncOk!.at, DateTime.utc(2030, 1, 4, 3));
      expect(summary.lastSyncFailure!.at, DateTime.utc(2030, 1, 5, 3));
      expect(summary.syncFailureIsCurrent, isTrue);
      expect(summary.lastScrubOk, isNull);
      expect(summary.lastScrubFailure!.code, '1');

      final healed = summarizeSync(
        parseSyncLog(_log.split('=== 2030-01-05').first),
      );
      expect(healed.lastSyncFailure!.at, DateTime.utc(2030, 1, 3, 3));
      expect(healed.syncFailureIsCurrent, isFalse);
    });

    test('scrub OK is not a sync OK, and the old reader still agrees', () {
      const log = '=== 2030-01-01 03:00:00 start ===\nscrub OK\n';
      expect(summarizeSync(parseSyncLog(log)).lastSyncOk, isNull);
      expect(summarizeSync(parseSyncLog(log)).lastScrubOk, isNotNull);
      expect(lastSuccessfulSyncStart(_log), '2030-01-04 03:00:00');
      expect(lastSuccessfulSyncStart(''), isNull);
    });

    test('lines before the first marker and CRLF are harmless', () {
      final runs = parseSyncLog(
        'sync OK\r\n=== 2030-01-01 03:00:00 start ===\r\nsync OK\r\n',
      );
      expect(runs, hasLength(1));
      expect(runs.single.events, hasLength(1));
    });

    test('the Pi offset turns wall clock into an instant', () {
      expect(PiClock.parse('+0100')!.offset, const Duration(hours: 1));
      expect(PiClock.parse('-0530')!.offset, const Duration(hours: -5, minutes: -30));
      expect(PiClock.parse('garbage'), isNull);
      final clock = PiClock.parse('+0100')!;
      expect(
        clock.instant(DateTime.utc(2030, 1, 1, 3)),
        DateTime.utc(2030, 1, 1, 2),
      );
    });
  });

  group('alerts', () {
    final clock = PiClock.parse('+0000')!;
    final now = DateTime.utc(2030, 1, 10, 12);

    test('a sync older than the limit raises an alert, a recent one none', () {
      final old = summarizeSync(
        parseSyncLog('=== 2030-01-07 03:00:00 start ===\nsync OK\n'),
      );
      final fresh = summarizeSync(
        parseSyncLog('=== 2030-01-10 03:00:00 start ===\nsync OK\n'),
      );
      expect(syncAlerts(summary: old, clock: clock, now: now), hasLength(1));
      expect(syncAlerts(summary: fresh, clock: clock, now: now), isEmpty);
      // The limit is adjustable.
      expect(
        syncAlerts(summary: old, clock: clock, now: now, maxAgeHours: 24 * 5),
        isEmpty,
      );
      expect(
        syncAlerts(
          summary: summarizeSync(const []),
          clock: clock,
          now: now,
        ).single.message,
        contains('No successful sync'),
      );
    });

    test('a failure of the last run is reported with its code', () {
      final summary = summarizeSync(
        parseSyncLog(
          '=== 2030-01-10 03:00:00 start ===\nsync FAILED (2)\n',
        ),
      );
      final alerts = syncAlerts(summary: summary, clock: clock, now: now);
      expect(alerts.any((a) => a.message.contains('(2)')), isTrue);
    });

    test('scrub: recent scrub or recently checked blocks mean no alert', () {
      expect(
        scrubAlerts(
          lastScrubOk: now.subtract(const Duration(days: 3)),
          now: now,
        ),
        isEmpty,
      );
      expect(
        scrubAlerts(
          status: const ScrubStatus(unscrubbedPercent: 4, oldestDays: 12),
          now: now,
        ),
        isEmpty,
      );
    });

    test('scrub: nothing for more than the limit raises one alert', () {
      final alerts = scrubAlerts(
        status: const ScrubStatus(unscrubbedPercent: 100, oldestDays: 90),
        lastScrubOk: now.subtract(const Duration(days: 45)),
        now: now,
      );
      expect(alerts, hasLength(1));
      expect(alerts.single.message, contains('45 days'));
      // Without any information there is nothing to claim.
      expect(scrubAlerts(now: now), isEmpty);
    });
  });

  group('snapraid status', () {
    test('reads the scrub lines', () {
      final status = parseScrubStatus('''
Self test...
SnapRAID status report:
  (table)

The oldest block was scrubbed 79 days ago, the median 20, the newest 0.

No sync is in progress.
12% of the array is not scrubbed.
No rehash is in progress or needed.
No error detected.
''');
      expect(status!.unscrubbedPercent, 12);
      expect(status.oldestDays, 79);
      expect(status.medianDays, 20);
      expect(status.newestDays, 0);
    });

    test('a fully scrubbed array is 0% unscrubbed; silence is unknown', () {
      expect(
        parseScrubStatus(
          'The oldest block was scrubbed 1 days ago, the median 1, the newest 0.\n'
          'The full array was scrubbed at least one time.\n',
        )!.unscrubbedPercent,
        0,
      );
      expect(parseScrubStatus('The array is empty.\n'), isNull);
      expect(parseScrubStatus(''), isNull);
    });

    test('a forced sync is only offered for SnapRAID\'s own message', () {
      expect(
        mentionsForceEmpty(
          "WARNING! All the files previously present in disk 'd1' at dir "
          "'/srv/x'\nare now missing or have been rewritten!\n"
          "If you want to 'sync' anyway, use 'snapraid --force-empty sync'.",
        ),
        isTrue,
      );
      expect(mentionsForceEmpty('Insufficient parity space'), isFalse);
      expect(mentionsForceEmpty(null), isFalse);
    });

    test('the forced sync and the scrub pass the configuration file', () {
      for (final command in [forceSyncCommand, scrubNowCommand]) {
        final script = snapraidCommand(command, '/etc/snapraid/example.conf');
        expect(script, contains(r'command snapraid -c "$snapraid_conf"'));
        expect(script.trim(), endsWith(command));
      }
      expect(forceSyncCommand, 'snapraid --force-empty sync');
      expect(scrubNowCommand, 'snapraid scrub -p 5 -o 10');
    });
  });

  test('the limits and the last scrub are kept with the settings', () {
    final s = const AppSettings().copyWith(
      syncMaxAgeHours: 72,
      scrubMaxAgeDays: 14,
      lastScrubAt: '2030-01-01T00:00:00.000Z',
    );
    final back = AppSettings.fromJson(s.toJson());
    expect(back.syncMaxAgeHours, 72);
    expect(back.scrubMaxAgeDays, 14);
    expect(back.lastScrubAt, '2030-01-01T00:00:00.000Z');
    final defaults = AppSettings.fromJson(const {});
    expect(defaults.syncMaxAgeHours, 48);
    expect(defaults.scrubMaxAgeDays, 30);
  });

  group('run by a real shell', () {
    late Directory temp;
    late String etc;
    late String bin;

    setUp(() async {
      temp = await Directory.systemTemp.createTemp('celeau_status');
      etc = temp.path.replaceAll(r'\', '/');
      bin = '$etc/bin';
      await Directory('$etc/snapraid').create();
      await Directory(bin).create();
    });

    tearDown(() => temp.delete(recursive: true));

    Future<void> program(String name, String body) async {
      final file = File('$bin/$name');
      await file.writeAsString('#!/bin/sh\n$body\n');
      if (!Platform.isWindows) await Process.run('chmod', ['+x', file.path]);
    }

    Future<ProcessResult> run(String script) => Process.run('sh', [
      '-c',
      'PATH="\$(cd \'$bin\' && pwd):\$PATH"\n$script',
    ]);

    test('the data disks are listed with their mount state', () async {
      await Directory('$etc/d1').create();
      await Directory('$etc/d2').create();
      await File('$etc/snapraid/omv-snapraid-example.conf').writeAsString(
        'parity $etc/p/snapraid.parity\n'
        'content $etc/d1/snapraid.content\n'
        'data data3to1 $etc/d1/\n'
        'data data1to1 $etc/d2/\n'
        'data gone $etc/nowhere\n',
      );
      // Only d1 is a mount point.
      await program(
        'findmnt',
        'case "\$*" in *"$etc/d1"*) echo "/dev/sdb1 ext4";; *) exit 1;; esac',
      );
      final result = await run(dataDiskMountsScript('', etc: etc));
      expect(result.exitCode, 0, reason: '${result.stderr}');
      final disks = parseDataDiskMounts('${result.stdout}');
      expect([for (final d in disks) d.name], ['data3to1', 'data1to1', 'gone']);
      expect(disks[0].state, MountState.mounted);
      expect(disks[0].detail, '/dev/sdb1 ext4');
      expect(disks[1].state, MountState.notMounted);
      expect(disks[2].state, MountState.missing);
    });

    test('without configuration the check says why', () async {
      final result = await run(dataDiskMountsScript('', etc: etc));
      expect(
        () => parseDataDiskMounts('${result.stdout}'),
        throwsA(
          isA<FormatException>().having(
            (e) => e.message,
            'message',
            contains('not configured'),
          ),
        ),
      );
      expect(
        () => parseDataDiskMounts('@@DISK|d1|/x|mounted|a b\n'),
        throwsFormatException,
      );
    });

    test('snapraid status runs with -c and its text is parsed', () async {
      await File('$etc/snapraid/omv-snapraid-example.conf').writeAsString('x');
      await program(
        'snapraid',
        'echo "args: \$*"\n'
            'echo "The oldest block was scrubbed 8 days ago, the median 3, the newest 0."\n'
            'echo "3% of the array is not scrubbed."',
      );
      final result = await run(snapraidStatusScript('', etc: etc));
      final out = '${result.stdout}';
      expect(out, contains('args: -c $etc/snapraid/omv-snapraid-example.conf status'));
      expect(out, contains('@@EXIT:0'));
      final status = parseScrubStatus(out)!;
      expect(status.unscrubbedPercent, 3);
      expect(status.oldestDays, 8);
    });

    test('the forced sync reaches snapraid with --force-empty', () async {
      await File('$etc/snapraid/omv-snapraid-example.conf').writeAsString('x');
      await program('snapraid', 'echo "args: \$*"');
      final result = await run(
        snapraidCommand(forceSyncCommand, '', etc: etc),
      );
      expect(
        '${result.stdout}'.trim(),
        'args: -c $etc/snapraid/omv-snapraid-example.conf --force-empty sync',
      );
    });
  }, skip: _hasShell() ? false : 'no POSIX shell here');
}
