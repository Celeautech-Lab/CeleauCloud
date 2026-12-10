import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/theme/app_theme.dart';
import '../../core/utils/format.dart';
import '../../core/utils/shell.dart';
import '../../core/widgets/common.dart';
import '../../core/widgets/dialogs.dart';
import '../../providers/settings_provider.dart';
import '../../providers/ssh_providers.dart';
import '../../services/cron/crontab.dart';
import '../../services/ssh/ssh_errors.dart';
import '../settings/settings_page.dart';

/// View and edit the Pi's crontab entry for the nightly sync script.
class CronEditorCard extends ConsumerStatefulWidget {
  const CronEditorCard({super.key});

  @override
  ConsumerState<CronEditorCard> createState() => _CronEditorCardState();
}

class _CronEditorCardState extends ConsumerState<CronEditorCard> {
  Crontab? _crontab;
  Object? _error;
  bool _loading = false;
  bool _loadedOnce = false;

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final crontab = await ref.read(nodeActionsProvider).readCrontab();
      if (mounted) setState(() => _crontab = crontab);
    } catch (e) {
      if (mounted) setState(() => _error = e);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _save(Crontab updated, String summary) async {
    final ok = await runWithProgress<bool>(
      context,
      'Updating the crontab on the Pi…',
      () async {
        await ref
            .read(nodeActionsProvider)
            .writeCrontab(updated, summary: summary);
        return true;
      },
      errorTitle: 'Could not update the crontab',
    );
    if (ok == true && mounted) {
      showSnack(context, 'Schedule saved');
      await _load();
    }
  }

  Future<void> _edit(CronJob? job) async {
    final settings = ref.read(settingsProvider);
    final crontab = _crontab;
    if (crontab == null) return;
    final result = await showDialog<CronJob>(
      context: context,
      builder: (_) => CronJobDialog(
        initial: job,
        defaultCommand: _defaultCommand(settings.syncScriptPath, settings.syncLogPath),
      ),
    );
    if (result == null || !mounted) return;
    final updated = crontab.withJob(result, existing: job);
    await _save(
      updated,
      '${result.enabled ? '' : '(disabled) '}${result.schedule.describe()}',
    );
  }

  Future<void> _toggle(CronJob job, bool enabled) async {
    final crontab = _crontab;
    if (crontab == null) return;
    final updated = crontab.withJob(
      CronJob(
        lineIndex: job.lineIndex,
        enabled: enabled,
        schedule: job.schedule,
        command: job.command,
      ),
      existing: job,
    );
    await _save(updated, enabled ? 'sync job enabled' : 'sync job disabled');
  }

  Future<void> _delete(CronJob job) async {
    final crontab = _crontab;
    if (crontab == null) return;
    final ok = await confirmDialog(
      context,
      title: 'Remove this schedule?',
      message: 'The line will be deleted from the crontab:\n\n${job.toLine()}',
      confirmLabel: 'Remove',
      icon: Icons.delete_outline,
    );
    if (ok) await _save(crontab.without(job), 'sync job removed');
  }

  static String _defaultCommand(String script, String log) {
    final run = shPath(script);
    return log.trim().isEmpty ? run : '$run >> ${shPath(log)} 2>&1';
  }

  @override
  Widget build(BuildContext context) {
    final settings = ref.watch(settingsProvider);
    final script = settings.syncScriptPath.trim();
    if (script.isNotEmpty && !_loadedOnce) {
      _loadedOnce = true;
      WidgetsBinding.instance.addPostFrameCallback((_) => unawaited(_load()));
    }
    final jobs = _crontab?.jobsMatching(script) ?? const <CronJob>[];

    return SectionCard(
      title: 'Nightly sync schedule',
      icon: Icons.event_repeat,
      subtitle: script.isEmpty
          ? 'Set the sync script path first'
          : '${settings.cronUseRootCrontab ? 'root' : 'user'} crontab on the Pi',
      trailing: script.isEmpty
          ? null
          : IconButton(
              tooltip: 'Reload',
              onPressed: _loading ? null : _load,
              icon: _loading
                  ? const SizedBox.square(
                      dimension: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.refresh),
            ),
      child: script.isEmpty
          ? Align(
              alignment: Alignment.centerLeft,
              child: OutlinedButton.icon(
                onPressed: () => SettingsPage.openSyncSettings(context),
                icon: const Icon(Icons.settings_outlined),
                label: const Text('Configure the sync paths'),
              ),
            )
          : _error != null
          ? InfoBanner(icon: Icons.error_outline, text: describeError(_error!))
          : _crontab == null
          ? const Padding(
              padding: EdgeInsets.all(16),
              child: Center(child: CircularProgressIndicator()),
            )
          : Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (jobs.isEmpty)
                  const InfoBanner(
                    text:
                        'No crontab line runs the sync script yet. Create one '
                        'to sync automatically every night.',
                  ),
                for (final job in jobs) ...[
                  _JobTile(
                    job: job,
                    onToggle: (v) => _toggle(job, v),
                    onEdit: () => _edit(job),
                    onDelete: () => _delete(job),
                  ),
                  const SizedBox(height: 8),
                ],
                const SizedBox(height: 8),
                Align(
                  alignment: Alignment.centerLeft,
                  child: jobs.isEmpty
                      ? FilledButton.icon(
                          onPressed: () => _edit(null),
                          icon: const Icon(Icons.add_alarm),
                          label: const Text('Create schedule'),
                        )
                      : OutlinedButton.icon(
                          onPressed: () => _edit(null),
                          icon: const Icon(Icons.add),
                          label: const Text('Add another time'),
                        ),
                ),
              ],
            ),
    );
  }
}

