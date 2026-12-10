/// `synchro.log`, the journal of the night script of the Raspberry Pi
/// (`server/pi/synchro_nuit.sh`).
///
/// One run per night, between two marker lines (times are the Pi's local
/// time):
///
/// ```
/// === 2026-12-07 03:00:01 start ===
/// sync OK                       (or: sync FAILED (<code>))
/// scrub OK                      (or: scrub FAILED (<code>)), once a week
/// smart WARNING sda 197 Current_Pending_Sector = 2
/// disk FULL /srv/mergerfs/pool 93
/// smart UNREADABLE sdb          (no verdict from smartctl)
/// disk UNREADABLE /srv/data2    (no answer from df)
/// === 2026-12-07 03:42:11 end ===
/// ```
///
/// Any other line (SnapRAID's own output, for instance) is ignored.
library;

/// The exact format, as shown in the app and in docs/guide/02-raspberry-pi.md.
const synchroLogFormatHelp =
    '''
=== YYYY-MM-DD HH:MM:SS start ===
sync OK
sync FAILED (<code>)
scrub OK
scrub FAILED (<code>)
smart WARNING <disk> <detail>
smart UNREADABLE <disk>
disk FULL <mount point> <percent>
disk UNREADABLE <mount point>
=== YYYY-MM-DD HH:MM:SS end ===''';

/// What a line of the log reports.
enum SynchroKind { sync, scrub, smart, disk }

class SynchroEvent {
  const SynchroEvent({
    required this.kind,
    required this.ok,
    required this.at,
    this.code,
    this.subject = '',
    this.detail = '',
    this.unreadable = false,
  });

  final SynchroKind kind;

  /// `sync OK` and `scrub OK`; false for a failure, a warning, a full disk or
  /// one that could not be read.
  final bool ok;

  /// The `smart` or `disk` [subject] could not be read: nothing is known of it.
  final bool unreadable;

  /// Start of the run that wrote it (Pi wall clock, see [SynchroRun.start]).
  final DateTime at;

  /// What follows `FAILED`, between parentheses: a number, or a few words
  /// (`serveur injoignable`).
  final String? code;

  /// The disk (`smart`) or the mount point (`disk`).
  final String subject;

  /// The rest of a `smart` line, or the percentage of a `disk` line.
  final String detail;
}

class SynchroRun {
  const SynchroRun({required this.start, this.end, this.events = const []});

  /// Wall clock of the Pi as written in the log, carried by a UTC [DateTime]
  /// so it does not depend on the time zone of this device: convert with
  /// [PiClock.instant] before comparing it with the present.
  final DateTime start;
  final DateTime? end;
  final List<SynchroEvent> events;
}

/// The Pi's UTC offset, to turn the wall-clock times of its log into instants.
class PiClock {
  const PiClock(this.offset);

  final Duration offset;

  /// From the output of `date +%z` (`+0100`, `-0530`).
  static PiClock? parse(String text) {
    final m = RegExp(r'^([+-])(\d\d)(\d\d)$').firstMatch(text.trim());
    if (m == null) return null;
    final minutes = int.parse(m[2]!) * 60 + int.parse(m[3]!);
    return PiClock(Duration(minutes: m[1] == '-' ? -minutes : minutes));
  }

  /// The instant (UTC) of a wall-clock time written by the Pi.
  DateTime instant(DateTime wall) => wall.subtract(offset);
}

final _marker = RegExp(
  r'^=== (\d{4})-(\d\d)-(\d\d) (\d\d):(\d\d):(\d\d) (start|end) ===\s*$',
);
final _outcome = RegExp(r'\b(sync|scrub) (OK|FAILED)\b(?:\s*\((.*?)\))?');
final _smart = RegExp(r'^smart (WARNING|CRITICAL|FAILED) (\S+)\s*(.*)$');
final _disk = RegExp(r'^disk FULL (\S+) (\d+)\s*%?');
final _unreadable = RegExp(r'^(smart|disk) UNREADABLE (\S+)');

