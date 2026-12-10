import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/widgets/common.dart';
import '../../core/widgets/dialogs.dart';
import '../../core/widgets/page_scaffold.dart';
import '../../providers/alerts_provider.dart';
import '../../providers/health_provider.dart';
import '../../services/health/alert_book.dart';

/// One line per alert: date, severity, origin and message, to paste in a report.
String alertsAsText(List<AlertEntry> entries) => [
  for (final e in entries)
    '${_stamp(e.at.toLocal())}  '
        '${e.severity == AlertSeverity.critical ? 'CRITICAL' : 'warning'}  '
        '${e.origin}: ${e.message}',
].join('\n');

String _two(int n) => n.toString().padLeft(2, '0');

String _stamp(DateTime t) =>
    '${t.year}-${_two(t.month)}-${_two(t.day)} ${_two(t.hour)}:${_two(t.minute)}';

/// Administrators: everything that went wrong on the NAS and the Raspberry Pi,
/// newest first, kept 90 days. Nothing is sent to the phone: look here.
class AlertsPage extends ConsumerWidget {
  const AlertsPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final book = ref.watch(alertsProvider);
    final notifier = ref.read(alertsProvider.notifier);
    final entries = book.entries;
    return PageScaffold(
      title: 'Alerts',
      actions: [
        IconButton(
          tooltip: 'Check again',
          icon: const Icon(Icons.refresh),
          onPressed: () => ref.invalidate(healthProvider),
        ),
        IconButton(
          tooltip: 'Copy all',
          icon: const Icon(Icons.copy_all_outlined),
          onPressed: entries.isEmpty
              ? null
              : () async {
                  await Clipboard.setData(
                    ClipboardData(text: alertsAsText(entries)),
                  );
                  if (context.mounted) showSnack(context, 'Alerts copied.');
                },
        ),
        IconButton(
          tooltip: 'Mark all as read',
          icon: const Icon(Icons.done_all),
          onPressed: book.unread == 0 ? null : notifier.markAllRead,
        ),
      ],
      body: PageBody(
        maxWidth: 820,
        children: [
          const InfoBanner(
            text:
                'No notification is ever sent: look here once a week. The list '
                'keeps 90 days. A problem that is still there comes back as '
                'unread the next day.',
          ),
          if (entries.isEmpty)
            const EmptyState(
              icon: Icons.check_circle_outline,
              title: 'No alert',
              message:
                  'Problems of the sync, the scrub, the disks, the free space '
                  'and the backups are listed here.',
            )
          else
            for (final e in entries)
              _AlertTile(
                entry: e,
                onToggle: () => notifier.markRead(e.key, read: !e.read),
              ),
        ],
      ),
    );
  }
}

class _AlertTile extends StatelessWidget {
  const _AlertTile({required this.entry, required this.onToggle});

  final AlertEntry entry;
  final VoidCallback onToggle;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final critical = entry.severity == AlertSeverity.critical;
    return Card(
      child: ListTile(
        leading: Icon(
          critical ? Icons.error_outline : Icons.warning_amber_outlined,
          semanticLabel: critical ? 'Critical' : 'Warning',
        ),
        title: Text(
          entry.message,
          style: entry.read
              ? null
              : const TextStyle(fontWeight: FontWeight.w700),
        ),
        subtitle: Text(
          '${_stamp(entry.at.toLocal())} · ${entry.origin}'
          '${entry.condition ? ' · still checked' : ''}',
          style: theme.textTheme.bodySmall,
        ),
        trailing: Wrap(
          spacing: 0,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            IconButton(
              tooltip: 'Copy',
              icon: const Icon(Icons.copy_outlined, size: 20),
              onPressed: () async {
                await Clipboard.setData(
                  ClipboardData(text: alertsAsText([entry])),
                );
                if (context.mounted) showSnack(context, 'Alert copied.');
              },
            ),
            IconButton(
              tooltip: entry.read ? 'Mark as unread' : 'Mark as read',
              icon: Icon(
                entry.read ? Icons.circle_outlined : Icons.circle,
                size: 16,
              ),
              onPressed: onToggle,
            ),
          ],
        ),
        onTap: entry.read ? null : onToggle,
      ),
    );
  }
}
