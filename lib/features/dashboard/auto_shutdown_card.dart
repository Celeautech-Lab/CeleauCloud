import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/widgets/common.dart';
import '../../core/widgets/dialogs.dart';
import '../../providers/auto_shutdown_provider.dart';
import '../../providers/shutdown_provider.dart';
import '../../services/power/auto_shutdown.dart';
import '../../services/ssh/ssh_errors.dart';

/// Administrator view of the NAS idle auto shutdown.
class AutoShutdownCard extends ConsumerWidget {
  const AutoShutdownCard({super.key});

  Future<void> _change(
    BuildContext context,
    WidgetRef ref,
    int minutes,
  ) async {
    await runWithProgress<bool>(
      context,
      'Updating the NAS…',
      () async {
        await setAutoShutdown(ref, minutes);
        return true;
      },
      errorTitle: 'Could not change the auto shutdown',
    );
  }

  Future<void> _dryRun(BuildContext context, WidgetRef ref, bool on) async {
    await runWithProgress<bool>(
      context,
      'Updating the NAS…',
      () async {
        await setAutoShutdownDryRun(ref, on);
        return true;
      },
      errorTitle: 'Could not change the test mode',
    );
  }

  Future<void> _askDelay(
    BuildContext context,
    WidgetRef ref,
    int current,
  ) async {
    final text = await promptText(
      context,
      title: 'Inactivity before shutdown (minutes)',
      initial: '$current',
      helper:
          'From $autoShutdownMinMinutes to $autoShutdownMaxMinutes minutes.',
      validator: (v) {
        final n = int.tryParse(v.trim());
        return n == null ||
                n < autoShutdownMinMinutes ||
                n > autoShutdownMaxMinutes
            ? 'Enter a whole number of minutes'
            : null;
      },
    );
    if (text == null || !context.mounted) return;
    await _change(context, ref, int.parse(text.trim()));
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(autoShutdownProvider);
    final status = state.value;
    // Nothing to show before a NAS connection exists.
    if (status == null && !state.hasError && !state.isLoading) {
      return const SizedBox.shrink();
    }
    final text = state.hasError
        ? 'Cannot read it: ${describeError(state.error!)}'
        : status == null
        ? 'Checking…'
        : status.describe(
            transfers: ref.watch(transferVerbsProvider).value ?? const {},
          );
    return SectionCard(
      title: 'Auto shutdown',
      icon: Icons.bedtime_outlined,
      subtitle: text,
      child: Wrap(
        spacing: 8,
        runSpacing: 8,
        children: [
          if (status != null && status.installed) ...[
            OutlinedButton.icon(
              onPressed: () => _askDelay(context, ref, status.minutes),
              icon: const Icon(Icons.timer_outlined),
              label: Text(
                status.enabled ? 'Delay: ${status.minutes} min' : 'Turn on',
              ),
            ),
            if (status.enabled)
              TextButton(
                onPressed: () => _change(context, ref, 0),
                child: const Text('Turn off'),
              ),
            if (status.enabled)
              FilterChip(
                label: const Text('Test mode (dry run)'),
                tooltip: 'Only log what would happen, never power off',
                selected: status.dryRun,
                onSelected: (on) => _dryRun(context, ref, on),
              ),
          ],
          TextButton.icon(
            onPressed: () => ref.invalidate(autoShutdownProvider),
            icon: const Icon(Icons.refresh),
            label: const Text('Check again'),
          ),
        ],
      ),
    );
  }
}
