import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/utils/format.dart';
import '../../providers/transfers_provider.dart';
import '../wake/wake_panel.dart';

Future<void> showTransfersSheet(BuildContext context) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    constraints: const BoxConstraints(maxWidth: 720),
    builder: (_) => const FractionallySizedBox(
      heightFactor: 0.7,
      child: _TransfersList(),
    ),
  );
}

class _TransfersList extends ConsumerWidget {
  const _TransfersList();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final tasks = ref.watch(transfersProvider).reversed.toList();
    final theme = Theme.of(context);
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 0, 12, 8),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  'Transfers',
                  style: theme.textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w700),
                ),
              ),
              TextButton(
                onPressed: tasks.any((t) => !t.isActive)
                    ? () => ref.read(transfersProvider.notifier).clearFinished()
                    : null,
                child: const Text('Clear finished'),
              ),
            ],
          ),
        ),
        const Divider(),
        if (tasks.any((t) => t.offline && t.status == TransferStatus.failed))
          ListTile(
            leading: const Icon(Icons.bedtime_outlined),
            title: const Text('The server stopped answering'),
            subtitle: const Text('Wake it up, then resume the transfers.'),
            trailing: OutlinedButton(
              onPressed: () => WakePage.open(context),
              child: const Text('Wake up server'),
            ),
          ),
        Expanded(
          child: tasks.isEmpty
              ? const Center(child: Text('No transfers'))
              : ListView.separated(
                  padding: const EdgeInsets.symmetric(vertical: 8),
                  itemCount: tasks.length,
                  separatorBuilder: (_, _) => const Divider(indent: 72),
                  itemBuilder: (context, i) => _TaskTile(task: tasks[i]),
                ),
        ),
      ],
    );
  }
}

class _TaskTile extends ConsumerWidget {
  const _TaskTile({required this.task});

  final TransferTask task;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final upload = task.direction == TransferDirection.upload;
    final status = switch (task.status) {
      TransferStatus.queued => 'Waiting…',
      TransferStatus.running =>
        task.totalBytes > 0
            ? '${formatBytes(task.doneBytes)} of ${formatBytes(task.totalBytes)}'
            : task.doneBytes > 0
            ? '${formatBytes(task.doneBytes)} received'
            : 'Preparing…',
      TransferStatus.done =>
        'Done · ${formatBytes(task.totalBytes)}${task.destination == null ? '' : ' → ${task.destination}'}',
      TransferStatus.failed => task.error ?? 'Failed',
      TransferStatus.cancelled => 'Cancelled',
    };
    return ListTile(
      leading: Icon(
        switch (task.status) {
          TransferStatus.done => Icons.check_circle_outline,
          TransferStatus.failed => Icons.error_outline,
          TransferStatus.cancelled => Icons.block,
          _ => upload ? Icons.upload : Icons.download,
        },
      ),
      title: Text(task.title, maxLines: 1, overflow: TextOverflow.ellipsis),
      subtitle: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (task.status == TransferStatus.running) ...[
            const SizedBox(height: 6),
            ClipRRect(
              borderRadius: BorderRadius.circular(4),
              child: LinearProgressIndicator(value: task.progress, minHeight: 4),
            ),
            const SizedBox(height: 4),
          ],
          Text(
            status,
            maxLines: 3,
            overflow: TextOverflow.ellipsis,
            style: theme.textTheme.bodySmall,
          ),
        ],
      ),
      trailing: task.isActive
          ? IconButton(
              tooltip: 'Cancel',
              icon: const Icon(Icons.close),
              onPressed: () => ref.read(transfersProvider.notifier).cancel(task.id),
            )
          : task.resumable
          ? TextButton(
              onPressed: () => ref.read(transfersProvider.notifier).resume(task.id),
              child: Text(upload ? 'Resume' : 'Retry'),
            )
          : null,
    );
  }
}