class _JobTile extends StatelessWidget {
  const _JobTile({
    required this.job,
    required this.onToggle,
    required this.onEdit,
    required this.onDelete,
  });

  final CronJob job;
  final ValueChanged<bool> onToggle;
  final VoidCallback onEdit;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      padding: const EdgeInsets.fromLTRB(14, 10, 6, 10),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: theme.colorScheme.outlineVariant),
      ),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  job.schedule.describe(),
                  style: theme.textTheme.titleSmall?.copyWith(
                    fontWeight: FontWeight.w700,
                    decoration: job.enabled ? null : TextDecoration.lineThrough,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  job.toLine(),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: AppTheme.mono(context, size: 11.5).copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ),
          Switch(value: job.enabled, onChanged: onToggle),
          IconButton(tooltip: 'Edit', icon: const Icon(Icons.edit_outlined), onPressed: onEdit),
          IconButton(tooltip: 'Remove', icon: const Icon(Icons.delete_outline), onPressed: onDelete),
        ],
      ),
    );
  }
}

/// Schedule editor: presets (daily, weekly, every N hours, monthly) or a
/// custom 5-field expression.
class CronJobDialog extends StatefulWidget {
  const CronJobDialog({super.key, required this.initial, required this.defaultCommand});

  final CronJob? initial;
  final String defaultCommand;

  @override
  State<CronJobDialog> createState() => _CronJobDialogState();
}

class _CronJobDialogState extends State<CronJobDialog> {
  late CronFrequency _frequency;
  late int _hour;
  late int _minute;
  late int _weekday;
  late int _dayOfMonth;
  late int _everyHours;
  late bool _enabled;
  late final TextEditingController _custom;
  late final TextEditingController _command;
  String? _customError;

  @override
  void initState() {
    super.initState();
    final s = widget.initial?.schedule ?? CronSchedule.daily(3, 0);
    _frequency = s.frequency;
    _hour = s.hourValue.clamp(0, 23);
    _minute = s.minuteValue.clamp(0, 59);
    _weekday = s.weekdayValue;
    _dayOfMonth = s.dayOfMonthValue.clamp(1, 28);
    _everyHours = s.everyHoursValue.clamp(1, 12);
    _enabled = widget.initial?.enabled ?? true;
    _custom = TextEditingController(text: s.expression);
    _command = TextEditingController(
      text: widget.initial?.command ?? widget.defaultCommand,
    );
  }

  @override
  void dispose() {
    _custom.dispose();
    _command.dispose();
    super.dispose();
  }

  CronSchedule? get _schedule => switch (_frequency) {
    CronFrequency.daily => CronSchedule.daily(_hour, _minute),
    CronFrequency.weekly => CronSchedule.weekly(_weekday, _hour, _minute),
    CronFrequency.everyNHours => CronSchedule.everyNHours(_everyHours, _minute),
    CronFrequency.monthly => CronSchedule.monthly(_dayOfMonth, _hour, _minute),
    CronFrequency.custom => CronSchedule.tryParse(_custom.text),
  };

