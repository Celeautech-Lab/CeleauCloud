import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/utils/cancel_token.dart';
import '../data/models/log_entry.dart';
import '../services/backup/backup_runner.dart';
import '../services/backup/device_media.dart';
import '../services/ssh/ssh_errors.dart';
import 'cloud_providers.dart';
import 'core_providers.dart';
import 'log_provider.dart';
import 'session_provider.dart';

class BackupState {
  const BackupState({
    this.enabled = false,
    this.running = false,
    this.done = 0,
    this.total = 0,
    this.current = '',
    this.lastReport,
  });

  final bool enabled;
  final bool running;
  final int done;
  final int total;
  final String current;
  final String? lastReport;
}

final backupProvider = NotifierProvider<BackupNotifier, BackupState>(
  BackupNotifier.new,
);

/// While the app is open: a pass at opening, when it comes back to the front
/// and every 15 minutes.
class BackupNotifier extends Notifier<BackupState> {
  CancelToken? _cancel;

  @override
  BackupState build() {
    final account = ref.watch(
      sessionProvider.select(
        (s) => s.session == null
            ? null
            : '${s.session!.server}|${s.session!.username}',
      ),
    );
    ref.watch(cloudBackendProvider);
    ref.onDispose(() => _cancel?.cancel());
    final prefs = _prefs;
    if (account == null || prefs == null) return const BackupState();
    if (prefs.enabled && DeviceMedia.supported) {
      // No periodic requests from the background: they would keep the server
      // awake. Coming back to the front starts a pass.
      final timer = Timer.periodic(const Duration(minutes: 15), (_) {
        final state = WidgetsBinding.instance.lifecycleState;
        if (state == null || state == AppLifecycleState.resumed) {
          unawaited(runNow());
        }
      });
      final lifecycle = AppLifecycleListener(
        onResume: () => unawaited(runNow()),
      );
      final first = Timer(const Duration(seconds: 5), () => unawaited(runNow()));
      ref.onDispose(() {
        timer.cancel();
        first.cancel();
        lifecycle.dispose();
      });
    }
    return BackupState(enabled: prefs.enabled, lastReport: prefs.lastReport);
  }

  BackupPrefs? get _prefs {
    final session = ref.read(sessionProvider).session;
    return session == null
        ? null
        : BackupPrefs(ref.read(sharedPreferencesProvider), session);
  }

  /// False when the system refused access to the photos.
  Future<bool> enable({required bool includeExisting}) async {
    if (!await DeviceMedia.requestAccess()) return false;
    await _prefs?.setEnabled(true, includeExisting: includeExisting);
    await DeviceMedia.schedule(true);
    ref.invalidateSelf();
    return true;
  }

  Future<void> disable() async {
    _cancel?.cancel();
    await _prefs?.setEnabled(false);
    await DeviceMedia.schedule(false);
    ref.invalidateSelf();
  }

  Future<void> runNow() async {
    final backend = ref.read(cloudBackendProvider);
    final session = ref.read(sessionProvider).session;
    final prefs = _prefs;
    if (backend == null || session == null || prefs == null) return;
    if (_cancel != null || !prefs.enabled || !DeviceMedia.supported) return;
    final cancel = _cancel = CancelToken();
    final log = ref.read(activitySinkProvider);
    try {
      state = BackupState(
        enabled: true,
        running: true,
        lastReport: prefs.lastReport,
      );
      final report = await runBackup(
        prefs: prefs,
        backend: backend,
        session: session,
        media: DeviceMedia.list,
        cancel: cancel,
        onProgress: (done, total, name) {
          if (!ref.mounted) return;
          state = BackupState(
            enabled: true,
            running: true,
            done: done,
            total: total,
            current: name,
            lastReport: prefs.lastReport,
          );
        },
      );
      if (report != null && report.uploaded > 0) {
        log(LogLevel.info, LogCategory.files, 'Phone backup: $report');
      }
    } catch (e) {
      log(
        LogLevel.error,
        LogCategory.files,
        'Phone backup failed: ${describeError(e)}',
      );
      await prefs.setLastReport('Backup failed: ${describeError(e)}');
    } finally {
      _cancel = null;
      await DeviceMedia.clearCopies().catchError((Object _) {});
      if (ref.mounted) {
        state = BackupState(
          enabled: prefs.enabled,
          lastReport: prefs.lastReport,
        );
      }
    }
  }

  void stop() => _cancel?.cancel();
}
