import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../services/health/alert_book.dart';
import 'core_providers.dart';
import 'health_provider.dart';
import 'session_provider.dart';
import 'sync_provider.dart';

const _storeKey = 'alerts_v1';

/// The Alerts tab (administrators): kept on this device, 90 days.
final alertsProvider = NotifierProvider<AlertsNotifier, AlertBook>(
  AlertsNotifier.new,
);

class AlertsNotifier extends Notifier<AlertBook> {
  @override
  AlertBook build() =>
      AlertBook.decode(ref.read(sharedPreferencesProvider).getString(_storeKey));

  void _set(AlertBook book) {
    state = book;
    ref.read(sharedPreferencesProvider).setString(_storeKey, book.encode());
  }

  /// What the checks found; null = not checked this time.
  void ingest({
    List<AlertCandidate>? conditions,
    List<AlertCandidate> events = const [],
  }) => _set(
    state.update(
      now: DateTime.now(),
      conditions: conditions,
      events: events,
    ),
  );

  /// Something that happened in the app (a failed Express Sync, a wake that
  /// got no answer): never lost, even if the page is not open. Ignored for
  /// accounts that are not administrators.
  void record({
    required String origin,
    required String message,
    AlertSeverity severity = AlertSeverity.warning,
  }) {
    if (!ref.read(isAdminProvider)) return;
    final now = DateTime.now().toUtc();
    ingest(
      events: [
        AlertCandidate(
          key: 'app|${now.microsecondsSinceEpoch}|$origin',
          origin: origin,
          message: message,
          severity: severity,
          at: now,
        ),
      ],
    );
  }

  void markRead(String key, {bool read = true}) =>
      _set(state.markRead(key, read: read));

  void markAllRead() => _set(state.markAllRead());
}

/// Unread alerts: the badge of the menu.
final unreadAlertsProvider = Provider<int>((ref) {
  if (!ref.watch(isAdminProvider)) return 0;
  return ref.watch(alertsProvider.select((b) => b.unread));
});

/// Keeps the list up to date: watched by the shell. Every NAS health check
/// (and so every read of the night journal) feeds it.
final alertsFeedProvider = Provider<void>((ref) {
  if (!ref.watch(isAdminProvider)) return;
  void feed() {
    final health = ref.read(healthProvider).value;
    final journal = ref.read(syncJournalProvider).value;
    final events = journal == null
        ? const <AlertCandidate>[]
        : eventsOfJournal(journal.runs, journal.clock);
    if (health == null && events.isEmpty) return;
    ref
        .read(alertsProvider.notifier)
        .ingest(
          conditions: health == null ? null : conditionsOf(health),
          events: events,
        );
  }

  ref.listen(healthProvider, (_, _) => Future(feed), fireImmediately: true);
  ref.listen(syncJournalProvider, (_, _) => Future(feed));
});
