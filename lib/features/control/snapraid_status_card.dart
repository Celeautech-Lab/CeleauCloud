import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/utils/format.dart';
import '../../core/widgets/common.dart';
import '../../core/widgets/dialogs.dart';
import '../../providers/express_sync_provider.dart';
import '../../providers/settings_provider.dart';
import '../../providers/synchro_provider.dart';
import '../../providers/wake_provider.dart';
import '../../services/parity/synchro_log.dart';
import '../../services/snapraid/snapraid_status.dart';
import '../../services/ssh/ssh_errors.dart';
import '../../services/wake/wake_service.dart';
import '../settings/settings_page.dart';
import 'snapraid_flows.dart';

/// Last sync, last failure and scrub: from the night journal of the Pi and
/// `snapraid status` on the NAS.
class SnapraidStatusCard extends ConsumerWidget {
  const SnapraidStatusCard({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final settings = ref.watch(settingsProvider);
    final journal = ref.watch(synchroProvider);
    final scrub = ref.watch(scrubStatusProvider);
    final busy = journal.isLoading || scrub.isLoading;

    final summary = journal.value == null
        ? null
        : summarizeSynchro(journal.value!.runs);
    final clock = journal.value?.clock;
    final now = DateTime.now().toUtc();

    String when(SynchroEvent? e) {
      if (e == null || clock == null) return 'none recorded';
      final age = now.difference(clock.instant(e.at));
      return '${formatDateTime(e.at, seconds: false)} · ${_ago(age)} ago';
    }

    final syncAgeLimit = Duration(hours: settings.syncMaxAgeHours);
    final syncOk = summary?.lastSyncOk;
    final syncStale =
        syncOk != null &&
        clock != null &&
        now.difference(clock.instant(syncOk.at)) > syncAgeLimit;
    final failure = summary?.lastSyncFailure;

    return SectionCard(
      title: 'Parity & scrub',
      icon: Icons.fact_check_outlined,
      subtitle: 'From the night script of the Pi and SnapRAID status',
      trailing: IconButton(
        tooltip: 'Refresh',
        icon: busy
            ? const SizedBox.square(
                dimension: 18,
                child: CircularProgressIndicator(strokeWidth: 2),
              )
            : const Icon(Icons.refresh),
        onPressed: busy
            ? null
            : () {
                ref.invalidate(synchroProvider);
                ref.invalidate(scrubStatusProvider);
              },
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (settings.syncLogPath.trim().isEmpty)
            Align(
              alignment: Alignment.centerLeft,
              child: OutlinedButton.icon(
                onPressed: () => SettingsPage.openSyncSettings(context),
                icon: const Icon(Icons.settings_outlined),
                label: const Text('Set the sync log to see the night sync'),
              ),
            )
          else if (journal.hasError)
            InfoBanner(
              icon: Icons.help_outline,
              text: 'The sync log cannot be read: ${describeError(journal.error!)}',
            )
          else ...[
            _Row(
              icon: syncStale ? Icons.warning_amber_outlined : Icons.check_circle_outline,
              label: 'Last successful sync',
              value: journal.isLoading ? 'Reading…' : when(syncOk),
              strong: syncStale || (summary != null && syncOk == null),
              hint: syncStale
                  ? 'Older than ${settings.syncMaxAgeHours} h'
                  : null,
            ),
            _Row(
              icon: Icons.error_outline,
              label: 'Last failed sync',
              value: journal.isLoading
                  ? 'Reading…'
                  : failure == null
                  ? 'none recorded'
                  : '${when(failure)}${_code(failure)}',
              hint: failure != null && !(summary?.syncFailureIsCurrent ?? false)
                  ? 'A later sync succeeded'
                  : null,
              strong: summary?.syncFailureIsCurrent ?? false,
            ),
            _Row(
              icon: Icons.fact_check_outlined,
              label: 'Last night scrub',
              value: journal.isLoading ? 'Reading…' : when(summary?.lastScrubOk),
              hint: summary?.lastScrubFailure == null
                  ? null
                  : 'Last failure: ${when(summary!.lastScrubFailure)}${_code(summary.lastScrubFailure!)}',
            ),
          ],
          const Divider(height: 24),
          if (scrub.hasError)
            InfoBanner(
              icon: Icons.help_outline,
              text: 'SnapRAID status unavailable: ${describeError(scrub.error!)}',
            )
          else ...[
            _Row(
              icon: Icons.layers_clear_outlined,
              label: 'Never scrubbed',
              value: scrub.isLoading
                  ? 'Reading…'
                  : scrub.value?.unscrubbedPercent == null
                  ? 'unknown'
                  : '${scrub.value!.unscrubbedPercent}% of the array',
            ),
            _Row(
              icon: Icons.history,
              label: 'Oldest block checked',
              value: scrub.isLoading
                  ? 'Reading…'
                  : scrub.value?.oldestDays == null
                  ? 'unknown'
                  : '${scrub.value!.oldestDays} days ago',
              hint: 'Last scrub or sync of the least recently checked block',
            ),
          ],
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              OutlinedButton.icon(
                onPressed: () => scrubFlow(context, ref),
                icon: const Icon(Icons.fact_check_outlined),
                label: const Text('Scrub now'),
              ),
            ],
          ),
          const SizedBox(height: 4),
          Text(
            'Alerts: no successful sync for ${settings.syncMaxAgeHours} h, '
            'nothing scrubbed for ${settings.scrubMaxAgeDays} days.',
            style: Theme.of(context).textTheme.bodySmall?.copyWith(
              color: Theme.of(context).colorScheme.onSurfaceVariant,
            ),
          ),
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(
              onPressed: () => _editLimits(context, ref),
              icon: const Icon(Icons.tune),
              label: const Text('Change the limits'),
            ),
          ),
        ],
      ),
    );
  }

  static String _code(SynchroEvent e) =>
      e.code == null || e.code!.isEmpty ? '' : ' (${e.code})';

  static String _ago(Duration d) {
    if (d.inMinutes < 60) return '${d.inMinutes} min';
    if (d.inHours < 48) return '${d.inHours} h';
    return '${d.inDays} days';
  }

  Future<void> _editLimits(BuildContext context, WidgetRef ref) async {
    final s = ref.read(settingsProvider);
    final hours = await promptText(
      context,
      title: 'Sync alert limit',
      label: 'Hours since the last successful sync',
      initial: '${s.syncMaxAgeHours}',
      validator: (v) {
        final n = int.tryParse(v.trim());
        return n == null || n < 1 || n > 24 * 365 ? 'A number of hours, 1 or more' : null;
      },
    );
    if (hours == null || !context.mounted) return;
    final days = await promptText(
      context,
      title: 'Scrub alert limit',
      label: 'Days without any scrub',
      initial: '${s.scrubMaxAgeDays}',
      validator: (v) {
        final n = int.tryParse(v.trim());
        return n == null || n < 1 || n > 3650 ? 'A number of days, 1 or more' : null;
      },
    );
    if (days == null) return;
    await ref
        .read(settingsProvider.notifier)
        .change(
          (s) => s.copyWith(
            syncMaxAgeHours: int.parse(hours.trim()),
            scrubMaxAgeDays: int.parse(days.trim()),
          ),
        );
  }
}

