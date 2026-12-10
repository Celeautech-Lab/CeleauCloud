import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/utils/platform_info.dart';
import '../data/models/log_entry.dart';
import '../services/activity/transfer_activity.dart';
import 'backup_provider.dart';
import 'cloud_providers.dart';
import 'log_provider.dart';
import 'session_provider.dart';
import 'transfers_provider.dart';
import 'usb_provider.dart';

/// What to call this device in a signal: a kind of device, never its name.
String deviceLabel() => PlatformInfo.isMobile ? 'phone' : 'computer';

/// The signal for what is running now, or null when nothing is. Counts only
/// numbers: no file name goes into it.
TransferActivity? activityNow({
  required String user,
  required String device,
  required List<TransferTask> transfers,
  required BackupState backup,
  required int usbRunning,
}) {
  final uploads = transfers.where(
    (t) => t.isActive && t.direction == TransferDirection.upload,
  );
  final downloads = transfers.where(
    (t) => t.isActive && t.direction == TransferDirection.download,
  );
  int bytesLeft(Iterable<TransferTask> tasks) => tasks.fold(
    0,
    (sum, t) => sum + (t.totalBytes > t.doneBytes ? t.totalBytes - t.doneBytes : 0),
  );
  final backingUp = backup.running;

  final kinds = <ActivityKind>[
    if (uploads.isNotEmpty) ActivityKind.upload,
    if (backingUp) ActivityKind.backup,
    if (usbRunning > 0) ActivityKind.usb,
    if (downloads.isNotEmpty) ActivityKind.download,
  ];
  if (kinds.isEmpty) return null;

  var files = uploads.length + downloads.length;
  if (backingUp) files += (backup.total - backup.done).clamp(0, 1 << 30);
  final unknownFiles = kinds.length == 1 && kinds.single == ActivityKind.usb;
  return TransferActivity(
    user: user,
    device: device,
    // The most telling kind first: ActivityKind is ordered that way.
    kind: kinds.first,
    filesRemaining: unknownFiles ? null : files,
    bytesRemaining: bytesLeft(uploads) + bytesLeft(downloads),
  );
}

/// Leaves, in the account's own folder, the signal that a transfer is under
/// way (see `transfer_activity.dart`), while one is. Watched by the shell.
final activityReporterProvider = NotifierProvider<ActivityReporter, void>(
  ActivityReporter.new,
);

class ActivityReporter extends Notifier<void> {
  Timer? _timer;
  ActivitySignal? _signal;
  String _user = '';
  ActivityKind? _lastKind;
  bool _failedBefore = false;

  @override
  void build() {
    final backend = ref.watch(cloudBackendProvider);
    final session = ref.watch(sessionProvider.select((s) => s.session));
    _timer?.cancel();
    _timer = null;
    _lastKind = null;
    _signal = null;
    if (backend == null || session == null) return;
    _user = session.username;
    final signal = ActivitySignal(backend, session.home);
    _signal = signal;
    ref.onDispose(() {
      _timer?.cancel();
      // The transfers of this session are over: take the signal down.
      if (signal.isWritten) unawaited(_quietly(() => signal.update(null)));
    });
    void changed() => _changed();
    ref.listen(transfersProvider, (_, _) => changed());
    ref.listen(backupProvider.select((s) => (s.running, s.total, s.done)), (_, _) => changed());
    ref.listen(usbBusyProvider, (_, _) => changed());
  }

  TransferActivity? _now() => activityNow(
    user: _user,
    device: deviceLabel(),
    transfers: ref.read(transfersProvider),
    backup: ref.read(backupProvider),
    usbRunning: ref.read(usbBusyProvider),
  );

  /// Something started, ended or changed kind: write at once. Progress alone
  /// waits for the next 30 seconds.
  void _changed() {
    final activity = _now();
    if (activity == null) {
      _timer?.cancel();
      _timer = null;
      _lastKind = null;
      unawaited(_quietly(() => _signal?.update(null)));
      return;
    }
    _timer ??= Timer.periodic(activityRefresh, (_) => _tick());
    if (activity.kind != _lastKind) {
      _lastKind = activity.kind;
      unawaited(_quietly(() => _signal?.update(activity)));
    }
  }

  void _tick() {
    final activity = _now();
    unawaited(_quietly(() => _signal?.update(activity)));
    if (activity == null) {
      _timer?.cancel();
      _timer = null;
    }
  }

  /// A signal that cannot be written must never disturb the transfer.
  Future<void> _quietly(Future<void>? Function() action) async {
    try {
      await action();
      _failedBefore = false;
    } catch (e) {
      if (_failedBefore) return;
      _failedBefore = true;
      ref.read(activitySinkProvider)(
        LogLevel.error,
        LogCategory.files,
        'The transfer signal could not be written; the NAS may shut down '
        'during this transfer.',
      );
    }
  }
}
