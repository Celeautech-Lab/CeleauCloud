import 'dart:convert';

import 'package:celeau_cloud/core/utils/format.dart';
import 'package:celeau_cloud/providers/activity_provider.dart';
import 'package:celeau_cloud/providers/backup_provider.dart';
import 'package:celeau_cloud/providers/transfers_provider.dart';
import 'package:celeau_cloud/services/activity/transfer_activity.dart';
import 'package:celeau_cloud/services/cloud/cloud_backend.dart';
import 'package:celeau_cloud/services/power/auto_shutdown.dart';
import 'package:celeau_cloud/services/power/shutdown_guard.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fakes/fake_filebrowser.dart';

TransferTask _task(
  int id,
  TransferDirection direction, {
  int total = 0,
  int done = 0,
  TransferStatus status = TransferStatus.running,
}) => TransferTask(
  id: id,
  title: 'a-name-that-must-never-leave-the-device-$id.bin',
  direction: direction,
  token: CancelToken(),
  totalBytes: total,
  doneBytes: done,
  status: status,
);

void main() {
  group('the signal', () {
    test('holds numbers only, never a file name', () {
      final json = const TransferActivity(
        user: 'marie',
        device: 'phone',
        kind: ActivityKind.upload,
        filesRemaining: 37,
        bytesRemaining: 1288490188,
      ).toJson(now: DateTime.utc(2030, 1, 2, 3, 4, 5));
      expect(json, {
        'user': 'marie',
        'device': 'phone',
        'kind': 'upload',
        'files_remaining': 37,
        'bytes_remaining': 1288490188,
        'updated': '2030-01-02T03:04:05.000Z',
      });
    });

    test('is read back, and anything else is not a signal', () {
      final back = TransferActivity.tryDecode(
        const TransferActivity(
          user: 'marie',
          device: 'phone',
          kind: ActivityKind.backup,
          filesRemaining: 3,
        ).encode(),
      )!;
      expect(back.kind, ActivityKind.backup);
      expect(back.filesRemaining, 3);
      expect(back.bytesRemaining, isNull);
      for (final bad in ['', 'nope', '[]', '{"kind":"x","user":"a"}', '{"kind":"upload"}']) {
        expect(TransferActivity.tryDecode(utf8.encode(bad)), isNull, reason: bad);
      }
    });

    test('is said in one sentence', () {
      String say(TransferActivity a) => a.describe(formatBytes: formatBytes);
      expect(
        say(
          const TransferActivity(
            user: 'marie',
            device: 'phone',
            kind: ActivityKind.upload,
            filesRemaining: 37,
            bytesRemaining: 1200000000,
          ),
        ),
        'Marie (phone) is still uploading 37 files (1.1 GB left).',
      );
      expect(
        say(
          const TransferActivity(
            user: 'paul',
            device: 'computer',
            kind: ActivityKind.usb,
          ),
        ),
        'Paul (computer) is still importing from a USB drive.',
      );
      expect(
        const TransferActivity(
          user: 'marie',
          device: '',
          kind: ActivityKind.upload,
        ).shortSentence,
        'Marie is uploading',
      );
    });
  });

  group('what this device reports', () {
    TransferActivity? now({
      List<TransferTask> transfers = const [],
      BackupState backup = const BackupState(),
      int usb = 0,
    }) => activityNow(
      user: 'marie',
      device: 'phone',
      transfers: transfers,
      backup: backup,
      usbRunning: usb,
    );

    test('nothing running, nothing reported', () {
      expect(now(), isNull);
      expect(
        now(
          transfers: [
            _task(1, TransferDirection.upload, status: TransferStatus.done),
            _task(2, TransferDirection.upload, status: TransferStatus.failed),
            _task(3, TransferDirection.upload, status: TransferStatus.cancelled),
          ],
        ),
        isNull,
      );
    });

    test('counts the files and bytes left of the active transfers', () {
      final activity = now(
        transfers: [
          _task(1, TransferDirection.upload, total: 1000, done: 400),
          _task(2, TransferDirection.upload, total: 500, status: TransferStatus.queued),
          _task(3, TransferDirection.upload, total: 10, done: 10, status: TransferStatus.done),
        ],
      )!;
      expect(activity.kind, ActivityKind.upload);
      expect(activity.filesRemaining, 2);
      expect(activity.bytesRemaining, 1100);
      // The names of the files appear nowhere.
      expect(jsonEncode(activity.toJson()), isNot(contains('never-leave')));
    });

    test('the most telling kind wins', () {
      expect(
        now(
          transfers: [_task(1, TransferDirection.download, total: 5)],
          backup: const BackupState(running: true, total: 10, done: 4),
        )!.kind,
        ActivityKind.backup,
      );
      expect(
        now(
          transfers: [
            _task(1, TransferDirection.download),
            _task(2, TransferDirection.upload),
          ],
          usb: 1,
        )!.kind,
        ActivityKind.upload,
      );
      expect(now(usb: 1)!.kind, ActivityKind.usb);
      expect(now(usb: 1)!.filesRemaining, isNull);
      expect(now(transfers: [_task(1, TransferDirection.download)])!.kind, ActivityKind.download);
    });

    test('a backup counts its photos left', () {
      final a = now(backup: const BackupState(running: true, total: 10, done: 4))!;
      expect(a.filesRemaining, 6);
    });
  });

  group('on the server', () {
    late FakeFileBrowser server;
    late CloudBackend admin;
    var clock = DateTime.utc(2030, 1, 1, 12);

    setUp(() async {
      clock = DateTime.utc(2030, 1, 1, 12);
      server = await FakeFileBrowser.start();
      server.now = () => clock;
      admin = server.adminClient();
      server.mkdirs('/users/marie');
      server.mkdirs('/users/paul');
    });

    tearDown(() async {
      admin.close();
      await server.close();
    });

    test('written while it runs, taken down when it ends', () async {
      final signal = ActivitySignal(admin, '/users/marie');
      await signal.update(
        const TransferActivity(user: 'marie', device: 'phone', kind: ActivityKind.upload),
      );
      expect(signal.isWritten, isTrue);
      expect(server.exists('/users/marie/.celeau/activity.json'), isTrue);
      await signal.update(null);
      expect(signal.isWritten, isFalse);
      expect(server.exists('/users/marie/.celeau/activity.json'), isFalse);
      // Taking down what is not there is not an error.
      await signal.update(null);
    });

    test('an administrator sees the fresh signals and no others', () async {
      server.putFile(
        '/users/marie/.celeau/activity.json',
        const TransferActivity(
          user: 'marie',
          device: 'phone',
          kind: ActivityKind.upload,
          filesRemaining: 37,
          bytesRemaining: 1200000000,
        ).encode(),
        modified: clock.subtract(const Duration(seconds: 40)),
      );
      // A phone that died during a transfer: its signal went stale.
      server.putFile(
        '/users/paul/.celeau/activity.json',
        const TransferActivity(
          user: 'paul',
          device: 'computer',
          kind: ActivityKind.download,
        ).encode(),
        modified: clock.subtract(const Duration(minutes: 10)),
      );
      final found = await readActiveTransfers(admin, [
        '/',
        '/users/marie',
        '/users/paul',
        '/users/nobody',
      ]);
      expect(found.map((t) => t.account), ['marie']);
      expect(found.single.activity.filesRemaining, 37);
    });

    test('freshness is the server\'s date, not the one written inside', () async {
      server.putFile(
        '/users/marie/.celeau/activity.json',
        utf8.encode(
          jsonEncode({
            'user': 'marie',
            'kind': 'upload',
            // A phone whose clock is far off says it is fresh.
            'updated': clock.toIso8601String(),
          }),
        ),
        modified: clock.subtract(const Duration(hours: 3)),
      );
      expect(await readActiveTransfers(admin, ['/users/marie']), isEmpty);
    });

    test('a file dated in the future is no transfer', () async {
      server.putFile(
        '/users/marie/.celeau/activity.json',
        const TransferActivity(user: 'marie', device: '', kind: ActivityKind.upload).encode(),
        modified: clock.add(const Duration(hours: 5)),
      );
      expect(await readActiveTransfers(admin, ['/users/marie']), isEmpty);
    });

    test('a damaged signal is ignored', () async {
      server.putFile(
        '/users/marie/.celeau/activity.json',
        '{not json',
        modified: clock,
      );
      expect(await readActiveTransfers(admin, ['/users/marie']), isEmpty);
    });

    test('the homes to look in: everyone\'s and the administrator\'s', () async {
      final users = await admin.listUsers();
      final homes = activityHomes(users: users, ownHome: '/');
      expect(homes.first, '/');
      expect(homes, contains('/users/${FakeFileBrowser.adminName}'));
    });
  });

  group('before shutting the NAS down', () {
    test('the network rate is read, anything else is not', () {
      expect(parseNetworkRate('@@RATE 12582912\n'), 12582912);
      expect(parseNetworkRate('noise\n@@RATE 0\n'), 0);
      expect(parseNetworkRate('@@RATE -5\n'), isNull);
      expect(parseNetworkRate(''), isNull);
    });

    test('says who transfers, or that something unknown does', () {
      final marie = ActiveTransfer(
        'marie',
        const TransferActivity(
          user: 'marie',
          device: 'phone',
          kind: ActivityKind.upload,
          filesRemaining: 37,
          bytesRemaining: 1200000000,
        ),
      );
      final signalled = ShutdownCheck(transfers: [marie], bytesPerSecond: 99 << 20);
      expect(signalled.busy, isTrue);
      expect(signalled.unknownTraffic, isFalse);
      expect(signalled.messages(formatBytes: formatBytes), [
        'Marie (phone) is still uploading 37 files (1.1 GB left).',
      ]);

      final unknown = const ShutdownCheck(bytesPerSecond: 12 << 20);
      expect(unknown.busy, isTrue);
      expect(
        unknown.messages(formatBytes: formatBytes).single,
        'Heavy network activity (12.0 MB/s) from an unknown source (web interface?).',
      );
      expect(const ShutdownCheck(bytesPerSecond: 100 << 10).busy, isFalse);
      expect(const ShutdownCheck().busy, isFalse);
    });

    test('goes ahead after two quiet minutes, and a transfer restarts them', () {
      final tracker = QuietTracker();
      var t = DateTime.utc(2030, 1, 1, 12);
      expect(tracker.scan(busy: true, now: t), isNull);
      t = t.add(const Duration(minutes: 1));
      expect(tracker.scan(busy: false, now: t), const Duration(minutes: 2));
      t = t.add(const Duration(seconds: 90));
      expect(tracker.scan(busy: false, now: t), const Duration(seconds: 30));
      // A signal again: the count starts over.
      t = t.add(const Duration(seconds: 10));
      expect(tracker.scan(busy: true, now: t), isNull);
      t = t.add(const Duration(seconds: 10));
      expect(tracker.scan(busy: false, now: t), const Duration(minutes: 2));
      t = t.add(const Duration(minutes: 2, seconds: 1));
      expect(tracker.scan(busy: false, now: t), Duration.zero);
    });
  });

  group('the auto shutdown on screen', () {
    AutoShutdown parse(String status, {String conf = ''}) => AutoShutdown.parse(
      '@@CONF\nENABLED=1\nIDLE_MINUTES=20\n$conf@@TIMER\nactive\n'
      '@@STATUS\n$status@@END\n',
    );

    test('Waiting: Marie is uploading', () {
      final s = parse('state=busy\nreasons=transfer:marie\nremaining_seconds=1200\n');
      expect(s.reasons, ['transfer:marie']);
      expect(
        s.describe(transfers: {'marie': 'Marie is uploading'}),
        'Waiting: Marie is uploading',
      );
      // Without the detail, it still says whose.
      expect(s.label, 'Waiting: a transfer of marie');
      final mixed = parse('state=busy\nreasons=transfer:marie network\nremaining_seconds=1\n');
      expect(
        mixed.describe(transfers: {'marie': 'Marie is uploading'}),
        'Kept on by Marie is uploading, network traffic',
      );
    });

    test('Disabled, countdown, and test mode', () {
      expect(
        AutoShutdown.parse(
          '@@CONF\nENABLED=0\nIDLE_MINUTES=20\n@@TIMER\nactive\n@@STATUS\n@@END\n',
        ).label,
        'Disabled',
      );
      expect(
        parse('state=idle\nreasons=\nremaining_seconds=610\n').label,
        'Auto shutdown in 11 min',
      );
      final test = parse(
        'state=idle\nreasons=\nremaining_seconds=610\n',
        conf: 'DRY_RUN=1\n',
      );
      expect(test.dryRun, isTrue);
      expect(test.label, 'Test mode (dry run): would shut down in 11 min');
    });

    test('the write commands touch only the keys they name', () {
      expect(autoShutdownWriteCommand(30, dryRun: true), contains('ENABLED=1 IDLE_MINUTES=30 DRY_RUN=1'));
      final test = autoShutdownDryRunCommand(false);
      expect(test, contains('for kv in DRY_RUN=0;'));
      expect(test, isNot(contains('ENABLED')));
      expect(test, isNot(contains('IDLE_MINUTES')));
    });
  });
}
