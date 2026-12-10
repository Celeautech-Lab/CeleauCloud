import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/utils/format.dart';
import '../../core/widgets/common.dart';
import '../../core/widgets/dialogs.dart';
import '../../data/models/log_entry.dart';
import '../../providers/log_provider.dart';
import '../../providers/trash_provider.dart';
import '../../services/ssh/ssh_errors.dart';
import '../../services/trash/trash_service.dart';

class TrashPage extends ConsumerStatefulWidget {
  const TrashPage({super.key});

  static Future<void> open(BuildContext context) => Navigator.of(
    context,
  ).push(MaterialPageRoute<void>(builder: (_) => const TrashPage()));

  @override
  ConsumerState<TrashPage> createState() => _TrashPageState();
}

class _TrashPageState extends ConsumerState<TrashPage> {
  List<TrashEntry>? _entries;
  Object? _error;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    setState(() {
      _entries = null;
      _error = null;
    });
    try {
      final entries = await ref.read(trashServiceProvider)?.list() ?? [];
      if (mounted) setState(() => _entries = entries);
    } catch (e) {
      if (mounted) setState(() => _error = e);
    }
  }

  Future<void> _run(
    String progress,
    String done,
    Future<void> Function(TrashService trash) action,
  ) async {
    final trash = ref.read(trashServiceProvider);
    if (trash == null) return;
    final ok = await runWithProgress<bool>(context, progress, () async {
      await action(trash);
      return true;
    });
    if (ok == true) {
      ref.read(activitySinkProvider)(LogLevel.info, LogCategory.files, done);
      if (mounted) showSnack(context, done);
    }
    if (mounted) await _load();
  }

  Future<void> _delete(TrashEntry entry) async {
    final ok = await confirmDialog(
      context,
      title: 'Delete permanently?',
      message: '"${entry.name}" will be gone for good.',
      confirmLabel: 'Delete forever',
      icon: Icons.delete_forever_outlined,
    );
    if (ok && mounted) {
      await _run(
        'Deleting…',
        'Permanently deleted ${entry.name}',
        (t) => t.deleteForever(entry),
      );
    }
  }

  Future<void> _empty() async {
    final ok = await confirmDialog(
      context,
      title: 'Empty the trash?',
      message:
          'All ${_entries!.length} items will be deleted for good. This cannot '
          'be undone.',
      confirmLabel: 'Empty trash',
      icon: Icons.delete_forever_outlined,
    );
    if (ok && mounted) {
      await _run('Emptying…', 'Trash emptied', (t) => t.empty());
    }
  }

  String _subtitle(TrashEntry e) => [
    'From ${e.originalPath}',
    if (e.deletedAt != null)
      'deleted ${formatDateTime(e.deletedAt!.toLocal(), seconds: false)}',
    if (e.size != null) formatBytes(e.size),
  ].join(' · ');

  @override
  Widget build(BuildContext context) {
    final entries = _entries;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Trash'),
        actions: [
          IconButton(
            tooltip: 'Refresh',
            icon: const Icon(Icons.refresh),
            onPressed: _load,
          ),
          if (entries != null && entries.isNotEmpty)
            TextButton(onPressed: _empty, child: const Text('Empty trash')),
          const SizedBox(width: 8),
        ],
      ),
      body: _error != null
          ? EmptyState(
              icon: Icons.error_outline,
              title: 'Cannot open the trash',
              message: describeError(_error!),
              action: OutlinedButton(onPressed: _load, child: const Text('Retry')),
            )
          : entries == null
          ? const Center(child: CircularProgressIndicator())
          : entries.isEmpty
          ? const EmptyState(
              icon: Icons.delete_outline,
              title: 'The trash is empty',
              message: 'Deleted items stay here for 30 days.',
            )
          : ListView.builder(
              itemCount: entries.length + 1,
              itemBuilder: (context, i) {
                if (i == 0) {
                  return const Padding(
                    padding: EdgeInsets.all(12),
                    child: InfoBanner(
                      icon: Icons.schedule,
                      text:
                          'Items older than 30 days are deleted when the app '
                          'opens. The trash counts towards your quota.',
                    ),
                  );
                }
                final entry = entries[i - 1];
                return ListTile(
                  leading: Icon(
                    entry.isDir ? Icons.folder_outlined : Icons.insert_drive_file_outlined,
                  ),
                  title: Text(entry.name, overflow: TextOverflow.ellipsis),
                  subtitle: Text(_subtitle(entry), maxLines: 2),
                  trailing: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      IconButton(
                        tooltip: 'Restore',
                        icon: const Icon(Icons.restore),
                        onPressed: () => _run(
                          'Restoring…',
                          'Restored ${entry.name}',
                          (t) => t.restore(entry),
                        ),
                      ),
                      IconButton(
                        tooltip: 'Delete permanently',
                        icon: const Icon(Icons.delete_forever_outlined),
                        onPressed: () => _delete(entry),
                      ),
                    ],
                  ),
                );
              },
            ),
    );
  }
}
