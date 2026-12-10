import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/utils/cancel_token.dart';
import '../../core/widgets/dialogs.dart';
import '../../data/models/log_entry.dart';
import '../../providers/cloud_providers.dart';
import '../../providers/log_provider.dart';
import '../../providers/alerts_provider.dart';
import '../../providers/wake_provider.dart';
import '../../services/ssh/ssh_errors.dart';
import '../../services/wake/wake_service.dart';
import 'wake_settings_page.dart';

/// The one way to wake the server: the wake service of the Raspberry Pi.
/// Every "wake" button ends up here. True once the server is up.
Future<bool> wakeServerFlow(BuildContext context, WidgetRef ref) async {
  if (ref.read(wakeServiceProvider) == null) {
    final open = await confirmDialog(
      context,
      title: 'Wake service not set up',
      message:
          'The server is woken by the wake service of the Raspberry Pi. Enter '
          'its address and token first.',
      confirmLabel: 'Set it up',
      icon: Icons.power_settings_new,
    );
    if (open && context.mounted) await WakeSettingsPage.open(context);
    return false;
  }
  final up = await showDialog<bool>(
    context: context,
    barrierDismissible: false,
    builder: (_) => const _WakeDialog(),
  );
  if (up == true && context.mounted) showSnack(context, 'The server is up.');
  return up == true;
}

class _WakeDialog extends ConsumerStatefulWidget {
  const _WakeDialog();

  @override
  ConsumerState<_WakeDialog> createState() => _WakeDialogState();
}

class _WakeDialogState extends ConsumerState<_WakeDialog> {
  CancelToken? _cancel;
  WakePhase _phase = WakePhase.sending;
  Object? _error;

  @override
  void initState() {
    super.initState();
    unawaited(Future(_wake));
  }

  @override
  void dispose() {
    _cancel?.cancel();
    super.dispose();
  }

  Future<void> _wake() async {
    final service = ref.read(wakeServiceProvider);
    if (!mounted || service == null || _cancel != null) return;
    final cancel = _cancel = CancelToken();
    final log = ref.read(activitySinkProvider);
    final alerts = ref.read(alertsProvider.notifier);
    setState(() {
      _error = null;
      _phase = WakePhase.sending;
    });
    try {
      log(LogLevel.info, LogCategory.power, 'Wake-up requested');
      await wakeAndWait(
        wake: service,
        cancel: cancel,
        onPhase: (p) {
          if (mounted) setState(() => _phase = p);
        },
      );
      log(LogLevel.info, LogCategory.power, 'The server is awake');
      if (mounted) Navigator.pop(context, true);
    } on TransferCancelled {
      // The user stopped waiting.
    } catch (e) {
      log(LogLevel.error, LogCategory.power, 'Wake-up failed: ${describeError(e)}');
      alerts.record(
        origin: 'NAS unreachable',
        message: 'The NAS did not wake up: ${describeError(e)}',
      );
      if (mounted) setState(() => _error = e);
    } finally {
      _cancel = null;
    }
  }

  @override
  Widget build(BuildContext context) {
    final error = _error;
    return AlertDialog(
      icon: const Icon(Icons.power_settings_new, size: 32),
      title: Text(error == null ? 'Waking up the server' : 'Wake-up failed'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            error == null
                ? '${_phase.label}\nThis usually takes one to three minutes.'
                : describeError(error),
            textAlign: TextAlign.center,
          ),
          if (error == null) ...[
            const SizedBox(height: 16),
            const LinearProgressIndicator(),
          ],
        ],
      ),
      actions: [
        TextButton(
          onPressed: () {
            _cancel?.cancel();
            Navigator.pop(context, false);
          },
          child: Text(error == null ? 'Stop waiting' : 'Close'),
        ),
        if (error != null)
          FilledButton(onPressed: _wake, child: const Text('Try again')),
      ],
    );
  }
}

/// "FileBrowser does not answer": asks the wake service whether the server is
/// off, offers to wake it and waits until FileBrowser is back.
class WakePanel extends ConsumerStatefulWidget {
  const WakePanel({super.key, required this.onReady});

  /// Called when the server answers again, and by "Retry".
  final VoidCallback onReady;

  @override
  ConsumerState<WakePanel> createState() => _WakePanelState();
}

class _WakePanelState extends ConsumerState<WakePanel> {
  NasState? _state;
  Object? _error;
  bool _checking = false;
  WakePhase? _phase;
  CancelToken? _cancel;

  @override
  void initState() {
    super.initState();
    unawaited(_check());
  }

  @override
  void dispose() {
    _cancel?.cancel();
    super.dispose();
  }

