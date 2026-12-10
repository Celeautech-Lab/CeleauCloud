import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/utils/format.dart';
import '../../providers/transfers_provider.dart';
import 'transfers_sheet.dart';

/// Running and failed transfers, at the bottom of the Cloud page. It goes away
/// by itself once everything succeeded.
class TransferBar extends ConsumerStatefulWidget {
  const TransferBar({super.key});

  @override
  ConsumerState<TransferBar> createState() => _TransferBarState();
}

class _TransferBarState extends ConsumerState<TransferBar> {
  /// Failures the user has already dismissed.
  final Set<int> _dismissed = {};

  @override
  Widget build(BuildContext context) {
    final tasks = ref.watch(transfersProvider);
    final active = tasks.where((t) => t.isActive).toList();
    final failed = tasks
        .where((t) => t.status == TransferStatus.failed && !_dismissed.contains(t.id))
        .toList();
    // A resumed transfer may fail again: show it again.
    _dismissed.removeAll(active.map((t) => t.id));
    if (active.isEmpty && failed.isEmpty) return const SizedBox.shrink();

    final theme = Theme.of(context);
    final String title;
    final String? detail;
    double? progress;
    if (active.isNotEmpty) {
      final uploads = active.where((t) => t.direction == TransferDirection.upload).length;
      final verb = uploads == active.length
          ? 'Uploading'
          : uploads == 0
          ? 'Downloading'
          : 'Transferring';
      title = active.length == 1
          ? '$verb ${active.single.title}'
          : '$verb ${active.length} items';
      final done = active.fold<int>(0, (a, t) => a + t.doneBytes);
      final total = active.fold<int>(0, (a, t) => a + t.totalBytes);
      final known = active.every((t) => t.totalBytes > 0);
      progress = known ? (done / total).clamp(0.0, 1.0) : null;
      detail = known
          ? '${formatBytes(done)} of ${formatBytes(total)}'
          : done > 0
          ? '${formatBytes(done)} received'
          : 'Preparing…';
    } else {
      title = failed.length == 1
          ? '${failed.single.title} failed'
          : '${failed.length} transfers failed';
      detail = failed.last.error;
    }

    return Material(
      color: theme.colorScheme.surfaceContainerHigh,
      child: SafeArea(
        top: false,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (active.isNotEmpty) LinearProgressIndicator(value: progress, minHeight: 3),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 6, 8, 6),
              child: Row(
                children: [
                  if (active.isEmpty) ...[
                    const Icon(Icons.error_outline),
                    const SizedBox(width: 12),
                  ],
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontWeight: FontWeight.w600),
                        ),
                        if (detail != null)
                          Text(
                            detail,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.bodySmall,
                          ),
                      ],
                    ),
                  ),
                  TextButton(
                    onPressed: () => showTransfersSheet(context),
                    child: const Text('Details'),
                  ),
                  TextButton(
                    onPressed: active.isNotEmpty
                        ? () => ref.read(transfersProvider.notifier).cancelAll()
                        : () => setState(() => _dismissed.addAll(failed.map((t) => t.id))),
                    child: Text(active.isNotEmpty ? 'Cancel' : 'Dismiss'),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