/// The runs of [log], oldest first. Lines before the first `start` marker are
/// ignored: they belong to a run whose beginning was cut off.
List<SynchroRun> parseSynchroLog(String log) {
  final runs = <SynchroRun>[];
  DateTime? start;
  DateTime? end;
  var events = <SynchroEvent>[];

  void close() {
    if (start != null) {
      runs.add(SynchroRun(start: start!, end: end, events: events));
    }
    start = null;
    end = null;
    events = <SynchroEvent>[];
  }

  for (final raw in log.replaceAll('\r', '').split('\n')) {
    final line = raw.trim();
    final marker = _marker.firstMatch(line);
    if (marker != null) {
      final time = DateTime.utc(
        int.parse(marker[1]!),
        int.parse(marker[2]!),
        int.parse(marker[3]!),
        int.parse(marker[4]!),
        int.parse(marker[5]!),
        int.parse(marker[6]!),
      );
      if (marker[7] == 'start') {
        close();
        start = time;
      } else if (start != null) {
        end = time;
      }
      continue;
    }
    final at = start;
    if (at == null) continue;
    final unreadable = _unreadable.firstMatch(line);
    if (unreadable != null) {
      events.add(
        SynchroEvent(
          kind: unreadable[1] == 'smart' ? SynchroKind.smart : SynchroKind.disk,
          ok: false,
          at: at,
          subject: unreadable[2]!,
          unreadable: true,
        ),
      );
      continue;
    }
    final smart = _smart.firstMatch(line);
    if (smart != null) {
      events.add(
        SynchroEvent(
          kind: SynchroKind.smart,
          ok: false,
          at: at,
          subject: smart[2]!,
          detail: '${smart[1]} ${smart[3]}'.trim(),
        ),
      );
      continue;
    }
    final disk = _disk.firstMatch(line);
    if (disk != null) {
      events.add(
        SynchroEvent(
          kind: SynchroKind.disk,
          ok: false,
          at: at,
          subject: disk[1]!,
          detail: disk[2]!,
        ),
      );
      continue;
    }
    final outcome = _outcome.firstMatch(line);
    if (outcome != null) {
      events.add(
        SynchroEvent(
          kind: outcome[1] == 'sync' ? SynchroKind.sync : SynchroKind.scrub,
          ok: outcome[2] == 'OK',
          at: at,
          code: outcome[2] == 'OK' ? null : outcome[3]?.trim(),
        ),
      );
    }
  }
  close();
  return runs;
}

/// What the SnapRAID page shows about the night script.
class SynchroSummary {
  const SynchroSummary({
    this.lastSyncOk,
    this.lastSyncFailure,
    this.lastScrubOk,
    this.lastScrubFailure,
  });

  final SynchroEvent? lastSyncOk;
  final SynchroEvent? lastSyncFailure;
  final SynchroEvent? lastScrubOk;
  final SynchroEvent? lastScrubFailure;

  /// The last failure is only worth showing while no later run succeeded.
  bool get syncFailureIsCurrent =>
      lastSyncFailure != null &&
      (lastSyncOk == null || lastSyncFailure!.at.isAfter(lastSyncOk!.at));
}

SynchroSummary summarizeSynchro(List<SynchroRun> runs) {
  SynchroEvent? syncOk, syncFailure, scrubOk, scrubFailure;
  for (final run in runs) {
    for (final e in run.events) {
      switch ((e.kind, e.ok)) {
        case (SynchroKind.sync, true):
          syncOk = e;
        case (SynchroKind.sync, false):
          syncFailure = e;
        case (SynchroKind.scrub, true):
          scrubOk = e;
        case (SynchroKind.scrub, false):
          scrubFailure = e;
        case _:
          break;
      }
    }
  }
  return SynchroSummary(
    lastSyncOk: syncOk,
    lastSyncFailure: syncFailure,
    lastScrubOk: scrubOk,
    lastScrubFailure: scrubFailure,
  );
}