class _Row extends StatelessWidget {
  const _Row({
    required this.icon,
    required this.label,
    required this.value,
    this.hint,
    this.strong = false,
  });

  final IconData icon;
  final String label;
  final String value;
  final String? hint;
  final bool strong;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 5),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, size: 20),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(label, style: theme.textTheme.bodySmall),
                Text(
                  value,
                  style: TextStyle(
                    fontWeight: strong ? FontWeight.w800 : FontWeight.w600,
                  ),
                ),
                if (hint != null)
                  Text(
                    hint!,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// The last Express Sync of the Pi's service, with SnapRAID's own words when
/// it failed, and the way to force it when SnapRAID asked for that.
class LastExpressSyncCard extends ConsumerStatefulWidget {
  const LastExpressSyncCard({super.key});

  @override
  ConsumerState<LastExpressSyncCard> createState() => _LastExpressSyncCardState();
}

class _LastExpressSyncCardState extends ConsumerState<LastExpressSyncCard> {
  Object? _error;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => unawaited(_load()));
  }

  Future<void> _load() async {
    final service = ref.read(wakeServiceProvider);
    if (service == null) return;
    try {
      await service.syncStatus();
      if (!mounted) return;
      setState(() => _error = null);
      unawaited(ref.read(expressSyncProvider.notifier).refresh());
    } catch (e) {
      if (mounted) setState(() => _error = e);
    }
  }

  @override
  Widget build(BuildContext context) {
    final service = ref.watch(wakeServiceProvider);
    if (service == null) return const SizedBox.shrink();
    final status = ref.watch(expressSyncProvider).status;
    final error = _error;
    final failed = status?.state == SyncState.failed;
    return SectionCard(
      title: 'Last Express Sync',
      icon: Icons.bolt,
      subtitle: 'Run by the wake service of the Pi (also used by the members)',
      trailing: IconButton(
        tooltip: 'Refresh',
        icon: const Icon(Icons.refresh),
        onPressed: _load,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (error is SyncNotConfigured)
            const InfoBanner(
              icon: Icons.settings_suggest_outlined,
              text:
                  'Express Sync is not set up on the Raspberry Pi. Set SYNC_CMD '
                  'in the environment file of the wake service (see '
                  'docs/guide/02-raspberry-pi.md).',
            )
          else if (error != null)
            InfoBanner(icon: Icons.help_outline, text: describeError(error))
          else if (status == null)
            const Text('Reading…')
          else ...[
            Text(
              switch (status.state) {
                SyncState.idle => 'No sync since the service started.',
                SyncState.running =>
                  'Running since ${status.started == null ? '?' : formatDateTime(status.started!, seconds: false)}.',
                SyncState.done =>
                  'Finished ${status.finished == null ? '' : formatDateTime(status.finished!, seconds: false)}.',
                SyncState.failed =>
                  'Failed ${status.finished == null ? '' : formatDateTime(status.finished!, seconds: false)}.',
              },
              style: const TextStyle(fontWeight: FontWeight.w600),
            ),
            if (failed) ...[
              const SizedBox(height: 8),
              SyncFailureBody(status: status),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  OutlinedButton.icon(
                    onPressed: () {
                      Clipboard.setData(
                        ClipboardData(text: syncFailureText(status)),
                      );
                      showSnack(context, 'Copied to clipboard');
                    },
                    icon: const Icon(Icons.copy_all_outlined),
                    label: const Text('Copy'),
                  ),
                  if (mentionsForceEmpty(status.detail))
                    FilledButton.icon(
                      onPressed: () => forceSyncFlow(context, ref),
                      icon: const Icon(Icons.warning_amber_outlined),
                      label: const Text('Force sync…'),
                    ),
                ],
              ),
            ],
          ],
        ],
      ),
    );
  }
}
