import 'dart:convert';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/constants.dart';
import '../../core/utils/format.dart';
import '../../core/utils/picker_cache.dart';
import '../../core/widgets/common.dart';
import '../../core/widgets/dialogs.dart';
import '../../core/widgets/page_scaffold.dart';
import '../../data/models/log_entry.dart';
import '../../providers/log_provider.dart';
import '../../providers/settings_provider.dart';
import 'logging_settings.dart';

enum _LevelFilter { all, info, error }

class LogsPage extends ConsumerStatefulWidget {
  const LogsPage({super.key});

  @override
  ConsumerState<LogsPage> createState() => _LogsPageState();
}

class _LogsPageState extends ConsumerState<LogsPage>
    with SingleTickerProviderStateMixin {
  /// One tab per journal: "App logs" and "Activity logs".
  late final TabController _tabs =
      TabController(length: LogJournal.values.length, vsync: this)
        ..addListener(() {
          // The categories differ from one journal to the other.
          if (_tabs.indexIsChanging) return;
          setState(() => _category = null);
        });

  LogJournal get _journal => LogJournal.values[_tabs.index];

  @override
  void dispose() {
    _tabs.dispose();
    super.dispose();
  }

  _LevelFilter _filter = _LevelFilter.all;
  LogCategory? _category;
  String _query = '';

  List<LogEntry> _visible(List<LogEntry> all) {
    final q = _query.trim().toLowerCase();
    return all.reversed.where((e) {
      if (!_journal.holds(e.category)) return false;
      final level = switch (_filter) {
        _LevelFilter.all => true,
        _LevelFilter.info => e.level == LogLevel.info,
        _LevelFilter.error => e.level == LogLevel.error,
      };
      if (!level) return false;
      if (_category != null && e.category != _category) return false;
      if (q.isNotEmpty && !e.message.toLowerCase().contains(q)) return false;
      return true;
    }).toList();
  }

  Future<void> _export(List<LogEntry> entries) async {
    if (entries.isEmpty) {
      showSnack(context, 'Nothing to export');
      return;
    }
    final now = DateTime.now();
    final header = [
      '# ${AppInfo.name} ${AppInfo.version} ${_journal.label.toLowerCase()}',
      '# Exported ${formatDateTime(now)} · ${entries.length} entries'
          '${_filter == _LevelFilter.all ? '' : ' · filter: ${_filter.name}'}',
      '',
    ];
    // Oldest first in the file, like a classic log.
    final lines = [...header, ...entries.reversed.map((e) => e.toLine())];
    final bytes = Uint8List.fromList(utf8.encode('${lines.join('\n')}\n'));
    try {
      final uri = await FilePicker.saveFile(
        fileName: 'celeaucloud-${_journal.name}-${fileStamp(now)}.log',
        bytes: bytes,
        mimeType: 'text/plain',
        dialogTitle: 'Export ${_journal.label.toLowerCase()}',
      );
      if (uri != null && mounted) {
        showSnack(context, 'Log exported (${entries.length} entries)');
        ref
            .read(activityLogProvider.notifier)
            .info(
              LogCategory.app,
              '${_journal.label} exported (${entries.length} entries)',
            );
      }
    } catch (e) {
      if (mounted) await showErrorDialog(context, e, title: 'Export failed');
    } finally {
      await clearPickerCache();
    }
  }

  Future<void> _clear() async {
    final ok = await confirmDialog(
      context,
      title: 'Clear the ${_journal.label.toLowerCase()}?',
      message:
          'The ${_journal.label.toLowerCase()} stored on this device will be '
          'deleted. The other journal is kept.',
      confirmLabel: 'Clear',
      icon: Icons.delete_sweep_outlined,
    );
    if (ok) {
      await ref.read(activityLogProvider.notifier).clear(journal: _journal);
    }
  }

  /// Whether to record, and for how long: one setting for both journals.
  void _openRecordingSettings() {
    // After the menu has closed.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      showDialog<void>(
        context: context,
        builder: (context) => Dialog(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 520),
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(8),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  const LoggingSettings(),
                  Padding(
                    padding: const EdgeInsets.all(8),
                    child: TextButton(
                      onPressed: () => Navigator.pop(context),
                      child: const Text('Done'),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
    });
  }

  @override
  Widget build(BuildContext context) {
    final all = ref.watch(activityLogProvider);
    final enabled = ref.watch(settingsProvider.select((s) => s.loggingEnabled));
    final entries = _visible(all);
    final mine = all.where((e) => _journal.holds(e.category)).toList();
    final errors = mine.where((e) => e.isError).length;

    final list = Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
          child: Wrap(
            spacing: 12,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              SegmentedButton<_LevelFilter>(
                showSelectedIcon: false,
                segments: [
                  ButtonSegment(
                    value: _LevelFilter.all,
                    label: Text('All (${mine.length})'),
                  ),
                  ButtonSegment(
                    value: _LevelFilter.info,
                    label: const Text('Info'),
                  ),
                  ButtonSegment(
                    value: _LevelFilter.error,
                    label: Text('Error ($errors)'),
                  ),
                ],
                selected: {_filter},
                onSelectionChanged: (s) => setState(() => _filter = s.first),
              ),
              DropdownButton<LogCategory?>(
                value: _category,
                hint: const Text('All categories'),
                underline: const SizedBox.shrink(),
                items: [
                  const DropdownMenuItem(
                    value: null,
                    child: Text('All categories'),
                  ),
                  for (final c in _journal.categories)
                    DropdownMenuItem(value: c, child: Text(c.label)),
                ],
                onChanged: (c) => setState(() => _category = c),
              ),
              SizedBox(
                width: 260,
                child: TextField(
                  decoration: const InputDecoration(
                    prefixIcon: Icon(Icons.search),
                    hintText: 'Search',
                  ),
                  onChanged: (v) => setState(() => _query = v),
                ),
              ),
            ],
          ),
        ),
        if (!enabled)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
            child: InfoBanner(
              icon: Icons.pause_circle_outline,
              text: 'Recording is turned off: new events are not logged.',
              action: TextButton(
                onPressed: _openRecordingSettings,
                child: const Text('Recording settings'),
              ),
            ),
          ),
        const Divider(),
        Expanded(
          child: entries.isEmpty
              ? EmptyState(
                  icon: Icons.receipt_long_outlined,
                  title: mine.isEmpty
                      ? 'Nothing logged yet'
                      : 'No matching entries',
                  message: mine.isEmpty
                      ? switch (_journal) {
                          LogJournal.app =>
                            'The start of the app, the lock, the settings and the '
                                'connections will appear here.',
                          LogJournal.activity =>
                            'Transfers, USB copies, syncs, power actions and '
                                'updates will appear here.',
                        }
                      : null,
                )
              : ListView.separated(
                  itemCount: entries.length,
                  separatorBuilder: (_, _) => const Divider(indent: 56),
                  itemBuilder: (context, i) => _LogTile(entry: entries[i]),
                ),
        ),
      ],
    );

    return PageScaffold(
      title: 'Logs',
      actions: [
        IconButton(
          tooltip: 'Export (.log)',
          icon: const Icon(Icons.save_alt),
          onPressed: () => _export(entries),
        ),
        IconButton(
          tooltip: 'Clear this journal',
          icon: const Icon(Icons.delete_sweep_outlined),
          onPressed: mine.isEmpty ? null : _clear,
        ),
        // What is recorded, and for how long, is the same for both journals.
        PopupMenuButton<void>(
          tooltip: 'More',
          itemBuilder: (context) => [
            PopupMenuItem(
              onTap: _openRecordingSettings,
              child: const ListTile(
                contentPadding: EdgeInsets.zero,
                leading: Icon(Icons.tune),
                title: Text('Recording settings'),
              ),
            ),
          ],
        ),
      ],
      bottom: TabBar(
        controller: _tabs,
        tabs: [for (final j in LogJournal.values) Tab(text: j.label)],
      ),
      body: list,
    );
  }
}

class _LogTile extends StatelessWidget {
  const _LogTile({required this.entry});

  final LogEntry entry;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return ListTile(
      leading: Icon(entry.isError ? Icons.error : Icons.info_outline),
      title: SelectableText(
        entry.message,
        style: TextStyle(
          fontWeight: entry.isError ? FontWeight.w700 : FontWeight.w400,
        ),
      ),
      subtitle: Text(
        '${formatDateTime(entry.time)} · ${entry.category.label}',
        style: theme.textTheme.bodySmall?.copyWith(
          color: theme.colorScheme.onSurfaceVariant,
        ),
      ),
    );
  }
}
