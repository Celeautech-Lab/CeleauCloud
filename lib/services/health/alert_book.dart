/// The Alerts tab: a dated, persistent list of the problems of the NAS and the
/// Raspberry Pi. Pure logic; storage and refreshing are in the providers.
///
/// Two kinds of entries:
/// * **events**: something that happened at a known time (a failed night sync
///   in the journal, a failed Express Sync). Added once, whenever it is
///   discovered, even long after (the app was closed that night);
/// * **conditions**: something that is true now (a disk 93 % full, a sync that
///   is late). Added when it starts being true. While it stays true it keeps
///   its entry, and a one marked read comes back **unread** after
///   [alertReraiseAfter], so that one click cannot silence a problem that is
///   still there.
library;

import 'dart:convert';

import 'health.dart';
import '../parity/synchro_log.dart';

/// How long an alert marked read stays quiet while its condition persists.
const alertReraiseAfter = Duration(hours: 24);

/// History kept.
const alertHistory = Duration(days: 90);

enum AlertSeverity { warning, critical }

/// A problem as found by a check, before it is in the book.
class AlertCandidate {
  const AlertCandidate({
    required this.key,
    required this.origin,
    required this.message,
    this.severity = AlertSeverity.warning,
    this.at,
  });

  /// Identity: an event is added once per key; a condition is one entry while
  /// its key keeps being reported.
  final String key;
  final String origin;
  final String message;
  final AlertSeverity severity;

  /// When it happened (events). Null for a condition.
  final DateTime? at;
}

class AlertEntry {
  const AlertEntry({
    required this.key,
    required this.origin,
    required this.message,
    required this.severity,
    required this.at,
    required this.condition,
    this.read = false,
  });

  final String key;
  final String origin;
  final String message;
  final AlertSeverity severity;

  /// Event time, or the time the condition was raised (again).
  final DateTime at;
  final bool condition;
  final bool read;

  AlertEntry copyWith({
    String? message,
    AlertSeverity? severity,
    DateTime? at,
    bool? read,
  }) => AlertEntry(
    key: key,
    origin: origin,
    message: message ?? this.message,
    severity: severity ?? this.severity,
    at: at ?? this.at,
    condition: condition,
    read: read ?? this.read,
  );

  Map<String, Object?> toJson() => {
    'key': key,
    'origin': origin,
    'message': message,
    'critical': severity == AlertSeverity.critical,
    'at': at.toUtc().toIso8601String(),
    'condition': condition,
    'read': read,
  };

  static AlertEntry? fromJson(Object? json) {
    if (json is! Map) return null;
    final at = DateTime.tryParse('${json['at']}');
    final key = json['key'];
    if (at == null || key is! String) return null;
    return AlertEntry(
      key: key,
      origin: '${json['origin'] ?? 'NAS'}',
      message: '${json['message'] ?? ''}',
      severity: json['critical'] == true
          ? AlertSeverity.critical
          : AlertSeverity.warning,
      at: at.toUtc(),
      condition: json['condition'] == true,
      read: json['read'] == true,
    );
  }
}

class AlertBook {
  const AlertBook([this.entries = const [], this.active = const {}]);

  /// Newest first.
  final List<AlertEntry> entries;

  /// Keys of the conditions reported by the last check.
  final Set<String> active;

  int get unread => entries.where((e) => !e.read).length;

  AlertBook _with(List<AlertEntry> list, [Set<String>? active]) {
    final sorted = [...list]..sort((a, b) => b.at.compareTo(a.at));
    return AlertBook(sorted, active ?? this.active);
  }

  /// The book after a check that found [conditions] (everything that is wrong
  /// now; null: not checked this time, the conditions stay as they are) and [events] (what happened, with its time). Entries older than
  /// [alertHistory] are dropped.
  AlertBook update({
    required DateTime now,
    List<AlertCandidate>? conditions,
    List<AlertCandidate> events = const [],
  }) {
    now = now.toUtc();
    final limit = now.subtract(alertHistory);
    final byKey = {for (final e in entries) e.key: e};

    for (final event in events) {
      final at = (event.at ?? now).toUtc();
      if (at.isBefore(limit) || byKey.containsKey(event.key)) continue;
      byKey[event.key] = AlertEntry(
        key: event.key,
        origin: event.origin,
        message: event.message,
        severity: event.severity,
        at: at,
        condition: false,
      );
    }

    final nowActive = <String>{};
    for (final c in conditions ?? const <AlertCandidate>[]) {
      nowActive.add(c.key);
      final old = byKey[c.key];
      if (old == null || !active.contains(c.key)) {
        // Starts being true (or true again): a new, unread entry.
        byKey[c.key] = AlertEntry(
          key: c.key,
          origin: c.origin,
          message: c.message,
          severity: c.severity,
          at: now,
          condition: true,
        );
      } else if (old.read && now.difference(old.at) >= alertReraiseAfter) {
        byKey[c.key] = old.copyWith(
          message: c.message,
          severity: c.severity,
          at: now,
          read: false,
        );
      } else {
        byKey[c.key] = old.copyWith(message: c.message, severity: c.severity);
      }
    }

    return _with([
      for (final e in byKey.values)
        if (!e.at.isBefore(limit)) e,
    ], conditions == null ? active : nowActive);
  }

