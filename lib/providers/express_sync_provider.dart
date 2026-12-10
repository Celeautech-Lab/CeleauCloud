import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data/models/log_entry.dart';
import '../services/ssh/ssh_errors.dart';
import '../services/wake/wake_service.dart';
import '../services/health/alert_book.dart';
import 'alerts_provider.dart';
import 'log_provider.dart';
import 'wake_provider.dart';

/// What is known of the sync the Raspberry Pi runs for "Express Sync".
class ExpressSync {
  const ExpressSync({this.requesting = false, this.status});

  /// The request is on its way.
  final bool requesting;

  /// Null while unknown.
  final SyncStatus? status;

  bool get running => status?.state == SyncState.running;
}

/// How often a running sync is followed.
final syncPollIntervalProvider = Provider<Duration>(
  (ref) => const Duration(seconds: 10),
);

final expressSyncProvider = NotifierProvider<ExpressSyncNotifier, ExpressSync>(
  ExpressSyncNotifier.new,
);

class ExpressSyncNotifier extends Notifier<ExpressSync> {
  /// After this many silent answers in a row, the state is unknown again.
  static const _patience = 6;

  Timer? _timer;
  int _silent = 0;

  /// Changes with the service: late answers of the former one are ignored.
  int _generation = 0;

  @override
  ExpressSync build() {
    ref.watch(wakeServiceProvider);
    _generation++;
    _silent = 0;
    ref.onDispose(() => _timer?.cancel());
    return const ExpressSync();
  }

  /// Asks for a sync. Throws when the service cannot be asked.
  Future<SyncStart?> start() async {
    final service = ref.read(wakeServiceProvider);
    if (service == null || state.requesting) return null;
    final generation = _generation;
    final log = ref.read(activitySinkProvider);
    state = ExpressSync(requesting: true, status: state.status);
    try {
      final result = await service.startSync();
      if (generation != _generation) return null;
      log(LogLevel.info, LogCategory.snapraid, 'Express Sync: ${result.message}');
      if (result.running) {
        _silent = 0;
        state = const ExpressSync(status: SyncStatus(SyncState.running));
        _schedule();
      } else {
        state = ExpressSync(status: state.status);
      }
      return result;
    } catch (e) {
      if (generation == _generation) {
        state = ExpressSync(status: state.status);
        log(
          LogLevel.error,
          LogCategory.snapraid,
          'Express Sync failed: ${describeError(e)}',
        );
        ref.read(alertsProvider.notifier).record(
          origin: 'Express Sync',
          message: 'Express Sync could not start: ${describeError(e)}',
        );
      }
      rethrow;
    }
  }

  /// Reads the state, quietly: a Pi that does not answer is not an error here.
  Future<void> refresh() async {
    final service = ref.read(wakeServiceProvider);
    if (service == null || state.requesting) return;
    final generation = _generation;
    try {
      final before = state.status?.state;
      final status = await service.syncStatus();
      if (generation != _generation || state.requesting) return;
      _silent = 0;
      state = ExpressSync(status: status);
      if (before == SyncState.running && status.state == SyncState.failed) {
        ref.read(alertsProvider.notifier).record(
          origin: 'Express Sync',
          message: 'Express Sync failed'
              '${status.exitCode == null ? '' : ' (exit code ${status.exitCode})'}.',
          severity: AlertSeverity.critical,
        );
      }
    } on WakeException {
      if (generation != _generation) return;
      if (++_silent >= _patience && state.running) {
        state = const ExpressSync();
      }
    }
    if (state.running) _schedule();
  }

  void _schedule() {
    _timer?.cancel();
    _timer = Timer(ref.read(syncPollIntervalProvider), () => unawaited(refresh()));
  }
}
