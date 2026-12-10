/// Alerts drawn from the night script's journal and from `snapraid status`.
library;

import '../parity/synchro_log.dart';
import '../snapraid/snapraid_status.dart';
import 'health.dart';

/// Default limits, adjustable in the settings.
abstract final class SyncLimits {
  static const syncMaxAgeHours = 48;
  static const scrubMaxAgeDays = 30;
}

String _ago(Duration d) {
  if (d.inHours < 48) return '${d.inHours} h';
  return '${d.inDays} days';
}

String _wall(DateTime wall) {
  String two(int v) => v.toString().padLeft(2, '0');
  return '${wall.year}-${two(wall.month)}-${two(wall.day)} '
      '${two(wall.hour)}:${two(wall.minute)}';
}

/// The last sync is too old, or the last one failed. [now] is an instant.
List<HealthAlert> syncAlerts({
  required SynchroSummary summary,
  required PiClock clock,
  required DateTime now,
  int maxAgeHours = SyncLimits.syncMaxAgeHours,
}) {
  final alerts = <HealthAlert>[];
  final ok = summary.lastSyncOk;
  if (ok == null) {
    alerts.add(
      const HealthAlert('No successful sync is recorded in the sync log.'),
    );
  } else {
    final age = now.toUtc().difference(clock.instant(ok.at));
    if (age > Duration(hours: maxAgeHours)) {
      alerts.add(
        HealthAlert(
          'The last successful sync was ${_ago(age)} ago '
          '(${_wall(ok.at)}); the limit is $maxAgeHours h.',
          critical: age > const Duration(days: 7),
        ),
      );
    }
  }
  final failure = summary.lastSyncFailure;
  if (summary.syncFailureIsCurrent && failure != null) {
    alerts.add(
      HealthAlert(
        'The sync of ${_wall(failure.at)} failed'
        '${failure.code == null || failure.code!.isEmpty ? '' : ' (${failure.code})'}.',
      ),
    );
  }
  return alerts;
}

/// Nothing checked for [maxDays] days. A scrub is known from the journal
/// ([lastScrubOk], an instant) or, failing that, from the age of the least
/// checked block in `snapraid status`.
List<HealthAlert> scrubAlerts({
  ScrubStatus? status,
  DateTime? lastScrubOk,
  required DateTime now,
  int maxDays = SyncLimits.scrubMaxAgeDays,
}) {
  if (lastScrubOk != null &&
      now.toUtc().difference(lastScrubOk.toUtc()) <= Duration(days: maxDays)) {
    return const [];
  }
  final oldest = status?.oldestDays;
  if (oldest != null && oldest <= maxDays) return const [];
  if (lastScrubOk == null && (status == null || !status.known)) {
    // Neither the journal nor SnapRAID says anything: not enough to claim.
    return const [];
  }
  final since = lastScrubOk == null
      ? 'No scrub is recorded in the sync log'
      : 'The last scrub was ${_ago(now.toUtc().difference(lastScrubOk.toUtc()))} ago';
  final blocks = oldest == null
      ? ''
      : ' SnapRAID reports blocks last checked $oldest days ago.';
  return [
    HealthAlert(
      '$since.$blocks The data is not being verified (limit: $maxDays days).',
    ),
  ];
}
