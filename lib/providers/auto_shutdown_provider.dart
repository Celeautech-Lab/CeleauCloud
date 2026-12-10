import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data/models/log_entry.dart';
import '../data/models/node.dart';
import '../services/family/quota.dart';
import '../services/power/auto_shutdown.dart';
import '../services/ssh/ssh_errors.dart';
import 'alerts_provider.dart';
import 'cloud_providers.dart';
import 'family_provider.dart';
import 'log_provider.dart';
import 'nodes_provider.dart';
import 'session_provider.dart';
import 'ssh_providers.dart';

/// State of the auto shutdown on the NAS. Null when not applicable (not an
/// administrator, or no NAS connection).
final autoShutdownProvider = FutureProvider<AutoShutdown?>((ref) async {
  if (!ref.watch(isAdminProvider)) return null;
  final config = ref.watch(nodeConfigsProvider.select((m) => m[NodeKind.nas]));
  if (config == null || !config.isConfigured) return null;
  final result = await ref
      .read(sshServiceProvider)
      .run(NodeKind.nas, autoShutdownReadScript);
  if (!result.stdout.contains('@@END')) {
    throw CommandFailedError(result.exitCode, result.output);
  }
  final status = AutoShutdown.parse(result.stdout);
  unawaited(_publish(ref, status.publishedMinutes));
  return status;
});

/// Members have no SSH: the administrator app leaves the delay in their folder.
Future<void> _publish(Ref ref, int minutes) async {
  final admin = ref.read(familyAdminProvider);
  final log = ref.read(activitySinkProvider);
  if (admin == null) return;
  try {
    await admin.publishAutoShutdown(minutes);
  } catch (e) {
    log(
      LogLevel.error,
      LogCategory.power,
      'Auto shutdown delay not published: ${describeError(e)}',
    );
    ref.read(alertsProvider.notifier).record(
      origin: 'Auto shutdown',
      message: 'The auto shutdown delay could not be published to the members: ${describeError(e)}',
    );
  }
}

/// [minutes] 0 turns the auto shutdown off.
Future<void> setAutoShutdown(WidgetRef ref, int minutes) async {
  final result = await ref
      .read(sshServiceProvider)
      .runAsRoot(NodeKind.nas, autoShutdownWriteCommand(minutes));
  if (result.exitCode == 3) {
    throw const CommandFailedError(
      3,
      'The auto shutdown is not installed on the NAS (see docs/guide/01-nas.md).',
    );
  }
  if (!result.ok) throw CommandFailedError(result.exitCode, result.output);
  ref.read(activitySinkProvider)(
    LogLevel.info,
    LogCategory.power,
    minutes == 0
        ? 'Auto shutdown of the NAS turned off'
        : 'Auto shutdown of the NAS set to $minutes minutes',
  );
  ref.invalidate(autoShutdownProvider);
}

/// What the administrator published, for members.
final autoShutdownNoticeProvider = FutureProvider<int?>((ref) async {
  final backend = ref.watch(cloudBackendProvider);
  final home = ref.watch(sessionProvider.select((s) => s.session?.home));
  if (backend == null || home == null) return null;
  return (await MemberFile.read(backend, home)).autoShutdownMinutes;
});

/// Turns the test mode (`DRY_RUN`) on or off; the delay and the switch stay.
Future<void> setAutoShutdownDryRun(WidgetRef ref, bool dryRun) async {
  final result = await ref
      .read(sshServiceProvider)
      .runAsRoot(NodeKind.nas, autoShutdownDryRunCommand(dryRun));
  if (result.exitCode == 3) {
    throw const CommandFailedError(
      3,
      'The auto shutdown is not installed on the NAS (see docs/guide/01-nas.md).',
    );
  }
  if (!result.ok) throw CommandFailedError(result.exitCode, result.output);
  ref.read(activitySinkProvider)(
    LogLevel.info,
    LogCategory.power,
    dryRun
        ? 'Auto shutdown of the NAS: test mode on'
        : 'Auto shutdown of the NAS: test mode off',
  );
  ref.invalidate(autoShutdownProvider);
}
