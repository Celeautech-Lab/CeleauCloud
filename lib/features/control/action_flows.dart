import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/widgets/dialogs.dart';
import '../../core/widgets/live_output_page.dart';
import '../../data/models/log_entry.dart';
import '../../data/models/node.dart';
import '../../providers/log_provider.dart';
import '../../providers/shutdown_provider.dart';
import '../../providers/ssh_providers.dart';
import '../../services/node_actions.dart';
import '../../services/power/shutdown_guard.dart';
import '../../services/ssh/ssh_errors.dart';
import '../power/shutdown_guard_dialog.dart';
import '../wake/wake_panel.dart';

/// UI flows (confirmation -> action -> feedback) shared by the Dashboard, the
/// Power panel and SnapRAID.

/// Wakes the NAS through the wake service, then refreshes its status.
Future<void> wakeNasFlow(BuildContext context, WidgetRef ref) async {
  final up = await wakeServerFlow(context, ref);
  if (!up || !context.mounted) return;
  unawaited(ref.read(nodeStatsProvider(NodeKind.nas).notifier).refresh());
}

Future<void> powerFlow(
  BuildContext context,
  WidgetRef ref,
  NodeKind node,
  PowerAction action,
) async {
  // A member may be sending files: look before stopping the NAS, whichever
  // button was pressed.
  var confirmed = false;
  var alreadyConfirmed = false;
  if (node == NodeKind.nas) {
    final check = await runWithProgress<ShutdownCheck>(
      context,
      'Checking for transfers…',
      () => ref.read(shutdownScanProvider)(),
      errorTitle: 'Cannot check the transfers',
    );
    if (check == null || !context.mounted) return;
    if (check.busy) {
      if (!context.mounted) return;
      final choice = await askAboutTransfers(
        context,
        ref,
        check: check,
        action: action,
      );
      switch (choice) {
        case ShutdownChoice.cancel:
          return;
        case ShutdownChoice.wait:
          ref.read(pendingShutdownProvider.notifier).start(action, check);
          if (context.mounted) {
            showSnack(
              context,
              'Waiting for the transfers to end before the '
              '${action.label.toLowerCase()}.',
            );
          }
          return;
        case ShutdownChoice.anyway:
          if (!context.mounted) return;
          alreadyConfirmed = await confirmDialog(
            context,
            title: '${action.label} anyway?',
            message:
                'The transfers in progress are interrupted. Files being sent '
                'stay unfinished.',
            confirmLabel: '${action.label} now',
            icon: Icons.warning_amber_rounded,
          );
          if (!alreadyConfirmed) return;
      }
    }
  }
  if (!context.mounted) return;
  if (alreadyConfirmed) {
    confirmed = true;
  } else if (node == NodeKind.pi && action == PowerAction.shutdown) {
    confirmed = await typedConfirmDialog(
      context,
      title: 'Shut down the Raspberry Pi?',
      message:
          'The Pi runs your wake service. Once it is off, nothing can '
          'wake the NAS or reach it remotely until someone powers the Pi on '
          'by hand.',
      phrase: 'SHUTDOWN PI',
      confirmLabel: 'Shut down',
    );
  } else {
    final verb = action.label.toLowerCase();
    confirmed = await confirmDialog(
      context,
      title: '${action.label} the ${node.label}?',
      message: switch ((node, action)) {
        (NodeKind.nas, PowerAction.shutdown) =>
          'Running transfers, syncs and open terminals on the NAS will stop. '
              'You can wake it again with the wake service.',
        (NodeKind.nas, PowerAction.reboot) =>
          'The NAS will be unavailable for a few minutes.',
        _ => 'The ${node.label} will $verb and be unavailable for a moment.',
      },
      confirmLabel: action.label,
      icon: action == PowerAction.shutdown
          ? Icons.power_settings_new
          : Icons.restart_alt,
    );
  }
  if (!confirmed || !context.mounted) return;
  final done = await runWithProgress<bool>(
    context,
    'Sending ${action.label.toLowerCase()} to the ${node.label}…',
    () async {
      await ref.read(nodeActionsProvider).power(node, action);
      return true;
    },
    errorTitle: '${action.label} failed',
  );
  if (done == true && context.mounted) {
    showSnack(context, '${action.label} command sent to the ${node.label}');
    Future<void>.delayed(const Duration(seconds: 4), () {
      if (context.mounted) {
        unawaited(ref.read(nodeStatsProvider(node).notifier).refresh());
      }
    });
  }
}

Future<void> updateFlow(
  BuildContext context,
  WidgetRef ref,
  NodeKind node,
) async {
  final ok = await confirmDialog(
    context,
    title: 'Update the ${node.label}?',
    message:
        'Runs the update command as root and shows its output live. Keep '
        'the app open until it finishes.',
    confirmLabel: 'Start update',
    icon: Icons.system_update_alt,
  );
  if (!ok || !context.mounted) return;
  final log = ref.read(activitySinkProvider);
  await LiveOutputPage.open(
    context,
    title: 'System update',
    subtitle: node.label,
    start: () => ref.read(nodeActionsProvider).startUpdate(node),
    stopWarning:
        'Interrupting a package upgrade can leave packages half configured '
        '(fix with "dpkg --configure -a"). Stop anyway?',
    onFinished: (code, cancelled, error) => log(
      code == 0 ? LogLevel.info : LogLevel.error,
      LogCategory.system,
      cancelled
          ? 'System update on the ${node.label} stopped by the user'
          : error != null
          ? 'System update on the ${node.label} failed: ${describeError(error)}'
          : 'System update on the ${node.label} finished (exit code $code)',
    ),
  );
}

