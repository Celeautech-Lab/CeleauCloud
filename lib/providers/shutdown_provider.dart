import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/utils/format.dart';
import '../data/models/log_entry.dart';
import '../data/models/node.dart';
import '../services/activity/transfer_activity.dart';
import '../services/node_actions.dart';
import '../services/power/shutdown_guard.dart';
import '../services/ssh/ssh_errors.dart';
import 'cloud_providers.dart';
import 'log_provider.dart';
import 'session_provider.dart';
import 'ssh_providers.dart';

/// Who is transferring and how busy the network of the NAS is, right now.
/// Administrators only. A part that cannot be read is left out and told in
/// [ShutdownCheck.problem].
Future<ShutdownCheck> scanForShutdown(Ref ref) async {
  var transfers = const <ActiveTransfer>[];
  final problems = <String>[];
  try {
    transfers = await readTransfersOfAccounts(ref);
  } catch (e) {
    problems.add(
      'The transfers of the apps could not be read: ${describeError(e)}',
    );
  }
  int? rate;
  try {
    final result = await ref
        .read(sshServiceProvider)
        .run(NodeKind.nas, networkRateScript, timeout: const Duration(seconds: 20));
    rate = parseNetworkRate(result.stdout);
  } catch (e) {
    problems.add('The network traffic could not be measured: ${describeError(e)}');
  }
  return ShutdownCheck(
    transfers: transfers,
    bytesPerSecond: rate,
    problem: problems.isEmpty ? null : problems.join('\n'),
  );
}

/// A shutdown (or reboot) of the NAS that waits for the transfers to end.
class PendingShutdown {
  const PendingShutdown({
    required this.action,
    this.messages = const [],
    this.quietUntil,
    this.error,
  });

  final PowerAction action;

  /// What is still going on.
  final List<String> messages;

  /// When the action runs if nothing transfers until then; null while
  /// something does.
  final DateTime? quietUntil;

  final String? error;

  PendingShutdown copyWith({
    List<String>? messages,
    DateTime? quietUntil,
    String? error,
  }) => PendingShutdown(
    action: action,
    messages: messages ?? this.messages,
    quietUntil: quietUntil,
    error: error,
  );
}

final pendingShutdownProvider =
    NotifierProvider<PendingShutdownNotifier, PendingShutdown?>(
      PendingShutdownNotifier.new,
    );

/// While the app stays open it watches the NAS and, once nothing has
/// transferred for [shutdownQuietPeriod], runs the action. Cancellable. If
/// the app is closed meanwhile nothing happens here: the auto shutdown of the
/// NAS, which respects the same signals, takes over when it is on.
class PendingShutdownNotifier extends Notifier<PendingShutdown?> {
  /// While something transfers, look every 15 s; once it is quiet, every 5 s,
  /// so the countdown ends close to its end.
  static const _busyEvery = Duration(seconds: 15);

  Timer? _timer;
  QuietTracker? _tracker;
  bool _scanning = false;
  DateTime _lastScan = DateTime.fromMillisecondsSinceEpoch(0);

  @override
  PendingShutdown? build() {
    ref.onDispose(() => _timer?.cancel());
    return null;
  }

  /// Starts waiting. [first] is the check that made the administrator wait.
  void start(PowerAction action, ShutdownCheck first, {QuietTracker? tracker}) {
    _timer?.cancel();
    _tracker = tracker ?? QuietTracker();
    ref.read(activitySinkProvider)(
      LogLevel.info,
      LogCategory.power,
      '${action.label} of the NAS will wait for the transfers to end',
    );
    state = PendingShutdown(
      action: action,
      messages: first.messages(formatBytes: formatBytes),
    );
    _lastScan = DateTime.now();
    _timer = Timer.periodic(
      const Duration(seconds: 5),
      (_) => unawaited(_step()),
    );
  }

  void cancel() {
    final pending = state;
    _timer?.cancel();
    _timer = null;
    state = null;
    if (pending != null) {
      ref.read(activitySinkProvider)(
        LogLevel.info,
        LogCategory.power,
        '${pending.action.label} of the NAS cancelled',
      );
    }
  }

  Future<void> _step() async {
    final pending = state;
    final tracker = _tracker;
    if (pending == null || tracker == null || _scanning) return;
    final now = DateTime.now();
    if (pending.quietUntil == null && now.difference(_lastScan) < _busyEvery) {
      return;
    }
    _lastScan = now;
    _scanning = true;
    try {
      final check = await scanForShutdown(ref);
      if (state == null) return;
      final left = tracker.scan(busy: check.busy, now: DateTime.now());
      if (left == null) {
        state = pending.copyWith(
          messages: check.messages(formatBytes: formatBytes),
        );
      } else if (left == Duration.zero) {
        _timer?.cancel();
        _timer = null;
        final action = pending.action;
        state = null;
        await ref.read(nodeActionsProvider).power(NodeKind.nas, action);
      } else {
        state = pending.copyWith(
          messages: const [],
          quietUntil: DateTime.now().add(left),
        );
      }
    } catch (e) {
      if (state != null) state = state!.copyWith(error: describeError(e));
    } finally {
      _scanning = false;
    }
  }
}


/// [scanForShutdown] for widgets, which hold a `WidgetRef`, not a `Ref`.
final shutdownScanProvider = Provider<Future<ShutdownCheck> Function()>(
  (ref) =>
      () => scanForShutdown(ref),
);

/// The signals of every account, read with the administrator's own account.
Future<List<ActiveTransfer>> readTransfersOfAccounts(Ref ref) async {
  final backend = ref.read(cloudBackendProvider);
  final session = ref.read(sessionProvider).session;
  if (backend == null || session == null) return const [];
  final users = await backend.listUsers();
  return readActiveTransfers(
    backend,
    activityHomes(users: users, ownHome: session.home),
  );
}

/// Whose transfer is under way, by account folder: "Marie is uploading". For
/// the auto shutdown card. Administrators only; empty when unreadable.
final transferVerbsProvider = FutureProvider.autoDispose<Map<String, String>>((
  ref,
) async {
  if (!ref.watch(isAdminProvider)) return const {};
  try {
    final found = await readTransfersOfAccounts(ref);
    return {for (final t in found) t.account: t.activity.shortSentence};
  } catch (_) {
    return const {};
  }
});
