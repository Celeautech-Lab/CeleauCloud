import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/utils/format.dart';
import '../../core/widgets/common.dart';
import '../../providers/auto_shutdown_provider.dart';
import '../../providers/shutdown_provider.dart';
import '../../services/node_actions.dart';
import '../../services/power/shutdown_guard.dart';

enum ShutdownChoice { cancel, wait, anyway }

/// "Marie (phone) is still uploading 37 files (1.2 GB left)." and the three
/// ways forward. Shown only when something transfers.
Future<ShutdownChoice> askAboutTransfers(
  BuildContext context,
  WidgetRef ref, {
  required ShutdownCheck check,
  required PowerAction action,
}) async {
  final autoOn = ref.read(autoShutdownProvider).value?.active ?? false;
  final verb = action.label.toLowerCase();
  final answer = await showDialog<ShutdownChoice>(
    context: context,
    builder: (context) => AlertDialog(
      icon: const Icon(Icons.swap_vert_circle_outlined, size: 32),
      title: Text('Transfers in progress'),
      content: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 460),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (final line in check.messages(formatBytes: formatBytes))
                Padding(
                  padding: const EdgeInsets.only(bottom: 6),
                  child: Text(line),
                ),
              const SizedBox(height: 6),
              Text(
                'The $verb stops them. A file being sent is left unfinished '
                'and has to be sent again.',
              ),
              if (check.problem != null) ...[
                const SizedBox(height: 10),
                InfoBanner(icon: Icons.help_outline, text: check.problem!),
              ],
              if (!autoOn) ...[
                const SizedBox(height: 10),
                const InfoBanner(
                  text:
                      'Auto shutdown is off: if you close the app while '
                      'waiting, the NAS stays on.',
                ),
              ],
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context, ShutdownChoice.cancel),
          child: const Text('Cancel'),
        ),
        OutlinedButton(
          onPressed: () => Navigator.pop(context, ShutdownChoice.anyway),
          child: Text('${action.label} anyway'),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(context, ShutdownChoice.wait),
          child: Text('${action.label} when transfers finish'),
        ),
      ],
    ),
  );
  return answer ?? ShutdownChoice.cancel;
}

/// The waiting shutdown, with its countdown, on top of every page.
class PendingShutdownBar extends ConsumerStatefulWidget {
  const PendingShutdownBar({super.key});

  @override
  ConsumerState<PendingShutdownBar> createState() => _PendingShutdownBarState();
}

class _PendingShutdownBarState extends ConsumerState<PendingShutdownBar> {
  Timer? _tick;

  @override
  void initState() {
    super.initState();
    _tick = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted && ref.read(pendingShutdownProvider)?.quietUntil != null) {
        setState(() {});
      }
    });
  }

  @override
  void dispose() {
    _tick?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final pending = ref.watch(pendingShutdownProvider);
    if (pending == null) return const SizedBox.shrink();
    final theme = Theme.of(context);
    final until = pending.quietUntil;
    final left = until == null
        ? null
        : (until.difference(DateTime.now()).isNegative
              ? Duration.zero
              : until.difference(DateTime.now()));
    final text = pending.error != null
        ? 'Cannot check the NAS: ${pending.error}'
        : left != null
        ? '${pending.action.label} in ${_clock(left)}: nothing is transferring.'
        : 'Waiting for the transfers to end before the '
              '${pending.action.label.toLowerCase()}. '
              '${pending.messages.join(' ')}';
    return Material(
      color: theme.colorScheme.onSurface,
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 8, 8),
          child: Row(
            children: [
              Icon(Icons.hourglass_top, color: theme.colorScheme.surface),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  text,
                  style: TextStyle(color: theme.colorScheme.surface),
                ),
              ),
              TextButton(
                style: TextButton.styleFrom(
                  foregroundColor: theme.colorScheme.surface,
                ),
                onPressed: () =>
                    ref.read(pendingShutdownProvider.notifier).cancel(),
                child: const Text('Cancel'),
              ),
            ],
          ),
        ),
      ),
    );
  }

  static String _clock(Duration d) {
    final m = d.inMinutes;
    final s = d.inSeconds % 60;
    return '$m:${s.toString().padLeft(2, '0')}';
  }
}