  Future<void> _pickTime() async {
    final picked = await showTimePicker(
      context: context,
      initialTime: TimeOfDay(hour: _hour, minute: _minute),
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context).copyWith(alwaysUse24HourFormat: true),
        child: child!,
      ),
    );
    if (picked != null) {
      setState(() {
        _hour = picked.hour;
        _minute = picked.minute;
      });
    }
  }

  void _submit() {
    final schedule = _schedule;
    if (schedule == null) {
      setState(
        () => _customError =
            'Use 5 fields: minute hour day-of-month month day-of-week',
      );
      return;
    }
    if (_command.text.trim().isEmpty) return;
    Navigator.pop(
      context,
      CronJob(
        lineIndex: widget.initial?.lineIndex ?? -1,
        enabled: _enabled,
        schedule: schedule,
        command: _command.text.trim(),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final schedule = _schedule;
    final needsTime = _frequency == CronFrequency.daily ||
        _frequency == CronFrequency.weekly ||
        _frequency == CronFrequency.monthly;

    return AlertDialog(
      title: Text(widget.initial == null ? 'New sync schedule' : 'Edit sync schedule'),
      content: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 520, minWidth: 300),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              DropdownButtonFormField<CronFrequency>(
                initialValue: _frequency,
                decoration: const InputDecoration(labelText: 'Frequency'),
                items: [
                  for (final f in CronFrequency.values)
                    DropdownMenuItem(value: f, child: Text(f.label)),
                ],
                onChanged: (f) => setState(() => _frequency = f ?? _frequency),
              ),
              const SizedBox(height: 12),
              if (_frequency == CronFrequency.weekly) ...[
                DropdownButtonFormField<int>(
                  initialValue: _weekday,
                  decoration: const InputDecoration(labelText: 'Day of the week'),
                  items: [
                    for (var d = 0; d < 7; d++)
                      DropdownMenuItem(value: d, child: Text(weekdayNames[d])),
                  ],
                  onChanged: (v) => setState(() => _weekday = v ?? _weekday),
                ),
                const SizedBox(height: 12),
              ],
              if (_frequency == CronFrequency.monthly) ...[
                DropdownButtonFormField<int>(
                  initialValue: _dayOfMonth,
                  decoration: const InputDecoration(labelText: 'Day of the month'),
                  items: [
                    for (var d = 1; d <= 28; d++)
                      DropdownMenuItem(value: d, child: Text('$d')),
                  ],
                  onChanged: (v) => setState(() => _dayOfMonth = v ?? _dayOfMonth),
                ),
                const SizedBox(height: 12),
              ],
              if (_frequency == CronFrequency.everyNHours) ...[
                DropdownButtonFormField<int>(
                  initialValue: _everyHours,
                  decoration: const InputDecoration(labelText: 'Every'),
                  items: [
                    for (final h in const [1, 2, 3, 4, 6, 8, 12])
                      DropdownMenuItem(value: h, child: Text(h == 1 ? 'hour' : '$h hours')),
                  ],
                  onChanged: (v) => setState(() => _everyHours = v ?? _everyHours),
                ),
                const SizedBox(height: 12),
                DropdownButtonFormField<int>(
                  initialValue: _minute,
                  decoration: const InputDecoration(labelText: 'At minute'),
                  items: [
                    for (var m = 0; m < 60; m += 5)
                      DropdownMenuItem(value: m, child: Text(':${m.toString().padLeft(2, '0')}')),
                    if (_minute % 5 != 0)
                      DropdownMenuItem(value: _minute, child: Text(':$_minute')),
                  ],
                  onChanged: (v) => setState(() => _minute = v ?? _minute),
                ),
                const SizedBox(height: 12),
              ],
              if (needsTime) ...[
                OutlinedButton.icon(
                  onPressed: _pickTime,
                  icon: const Icon(Icons.schedule),
                  label: Text('At ${formatHourMinute(_hour, _minute)}'),
                ),
                const SizedBox(height: 12),
              ],
              if (_frequency == CronFrequency.custom) ...[
                TextField(
                  controller: _custom,
                  style: AppTheme.mono(context),
                  decoration: InputDecoration(
                    labelText: 'Cron expression',
                    helperText: 'minute hour day-of-month month day-of-week',
                    errorText: _customError,
                  ),
                  onChanged: (_) => setState(() => _customError = null),
                ),
                const SizedBox(height: 12),
              ],
              TextField(
                controller: _command,
                style: AppTheme.mono(context, size: 12),
                minLines: 1,
                maxLines: 3,
                decoration: const InputDecoration(
                  labelText: 'Command',
                  helperText: 'Defaults to the sync script, output appended to the sync log',
                ),
              ),
              const SizedBox(height: 8),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Enabled'),
                value: _enabled,
                onChanged: (v) => setState(() => _enabled = v),
              ),
              const SizedBox(height: 4),
              Text(
                schedule == null
                    ? 'Invalid schedule'
                    : '${schedule.describe()}\n${_enabled ? '' : '# '}${schedule.expression} ${_command.text.trim()}',
                style: AppTheme.mono(context, size: 11.5),
              ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
        FilledButton(onPressed: _submit, child: const Text('Save')),
      ],
    );
  }
}
