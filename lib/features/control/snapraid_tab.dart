import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/theme/app_theme.dart';
import '../../core/widgets/common.dart';
import '../../core/widgets/dialogs.dart';
import '../../core/widgets/page_scaffold.dart';
import '../../data/models/node.dart';
import '../../providers/settings_provider.dart';
import '../../providers/ssh_providers.dart';
import '../../services/node_actions.dart';
import '../../services/snapraid/snapraid_config.dart';
import '../../services/ssh/ssh_errors.dart';
import '../settings/settings_page.dart';
import 'cron_editor.dart';
import 'snapraid_flows.dart';
import 'snapraid_status_card.dart';
import 'synchro_log_format.dart';

class SnapraidTab extends ConsumerWidget {
  const SnapraidTab({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final settings = ref.watch(settingsProvider);
    return PageBody(
      children: [
        ResponsiveWrap(
          minItemWidth: 420,
          children: [
            SectionCard(
              title: 'Express sync',
              icon: Icons.bolt,
              subtitle: 'Run SnapRAID on the NAS now, with live output',
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _CommandChip(
                    label: settings.expressSyncUseSudo ? 'as root' : 'as SSH user',
                    command: settings.expressSyncCommand,
                  ),
                  const SizedBox(height: 12),
                  FilledButton.icon(
                    onPressed: () => expressSyncFlow(context, ref),
                    icon: const Icon(Icons.sync),
                    label: const Text('Start sync'),
                  ),
                  const SizedBox(height: 8),
                  OutlinedButton.icon(
                    onPressed: () => forceSyncFlow(context, ref),
                    icon: const Icon(Icons.warning_amber_outlined),
                    label: const Text('Force sync…'),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    'Only when SnapRAID refuses to sync because files are missing, '
                    'and after checking that the disks are mounted.',
                    style: Theme.of(context).textTheme.bodySmall?.copyWith(
                      color: Theme.of(context).colorScheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
            ),
            const SnapraidStatusCard(),
            const LastExpressSyncCard(),
            const SnapraidConfigCard(),
            SectionCard(
              title: 'Nightly sync script',
              icon: Icons.nightlight_outlined,
              subtitle: 'The script scheduled on the Raspberry Pi',
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _CommandChip(
                    label: 'Pi',
                    command: settings.syncScriptPath.isEmpty
                        ? 'Not configured'
                        : settings.syncScriptPath,
                  ),
                  const SizedBox(height: 12),
                  OutlinedButton.icon(
                    onPressed: settings.syncScriptPath.isEmpty
                        ? () => SettingsPage.openSyncSettings(context)
                        : () => _runPiScript(context, ref),
                    icon: Icon(
                      settings.syncScriptPath.isEmpty
                          ? Icons.settings_outlined
                          : Icons.play_arrow,
                    ),
                    label: Text(
                      settings.syncScriptPath.isEmpty
                          ? 'Configure the sync paths'
                          : 'Run it now in the background',
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
        const SizedBox(height: 16),
        const SyncLogCard(),
        const SizedBox(height: 16),
        const CronEditorCard(),
      ],
    );
  }

  Future<void> _runPiScript(BuildContext context, WidgetRef ref) async {
    final ok = await confirmDialog(
      context,
      title: 'Run the sync script now?',
      message:
          'The Pi starts its sync script in the background (it keeps running '
          'if you close the app). Follow its progress in the sync log below.',
      confirmLabel: 'Run',
      icon: Icons.play_arrow,
    );
    if (!ok || !context.mounted) return;
    final done = await runWithProgress<bool>(
      context,
      'Starting the script on the Pi…',
      () async {
        await ref.read(nodeActionsProvider).runPiSyncScriptDetached();
        return true;
      },
    );
    if (done == true && context.mounted) {
      showSnack(context, 'Sync script started on the Pi');
    }
  }
}

/// The configuration file passed to every SnapRAID command.
class SnapraidConfigCard extends ConsumerWidget {
  const SnapraidConfigCard({super.key});

  Future<void> _edit(BuildContext context, WidgetRef ref) async {
    final value = await promptText(
      context,
      title: 'SnapRAID configuration file',
      label: 'Full path on the NAS',
      hint: '/etc/snapraid/omv-snapraid-<id>.conf',
      helper: 'Leave empty to detect it.',
      initial: ref.read(settingsProvider).snapraidConfigPath,
      monospace: true,
      validator: (v) => v.trim().isEmpty || v.trim().startsWith('/')
          ? null
          : 'A full path starts with /',
    );
    if (value == null) return;
    await ref
        .read(settingsProvider.notifier)
        .change((s) => s.copyWith(snapraidConfigPath: value.trim()));
  }

  Future<void> _check(BuildContext context, WidgetRef ref) async {
    final found = await runWithProgress<String>(
      context,
      'Looking on the NAS…',
      () async {
        final result = await ref
            .read(sshServiceProvider)
            .runAsRoot(
              NodeKind.nas,
              snapraidDetectScript(
                ref.read(settingsProvider).snapraidConfigPath,
              ),
              timeout: const Duration(seconds: 30),
            );
        if (!result.ok) {
          throw CommandFailedError(result.exitCode, result.output);
        }
        return result.stdout.trim();
      },
    );
    if (found == null || !context.mounted) return;
    final problem = found.startsWith(snapraidProblemMarker);
    await showTextDialog(
      context,
      title: problem ? 'No configuration' : 'Configuration found',
      text: problem
          ? found.substring(snapraidProblemMarker.length).trim()
          : found,
    );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final path = ref.watch(
      settingsProvider.select((s) => s.snapraidConfigPath),
    );
    return SectionCard(
      title: 'Configuration file',
      icon: Icons.description_outlined,
      subtitle: 'Passed to SnapRAID with -c',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _CommandChip(
            label: 'NAS',
            command: path.isEmpty ? 'Detected automatically' : path,
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              OutlinedButton.icon(
                onPressed: () => _check(context, ref),
                icon: const Icon(Icons.search),
                label: const Text('Check'),
              ),
              TextButton.icon(
                onPressed: () => _edit(context, ref),
                icon: const Icon(Icons.edit_outlined),
                label: const Text('Change'),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _CommandChip extends StatelessWidget {
  const _CommandChip({required this.label, required this.command});

  final String label;
  final String command;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: theme.colorScheme.surfaceContainer,
        borderRadius: BorderRadius.circular(10),
      ),
      child: Row(
        children: [
          Text(
            '$label  ',
            style: theme.textTheme.labelSmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
          Expanded(
            child: Text(
              command,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: AppTheme.mono(context, size: 12.5),
            ),
          ),
        ],
      ),
    );
  }
}

/// Last lines of synchro.log on the Pi.
class SyncLogCard extends ConsumerStatefulWidget {
  const SyncLogCard({super.key});

  @override
  ConsumerState<SyncLogCard> createState() => _SyncLogCardState();
}

class _SyncLogCardState extends ConsumerState<SyncLogCard> {
  final _scroll = ScrollController();
  String? _text;
  Object? _error;
  bool _loading = false;
  bool _loadedOnce = false;
  DateTime? _loadedAt;

  static const _choices = [200, 500, 2000, 0];

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final settings = ref.read(settingsProvider);
    if (settings.syncLogPath.trim().isEmpty) return;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final text = await ref.read(nodeActionsProvider).readSyncLog();
      if (!mounted) return;
      setState(() {
        _text = text;
        _loadedAt = DateTime.now();
      });
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (_scroll.hasClients) {
          _scroll.jumpTo(_scroll.position.maxScrollExtent);
        }
      });
    } catch (e) {
      if (mounted) setState(() => _error = e);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final settings = ref.watch(settingsProvider);
    final configured = settings.syncLogPath.trim().isNotEmpty;
    if (configured && !_loadedOnce) {
      _loadedOnce = true;
      WidgetsBinding.instance.addPostFrameCallback((_) => unawaited(_load()));
    }
    final theme = Theme.of(context);

    return SectionCard(
      title: 'Sync logs',
      icon: Icons.article_outlined,
      subtitle: configured
          ? '${settings.syncLogPath} on the Pi${_loadedAt == null ? '' : ' · loaded ${TimeOfDay.fromDateTime(_loadedAt!).format(context)}'}'
          : 'Set the path of synchro.log first',
      trailing: configured
          ? Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                PopupMenuButton<int>(
                  tooltip: 'Lines',
                  icon: const Icon(Icons.format_list_numbered),
                  initialValue: settings.syncLogLines,
                  onSelected: (v) async {
                    await ref
                        .read(settingsProvider.notifier)
                        .change((s) => s.copyWith(syncLogLines: v));
                    await _load();
                  },
                  itemBuilder: (_) => [
                    for (final v in _choices)
                      CheckedPopupMenuItem(
                        value: v,
                        checked: v == settings.syncLogLines,
                        child: Text(v == 0 ? 'Whole file' : 'Last $v lines'),
                      ),
                  ],
                ),
                IconButton(
                  tooltip: 'Log format',
                  icon: const Icon(Icons.info_outline),
                  onPressed: () => showSynchroLogFormat(context),
                ),
                IconButton(
                  tooltip: 'Copy',
                  icon: const Icon(Icons.copy_all_outlined),
                  onPressed: _text == null
                      ? null
                      : () {
                          Clipboard.setData(ClipboardData(text: _text!));
                          showSnack(context, 'Log copied');
                        },
                ),
                IconButton(
                  tooltip: 'Refresh',
                  icon: _loading
                      ? const SizedBox.square(
                          dimension: 18,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.refresh),
                  onPressed: _loading ? null : _load,
                ),
              ],
            )
          : null,
      child: !configured
          ? Align(
              alignment: Alignment.centerLeft,
              child: OutlinedButton.icon(
                onPressed: () => SettingsPage.openSyncSettings(context),
                icon: const Icon(Icons.settings_outlined),
                label: const Text('Configure the sync paths'),
              ),
            )
          : _error != null
          ? InfoBanner(
              icon: Icons.error_outline,
              text: _error is ConfigurationMissing
                  ? _error.toString()
                  : describeError(_error!),
            )
          : Container(
              height: 340,
              decoration: BoxDecoration(
                color: theme.colorScheme.surfaceContainerLow,
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: theme.colorScheme.outlineVariant),
              ),
              child: _text == null
                  ? const Center(child: CircularProgressIndicator())
                  : Scrollbar(
                      controller: _scroll,
                      child: SingleChildScrollView(
                        controller: _scroll,
                        padding: const EdgeInsets.all(12),
                        child: SelectableText(
                          _text!.isEmpty ? '(empty log)' : _text!,
                          style: AppTheme.mono(context, size: 12),
                        ),
                      ),
                    ),
            ),
    );
  }
}

