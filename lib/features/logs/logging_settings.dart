import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/widgets/common.dart';
import '../../data/models/app_settings.dart';
import '../../data/models/log_entry.dart';
import '../../providers/log_provider.dart';
import '../../providers/settings_provider.dart';

/// What is recorded, and for how long.
class LoggingSettings extends ConsumerWidget {
  const LoggingSettings({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = ref.watch(settingsProvider);
    final count = ref.watch(activityLogProvider.select((l) => l.length));
    Future<void> apply(AppSettings Function(AppSettings s) edit) async {
      await ref.read(settingsProvider.notifier).change(edit);
      await ref.read(activityLogProvider.notifier).applyRetention();
    }

    return SectionCard(
      title: 'Recording',
      icon: Icons.receipt_long_outlined,
      subtitle:
          '$count entries stored on this device (app and activity) · secrets '
          'are never logged',
      child: Column(
        children: [
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('Record the logs'),
            subtitle: const Text(
              'App events, connections, transfers, syncs, power actions, errors',
            ),
            value: s.loggingEnabled,
            onChanged: (v) {
              if (!v) {
                ref
                    .read(activityLogProvider.notifier)
                    .info(LogCategory.app, 'Logging turned off');
              }
              unawaited(apply((s) => s.copyWith(loggingEnabled: v)));
            },
          ),
          ListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('Delete entries older than'),
            trailing: DropdownButton<int>(
              value: const [1, 7, 30, 90, 365, 0].contains(s.logRetentionDays)
                  ? s.logRetentionDays
                  : 30,
              underline: const SizedBox.shrink(),
              items: const [
                DropdownMenuItem(value: 1, child: Text('1 day')),
                DropdownMenuItem(value: 7, child: Text('7 days')),
                DropdownMenuItem(value: 30, child: Text('30 days')),
                DropdownMenuItem(value: 90, child: Text('90 days')),
                DropdownMenuItem(value: 365, child: Text('1 year')),
                DropdownMenuItem(value: 0, child: Text('Never')),
              ],
              onChanged: (v) => unawaited(
                apply((s) => s.copyWith(logRetentionDays: v ?? 30)),
              ),
            ),
          ),
          ListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('Maximum entries'),
            trailing: DropdownButton<int>(
              value:
                  const [500, 1000, 2000, 5000, 10000].contains(s.logMaxEntries)
                  ? s.logMaxEntries
                  : 2000,
              underline: const SizedBox.shrink(),
              items: const [
                DropdownMenuItem(value: 500, child: Text('500')),
                DropdownMenuItem(value: 1000, child: Text('1,000')),
                DropdownMenuItem(value: 2000, child: Text('2,000')),
                DropdownMenuItem(value: 5000, child: Text('5,000')),
                DropdownMenuItem(value: 10000, child: Text('10,000')),
              ],
              onChanged: (v) =>
                  unawaited(apply((s) => s.copyWith(logMaxEntries: v ?? 2000))),
            ),
          ),
        ],
      ),
    );
  }
}
