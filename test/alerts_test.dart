import 'package:celeau_cloud/services/health/alert_book.dart';
import 'package:celeau_cloud/services/health/health.dart';
import 'package:celeau_cloud/services/parity/sync_log.dart';
import 'package:flutter_test/flutter_test.dart';

AlertCandidate cond(String key, [String message = 'm']) =>
    AlertCandidate(key: key, origin: 'Disk space', message: message);

void main() {
  final t0 = DateTime.utc(2030, 1, 10, 12);

  group('events', () {
    test('are added once, with their own time, unread', () {
      final event = AlertCandidate(
        key: 'e1',
        origin: 'Night sync',
        message: 'failed',
        at: DateTime.utc(2030, 1, 9, 3),
      );
      var book = const AlertBook().update(now: t0, events: [event]);
      expect(book.entries.single.at, DateTime.utc(2030, 1, 9, 3));
      expect(book.unread, 1);
      book = book.markRead('e1').update(now: t0, events: [event]);
      expect(book.entries, hasLength(1));
      expect(book.unread, 0, reason: 'seen again, not raised again');
    });

    test('older than 90 days are never added, and old ones are dropped', () {
      final old = AlertCandidate(
        key: 'old',
        origin: 'x',
        message: 'm',
        at: t0.subtract(const Duration(days: 91)),
      );
      var book = const AlertBook().update(now: t0, events: [old]);
      expect(book.entries, isEmpty);
      final recent = AlertCandidate(
        key: 'r',
        origin: 'x',
        message: 'm',
        at: t0.subtract(const Duration(days: 80)),
      );
      book = book.update(now: t0, events: [recent]);
      expect(book.entries, hasLength(1));
      book = book.update(now: t0.add(const Duration(days: 20)));
      expect(book.entries, isEmpty);
    });

    test('newest first', () {
      final book = const AlertBook().update(
        now: t0,
        events: [
          AlertCandidate(key: 'a', origin: 'x', message: '1', at: DateTime.utc(2030, 1, 1)),
          AlertCandidate(key: 'b', origin: 'x', message: '2', at: DateTime.utc(2030, 1, 5)),
        ],
      );
      expect(book.entries.map((e) => e.key), ['b', 'a']);
    });
  });

  group('conditions', () {
    test('raised once, updated while they last', () {
      var book = const AlertBook().update(now: t0, conditions: [cond('d', '93% full')]);
      expect(book.unread, 1);
      book = book.markRead('d').update(
        now: t0.add(const Duration(hours: 2)),
        conditions: [cond('d', '94% full')],
      );
      expect(book.entries.single.message, '94% full');
      expect(book.unread, 0, reason: 'less than a day: still quiet');
    });

    test('a persisting one comes back unread after a day', () {
      var book = const AlertBook().update(now: t0, conditions: [cond('d')]);
      book = book.markRead('d');
      book = book.update(
        now: t0.add(const Duration(hours: 25)),
        conditions: [cond('d')],
      );
      expect(book.unread, 1);
      expect(book.entries.single.at, t0.add(const Duration(hours: 25)));
    });

    test('one that went away and returns is a new unread entry', () {
      var book = const AlertBook().update(now: t0, conditions: [cond('d')]);
      book = book.markRead('d');
      book = book.update(now: t0.add(const Duration(hours: 1)), conditions: []);
      expect(book.active, isEmpty);
      expect(book.entries, hasLength(1), reason: 'history stays');
      book = book.update(
        now: t0.add(const Duration(hours: 2)),
        conditions: [cond('d')],
      );
      expect(book.unread, 1);
    });

    test('null means not checked: nothing is deactivated', () {
      var book = const AlertBook().update(now: t0, conditions: [cond('d')]);
      book = book.update(
        now: t0.add(const Duration(days: 2)),
        events: const [],
      );
      expect(book.active, {'d'});
    });
  });

  test('read, unread and all read; the book survives storage', () {
    var book = const AlertBook().update(now: t0, conditions: [cond('a'), cond('b')]);
    book = book.markRead('a');
    expect(book.unread, 1);
    book = book.markRead('a', read: false);
    expect(book.unread, 2);
    book = book.markAllRead();
    expect(book.unread, 0);
    final again = AlertBook.decode(book.encode());
    expect(again.entries.map((e) => e.key).toSet(), {'a', 'b'});
    expect(again.active, {'a', 'b'});
    expect(again.unread, 0);
    expect(AlertBook.decode('not json').entries, isEmpty);
    expect(AlertBook.decode(null).entries, isEmpty);
  });

  group('sources', () {
    test('the same problem keeps its key when only the numbers change', () {
      expect(
        alertKey('Disk space', '/srv is 93% full.'),
        alertKey('Disk space', '/srv is 94% full.'),
      );
      expect(alertOrigin('/srv is 93% full.'), 'Disk space');
      expect(alertOrigin('Disk sda fails its SMART test.'), 'SMART');
      expect(alertOrigin('The last USB backup was 40 days ago'), 'USB backup');
    });

    test('a failed night sync is an event, not also a condition', () {
      final conditions = conditionsOf(const [
        HealthAlert('The sync of 2030-01-09 03:00 failed (2).'),
        HealthAlert('/srv is 93% full.', critical: true),
      ]);
      expect(conditions.map((c) => c.origin), ['Disk space']);
      expect(conditions.single.severity, AlertSeverity.critical);
    });

    // 'serveur injoignable' is the French wording of the 3.0 script, kept on
    // purpose: journals written by 3.0 must still be understood.
    test('the journal gives dated events, found even after nights with the app closed', () {
      final runs = parseSyncLog('''
=== 2030-01-08 03:00:01 start ===
sync FAILED (serveur injoignable)
=== 2030-01-08 03:15:00 end ===
=== 2030-01-09 03:00:01 start ===
sync OK
scrub FAILED (3)
smart WARNING sda 197 Current_Pending_Sector = 2
disk FULL /srv/pool 93
=== 2030-01-09 03:40:00 end ===
=== 2030-01-10 03:00:01 start ===
sync OK
scrub OK
=== 2030-01-10 03:30:00 end ===
''');
      final events = eventsOfJournal(runs, const PiClock(Duration(hours: 1)));
      expect(events.map((e) => e.origin), [
        'NAS unreachable',
        'Night scrub',
        'SMART',
        'Disk space',
      ]);
      expect(events.first.severity, AlertSeverity.critical);
      expect(events.first.at, DateTime.utc(2030, 1, 8, 2, 0, 1));
      expect(events[2].message, contains('sda'));
      expect(events[3].message, '/srv/pool is 93% full.');
      // Read twice: still four.
      var book = const AlertBook().update(now: t0, events: events);
      book = book.update(now: t0, events: events);
      expect(book.entries, hasLength(4));
    });

    test('an unreachable NAS is known in the old and the new wording', () {
      for (final wording in ['server unreachable', 'serveur injoignable']) {
        final runs = parseSyncLog(
          '=== 2030-01-08 03:00:01 start ===\n'
          'sync FAILED ($wording)\n'
          '=== 2030-01-08 03:15:00 end ===\n',
        );
        expect(runs.single.events.single.code, serverUnreachableCode);
        final event = eventsOfJournal(runs, const PiClock(Duration.zero)).single;
        expect(event.origin, 'NAS unreachable');
        expect(event.severity, AlertSeverity.critical);
      }
    });

    test('a disk that could not be read is an alert, not silence', () {
      final runs = parseSyncLog('''
=== 2030-01-09 03:00:01 start ===
sync OK
disk UNREADABLE /srv/pool
smart UNREADABLE sdb
=== 2030-01-09 03:40:00 end ===
''');
      final events = eventsOfJournal(runs, const PiClock(Duration.zero));
      expect(events.map((e) => (e.origin, e.message)), [
        ('Disk space', '/srv/pool could not be read: its free space is unknown.'),
        ('SMART', 'Disk sdb could not be read: its health is unknown.'),
      ]);
      expect(events.last.severity, AlertSeverity.critical);
      var book = const AlertBook().update(now: t0, events: events);
      book = book.update(now: t0, events: events);
      expect(book.entries, hasLength(2));
    });
  });
}
