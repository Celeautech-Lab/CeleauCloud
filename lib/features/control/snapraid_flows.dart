import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/theme/app_theme.dart';
import '../../core/widgets/common.dart';
import '../../core/widgets/dialogs.dart';
import '../../core/widgets/live_output_page.dart';
import '../../data/models/log_entry.dart';
import '../../providers/alerts_provider.dart';
import '../../providers/cloud_providers.dart';
import '../../providers/log_provider.dart';
import '../../providers/parity_provider.dart';
import '../../providers/settings_provider.dart';
import '../../providers/ssh_providers.dart';
import '../../services/ssh/remote_command.dart';
import '../../services/snapraid/snapraid_status.dart';
import '../../services/ssh/ssh_errors.dart';
import '../../services/wake/wake_service.dart';

/// The phrase an administrator types to force a sync.
const forceSyncPhrase = 'FORCE';

/// Runs a SnapRAID command of the NAS on a live page. A success that is a
/// sync publishes the date of the parity to the members.
Future<void> _streamSnapraid(
  BuildContext context,
  WidgetRef ref, {
  required String title,
  required String logName,
  required Future<LiveCommand> Function() start,
  required String stopWarning,
  bool publishesParity = false,
  void Function()? onSuccess,
}) async {
  final log = ref.read(activitySinkProvider);
  final alerts = ref.read(alertsProvider.notifier);
  final publish = ref.read(parityPublisherProvider);
  final cloud = ref.read(cloudBackendProvider);
  DateTime? startedAt;
  await LiveOutputPage.open(
    context,
    title: title,
    subtitle: 'NAS Server',
    start: () async {
      try {
        startedAt = await cloud?.serverTime();
      } catch (_) {
        startedAt = null;
      }
      return start();
    },
    stopWarning: stopWarning,
    onFinished: (code, cancelled, error) {
      final begun = startedAt;
      final ok = code == 0 && !cancelled && error == null;
      if (ok) onSuccess?.call();
      if (ok && publishesParity && begun != null) {
        publish(begun).catchError(
          (Object e) => log(
            LogLevel.error,
            LogCategory.snapraid,
            'Parity date not published: ${describeError(e)}',
          ),
        );
      }
      if (!ok && !cancelled) {
        alerts.record(
          origin: logName,
          message: error != null
              ? '$logName failed: ${describeError(error)}'
              : '$logName failed (exit code $code).',
        );
      }
      log(
        code == 0 ? LogLevel.info : LogLevel.error,
        LogCategory.snapraid,
        cancelled
            ? '$logName stopped by the user'
            : error != null
            ? '$logName failed: ${describeError(error)}'
            : '$logName finished (exit code $code)',
      );
    },
  );
}

Future<void> expressSyncFlow(BuildContext context, WidgetRef ref) async {
  final ok = await confirmDialog(
    context,
    title: 'Start a SnapRAID sync now?',
    message:
        'The sync command runs on the NAS and its output is streamed here. '
        'A sync can take a long time: keep the app open. If the connection '
        'drops, SnapRAID stops safely and the next sync continues the work.',
    confirmLabel: 'Start sync',
    icon: Icons.sync,
  );
  if (!ok || !context.mounted) return;
  await _streamSnapraid(
    context,
    ref,
    title: 'SnapRAID express sync',
    logName: 'Express sync',
    start: () => ref.read(nodeActionsProvider).startExpressSync(),
    stopWarning:
        'SnapRAID can be interrupted safely: the parity stays consistent and '
        'the next sync resumes. Stop now?',
    publishesParity: true,
  );
}

/// A small scrub (5% of the array, blocks not checked for 10 days at least).
Future<void> scrubFlow(BuildContext context, WidgetRef ref) async {
  final ok = await confirmDialog(
    context,
    title: 'Scrub now?',
    message:
        'SnapRAID reads 5% of the array (the blocks checked least recently, '
        'at least 10 days old) and compares them with the parity. It takes a '
        'while and keeps the disks busy: keep the app open. It can be '
        'stopped safely.',
    confirmLabel: 'Start scrub',
    icon: Icons.fact_check_outlined,
  );
  if (!ok || !context.mounted) return;
  await _streamSnapraid(
    context,
    ref,
    title: 'SnapRAID scrub',
    logName: 'Scrub',
    start: () => ref.read(nodeActionsProvider).startScrub(),
    stopWarning:
        'A scrub can be interrupted safely: what it checked is kept. Stop now?',
    onSuccess: () => unawaited(
      ref
          .read(settingsProvider.notifier)
          .change((s) => s.copyWith(lastScrubAt: DateTime.now().toUtc().toIso8601String())),
    ),
  );
}

/// `snapraid --force-empty sync`, behind SnapRAID's own warning, the mount
/// state of the data disks and a typed confirmation. Never automatic, and only
/// reachable from the administrator's pages.
Future<void> forceSyncFlow(BuildContext context, WidgetRef ref) async {
  final disks = await runWithProgress<List<DataDiskMount>>(
    context,
    'Checking that the data disks are mounted…',
    () => ref.read(nodeActionsProvider).readDataDiskMounts(),
    errorTitle: 'The data disks cannot be checked',
  );
  if (disks == null || !context.mounted) return;
  final notMounted = disks.any((d) => !d.mounted);
  final ok = await typedConfirmDialog(
    context,
    title: 'Force the sync?',
    message:
        '$forceEmptyWarning\n\nThe same warning appears when a data disk is '
        'not mounted, which is the usual cause: check the list below first.',
    phrase: forceSyncPhrase,
    confirmLabel: 'Force sync',
    details: DataDiskList(disks: disks, warn: notMounted),
  );
  if (!ok || !context.mounted) return;
  final log = ref.read(activitySinkProvider);
  log(
    LogLevel.info,
    LogCategory.snapraid,
    'Force sync confirmed by the administrator (disks: '
    '${disks.map((d) => '${d.name} ${d.mounted ? 'mounted' : 'NOT mounted'}').join(', ')})',
  );
  await _streamSnapraid(
    context,
    ref,
    title: 'SnapRAID forced sync',
    logName: 'Force sync',
    start: () => ref.read(nodeActionsProvider).startForceSync(),
    stopWarning:
        'SnapRAID can be interrupted safely: the parity stays consistent and '
        'the next sync resumes. Stop now?',
    publishesParity: true,
  );
}