  Future<void> _check() async {
    final service = ref.read(wakeServiceProvider);
    if (service == null || _checking) return;
    setState(() {
      _checking = true;
      _error = null;
      _state = null;
    });
    try {
      final state = await service.status();
      if (mounted) setState(() => _state = state);
    } catch (e) {
      if (mounted) setState(() => _error = e);
    } finally {
      if (mounted) setState(() => _checking = false);
    }
  }

  Future<void> _wake() async {
    final service = ref.read(wakeServiceProvider);
    final cloud = ref.read(cloudBackendProvider);
    if (service == null || _cancel != null) return;
    final cancel = _cancel = CancelToken();
    final log = ref.read(activitySinkProvider);
    final alerts = ref.read(alertsProvider.notifier);
    setState(() => _error = null);
    try {
      log(LogLevel.info, LogCategory.power, 'Wake-up requested');
      await wakeAndWait(
        wake: service,
        cloudHealthy: cloud?.isHealthy,
        cancel: cancel,
        onPhase: (p) {
          if (mounted) setState(() => _phase = p);
        },
      );
      log(LogLevel.info, LogCategory.power, 'The server is awake');
      if (!mounted) return;
      showSnack(context, WakePhase.ready.label);
      widget.onReady();
    } on TransferCancelled {
      // The user stopped waiting.
    } catch (e) {
      alerts.record(
        origin: 'NAS unreachable',
        message: 'The NAS did not wake up: ${describeError(e)}',
      );
      if (mounted) setState(() => _error = e);
    } finally {
      _cancel = null;
      if (mounted) setState(() => _phase = null);
    }
  }

  @override
  Widget build(BuildContext context) {
    ref.listen(wakeServiceProvider, (_, _) => unawaited(_check()));
    final theme = Theme.of(context);
    final configured = ref.watch(wakeServiceProvider) != null;
    final waking = _phase != null;
    final down = _state == NasState.down;

    final String title;
    final String message;
    if (waking) {
      title = 'Waking up the server';
      message = '${_phase!.label}\nThis usually takes one to three minutes.';
    } else if (!configured) {
      title = 'FileBrowser does not answer';
      message =
          'Check that Tailscale is connected. Set up the wake service of the '
          'Raspberry Pi to see whether the server is off and wake it from here.';
    } else if (_checking) {
      title = 'FileBrowser does not answer';
      message = 'Asking the wake service whether the server is on…';
    } else if (_error != null) {
      title = 'Cannot wake the server';
      message =
          '${describeError(_error!)}\nFileBrowser does not answer either.';
    } else if (down) {
      title = 'The server is off';
      message = 'Wake it up to reach your files.';
    } else {
      title = 'The server is on, FileBrowser is not answering';
      message =
          'The wake service says the server is on, but FileBrowser does not '
          'answer. It may still be starting, or its container is stopped.';
    }

    return Padding(
      padding: const EdgeInsets.all(24),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(down ? Icons.bedtime_outlined : Icons.cloud_off_outlined, size: 56),
          const SizedBox(height: 16),
          Text(
            title,
            textAlign: TextAlign.center,
            style: theme.textTheme.titleLarge?.copyWith(
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(height: 8),
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 420),
            child: Text(message, textAlign: TextAlign.center),
          ),
          if (waking || _checking) ...[
            const SizedBox(height: 16),
            const SizedBox(width: 280, child: LinearProgressIndicator()),
          ],
          const SizedBox(height: 20),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            alignment: WrapAlignment.center,
            children: [
              if (waking)
                OutlinedButton(
                  onPressed: () => _cancel?.cancel(),
                  child: const Text('Stop waiting'),
                )
              else ...[
                if (configured && (down || _error != null))
                  FilledButton.icon(
                    onPressed: _wake,
                    icon: const Icon(Icons.power_settings_new),
                    label: const Text('Wake up server'),
                  ),
                OutlinedButton.icon(
                  onPressed: () {
                    unawaited(_check());
                    widget.onReady();
                  },
                  icon: const Icon(Icons.refresh),
                  label: const Text('Retry'),
                ),
                TextButton(
                  onPressed: () => WakeSettingsPage.open(context),
                  child: Text(
                    configured ? 'Wake settings' : 'Set up the wake service',
                  ),
                ),
              ],
            ],
          ),
        ],
      ),
    );
  }
}

/// The panel on its own page (from the transfers list).
class WakePage extends StatelessWidget {
  const WakePage({super.key});

  static Future<void> open(BuildContext context) => Navigator.of(
    context,
  ).push(MaterialPageRoute<void>(builder: (_) => const WakePage()));

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Server')),
    body: Center(
      child: SingleChildScrollView(
        child: WakePanel(onReady: () {}),
      ),
    ),
  );
}