  AlertBook markRead(String key, {bool read = true}) => _with([
    for (final e in entries) e.key == key ? e.copyWith(read: read) : e,
  ]);

  AlertBook markAllRead() => _with([
    for (final e in entries) e.copyWith(read: true),
  ]);

  String encode() => jsonEncode({
    'entries': [for (final e in entries) e.toJson()],
    'active': active.toList(),
  });

  static AlertBook decode(String? text) {
    if (text == null || text.isEmpty) return const AlertBook();
    try {
      final json = jsonDecode(text);
      if (json is! Map) return const AlertBook();
      return AlertBook(
        [
          for (final e in (json['entries'] as List? ?? const []))
            ?AlertEntry.fromJson(e),
        ],
        {for (final k in (json['active'] as List? ?? const [])) '$k'},
      );
    } catch (_) {
      return const AlertBook();
    }
  }
}

/// A stable key for a message that carries numbers (an age, a percentage):
/// the same problem keeps its key from one check to the next.
String alertKey(String origin, String message) =>
    '$origin|${message.replaceAll(RegExp(r'\d+'), '#')}';

/// Where a health message comes from, for the list.
String alertOrigin(String message) {
  final m = message.toLowerCase();
  if (m.contains('smart')) return 'SMART';
  if (m.contains('% full')) return 'Disk space';
  if (m.contains('temperature') || m.contains('°c')) return 'Temperature';
  if (m.contains('usb backup')) return 'USB backup';
  if (m.contains('cloud folder') || m.contains('filebrowser')) {
    return 'Cloud folder';
  }
  if (m.contains('scrub')) return 'Scrub';
  if (m.contains('sync')) return 'Sync';
  if (m.contains('quota')) return 'Quotas';
  if (m.contains('snapraid')) return 'SnapRAID';
  return 'NAS';
}

/// The conditions to report, from the alerts of the NAS health check. The
/// failure of a night sync is left out: its dated event says it better.
List<AlertCandidate> conditionsOf(List<HealthAlert> alerts) => [
  for (final a in alerts)
    if (!RegExp(r'^The sync of .* failed').hasMatch(a.message))
      AlertCandidate(
        key: alertKey(alertOrigin(a.message), a.message),
        origin: alertOrigin(a.message),
        message: a.message,
        severity: a.critical ? AlertSeverity.critical : AlertSeverity.warning,
      ),
];

/// The failures and warnings written by the night script: one dated event
/// each, whenever the journal is read (a night that happened with the app
/// closed is found at the next opening). [clock] turns the Pi's wall times
/// into instants.
List<AlertCandidate> eventsOfJournal(List<SynchroRun> runs, PiClock clock) {
  final events = <AlertCandidate>[];
  for (final run in runs) {
    final at = clock.instant(run.start);
    for (final e in run.events) {
      if (e.ok) continue;
      final stamp = run.start.toIso8601String();
      final code = e.code == null || e.code!.isEmpty ? '' : ' (${e.code})';
      switch (e.kind) {
        case SynchroKind.sync:
          final unreachable = (e.code ?? '').contains('injoignable');
          events.add(
            AlertCandidate(
              key: 'journal|$stamp|sync',
              origin: unreachable ? 'NAS unreachable' : 'Night sync',
              message: unreachable
                  ? 'The NAS did not answer after being woken: no sync that night.'
                  : 'The night sync failed$code.',
              severity: AlertSeverity.critical,
              at: at,
            ),
          );
        case SynchroKind.scrub:
          events.add(
            AlertCandidate(
              key: 'journal|$stamp|scrub',
              origin: 'Night scrub',
              message: 'The night scrub failed$code.',
              at: at,
            ),
          );
        case SynchroKind.smart:
          events.add(
            AlertCandidate(
              key:
                  'journal|$stamp|smart|${e.subject}|'
                  '${e.unreadable ? 'UNREADABLE' : e.detail}',
              origin: 'SMART',
              message: e.unreadable
                  ? 'Disk ${e.subject} could not be read: its health is unknown.'
                  : 'Disk ${e.subject}: ${e.detail}'.trim(),
              severity: AlertSeverity.critical,
              at: at,
            ),
          );
        case SynchroKind.disk:
          events.add(
            AlertCandidate(
              key: 'journal|$stamp|disk|${e.subject}',
              origin: 'Disk space',
              message: e.unreadable
                  ? '${e.subject} could not be read: its free space is unknown.'
                  : '${e.subject} is ${e.detail}% full.',
              at: at,
            ),
          );
      }
    }
  }
  return events;
}
