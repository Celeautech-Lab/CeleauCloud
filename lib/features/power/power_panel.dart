import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/widgets/common.dart';
import '../../data/models/node.dart';
import '../../providers/nodes_provider.dart';
import '../../providers/session_provider.dart';
import '../../providers/wake_provider.dart';
import '../../services/node_actions.dart';
import '../../services/ssh/ssh_errors.dart';
import '../../services/wake/wake_service.dart';
import '../control/action_flows.dart';
import '../dashboard/auto_shutdown_card.dart';
import '../wake/wake_panel.dart';
import '../wake/wake_settings_page.dart';

Future<void> showPowerPanel(BuildContext context) =>
    showDialog<void>(context: context, builder: (_) => const PowerPanel());

/// The small panel behind "Power" (administrators) and "Wake" (members). Waking
/// and the state of the NAS go through the wake service for everyone; shutting
/// it down and the auto shutdown need SSH, so administrators only.
class PowerPanel extends ConsumerStatefulWidget {
  const PowerPanel({super.key});

  @override
  ConsumerState<PowerPanel> createState() => _PowerPanelState();
}

class _PowerPanelState extends ConsumerState<PowerPanel> {
  NasState? _state;
  Object? _error;
  bool _checking = false;

  @override
  void initState() {
    super.initState();
    unawaited(_check());
  }

  Future<void> _check() async {
    final service = ref.read(wakeServiceProvider);
    if (service == null || _checking) return;
    setState(() {
      _checking = true;
      _error = null;
    });
    try {
      final state = await service.status();
      if (mounted) setState(() => _state = state);
    } catch (e) {
      if (mounted) {
        setState(() {
          _state = null;
          _error = e;
        });
      }
    } finally {
      if (mounted) setState(() => _checking = false);
    }
  }

  Future<void> _wake(bool admin) async {
    // The dashboard figures are read over SSH: administrators only.
    if (admin) {
      await wakeNasFlow(context, ref);
    } else {
      await wakeServerFlow(context, ref);
    }
    if (mounted) await _check();
  }

  @override
  Widget build(BuildContext context) {
    ref.listen(wakeServiceProvider, (_, _) => unawaited(_check()));
    final admin = ref.watch(isAdminProvider);
    final configured = ref.watch(wakeServiceProvider) != null;
    final nasConfigured =
        admin &&
        (ref.watch(nodeConfigsProvider)[NodeKind.nas]?.isConfigured ?? false);
    final (icon, state) = !configured
        ? (Icons.help_outline, 'Wake service not set up')
        : _checking
        ? (Icons.hourglass_empty, 'Checking the NAS…')
        : switch (_state) {
            NasState.up => (Icons.check_circle_outline, 'The NAS is on'),
            NasState.down => (Icons.bedtime_outlined, 'The NAS is off'),
            null => (Icons.help_outline, 'State unknown'),
          };

    return AlertDialog(
      title: Text(admin ? 'Power' : 'Wake'),
      scrollable: true,
      content: SizedBox(
        width: 420,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              children: [
                Icon(icon),
                const SizedBox(width: 12),
                Expanded(child: Text(state)),
                if (configured)
                  IconButton(
                    tooltip: 'Check again',
                    icon: const Icon(Icons.refresh),
                    onPressed: _checking ? null : _check,
                  ),
              ],
            ),
            if (_error != null) ...[
              const SizedBox(height: 8),
              InfoBanner(
                icon: Icons.error_outline,
                text: describeError(_error!),
              ),
            ],
            const SizedBox(height: 12),
            FilledButton.icon(
              onPressed: configured ? () => _wake(admin) : null,
              icon: const Icon(Icons.power_settings_new),
              label: const Text('Wake NAS'),
            ),
            if (!configured) ...[
              const SizedBox(height: 8),
              TextButton(
                onPressed: () => WakeSettingsPage.open(context),
                child: const Text('Set up the wake service'),
              ),
            ],
            if (admin) ...[
              const SizedBox(height: 8),
              OutlinedButton.icon(
                onPressed: nasConfigured
                    ? () async {
                        await powerFlow(
                          context,
                          ref,
                          NodeKind.nas,
                          PowerAction.shutdown,
                        );
                        if (mounted) await _check();
                      }
                    : null,
                icon: const Icon(Icons.power_off_outlined),
                label: const Text('Shut down NAS'),
              ),
              const SizedBox(height: 16),
              const AutoShutdownCard(),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Close'),
        ),
      ],
    );
  }
}