/// The data disks of SnapRAID and whether each is mounted.
class DataDiskList extends StatelessWidget {
  const DataDiskList({super.key, required this.disks, this.warn = false});

  final List<DataDiskMount> disks;
  final bool warn;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (warn)
          const Padding(
            padding: EdgeInsets.only(bottom: 8),
            child: InfoBanner(
              icon: Icons.warning_amber_outlined,
              strong: true,
              text:
                  'A data disk is not mounted. Forcing now would make '
                  'SnapRAID forget its files. Mount it and sync normally.',
            ),
          ),
        Container(
          padding: const EdgeInsets.all(10),
          decoration: BoxDecoration(
            color: theme.colorScheme.surfaceContainer,
            borderRadius: BorderRadius.circular(10),
          ),
          child: disks.isEmpty
              ? const Text('No data disk found in the SnapRAID configuration.')
              : Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    for (final d in disks)
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 3),
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Icon(
                              d.mounted
                                  ? Icons.check_circle_outline
                                  : Icons.error_outline,
                              size: 18,
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                '${d.name}  ${d.path}\n${switch (d.state) {
                                  MountState.mounted => 'mounted: ${d.detail}',
                                  MountState.notMounted => 'NOT MOUNTED',
                                  MountState.missing => 'folder is missing',
                                }}',
                                style: AppTheme.mono(context, size: 12),
                              ),
                            ),
                          ],
                        ),
                      ),
                  ],
                ),
        ),
      ],
    );
  }
}

/// The failure of a sync run by the Pi's service, with what SnapRAID said.
/// [admin] sees the detail (it can name files) and the way forward; a member
/// is told to ask the administrator.
Future<void> showExpressSyncFailure(
  BuildContext context,
  WidgetRef ref,
  SyncStatus status, {
  required bool admin,
}) async {
  if (!admin) {
    showSnack(context, 'The sync failed: tell your administrator.');
    return;
  }
  final wantsForce = await showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      icon: const Icon(Icons.error_outline, size: 32),
      title: const Text('Express Sync failed'),
      content: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 560, maxHeight: 460),
        child: SingleChildScrollView(child: SyncFailureBody(status: status)),
      ),
      actions: [
        TextButton(
          onPressed: () {
            Clipboard.setData(ClipboardData(text: syncFailureText(status)));
            showSnack(context, 'Copied to clipboard');
          },
          child: const Text('Copy'),
        ),
        if (mentionsForceEmpty(status.detail))
          OutlinedButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Force sync…'),
          ),
        FilledButton(
          onPressed: () => Navigator.pop(context, false),
          child: const Text('Close'),
        ),
      ],
    ),
  );
  if (wantsForce == true && context.mounted) {
    await forceSyncFlow(context, ref);
  }
}

String syncFailureText(SyncStatus status) =>
    'Exit code: ${status.exitCode ?? 'unknown'}\n${status.detail ?? '(no detail)'}';

/// Exit code and the last lines of SnapRAID's output, readable and copyable.
class SyncFailureBody extends StatelessWidget {
  const SyncFailureBody({super.key, required this.status});

  final SyncStatus status;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          'SnapRAID exit code: ${status.exitCode ?? 'unknown'}',
          style: const TextStyle(fontWeight: FontWeight.w700),
        ),
        const SizedBox(height: 8),
        if (mentionsForceEmpty(status.detail)) ...[
          const InfoBanner(
            icon: Icons.warning_amber_outlined,
            text:
                'SnapRAID refused to sync because all the files of a data '
                'disk are missing. This usually means a disk is not mounted. '
                'Check the disks before forcing the sync.',
          ),
          const SizedBox(height: 8),
        ],
        Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: theme.colorScheme.surfaceContainer,
            borderRadius: BorderRadius.circular(10),
          ),
          child: SelectableText(
            status.detail ?? '(The service gave no detail.)',
            style: AppTheme.mono(context, size: 12),
          ),
        ),
      ],
    );
  }
}

/// The wake service has no sync command.
Future<void> showSyncNotConfigured(
  BuildContext context, {
  required bool admin,
}) {
  return showDialog<void>(
    context: context,
    builder: (context) => AlertDialog(
      icon: const Icon(Icons.settings_suggest_outlined, size: 32),
      title: const Text('Express Sync is not set up'),
      content: Text(
        admin
            ? 'Express Sync is not set up on the Raspberry Pi. Set SYNC_CMD '
                  'in the environment file of the wake service and restart it '
                  '(see docs/guide/02-raspberry-pi.md, "Wake service").'
            : 'Express Sync is not set up on the Raspberry Pi. Tell your '
                  'administrator.',
      ),
      actions: [
        FilledButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('OK'),
        ),
      ],
    ),
  );
}
