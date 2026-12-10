import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/constants.dart';
import '../../core/widgets/brand.dart';
import '../../core/widgets/common.dart';
import '../../data/models/app_settings.dart';
import '../../providers/session_provider.dart';
import '../../providers/settings_provider.dart';
import '../../providers/wake_provider.dart';
import '../../services/cloud/cloud_backend.dart';
import '../../services/ssh/ssh_errors.dart';
import '../../services/wake/wake_service.dart';
import '../settings/config_transfer.dart';
import '../settings/filebrowser_settings_page.dart';
import '../wake/wake_panel.dart';
import '../wake/wake_settings_page.dart';

/// Shown until the server has told who the user is.
class SignInScreen extends ConsumerWidget {
  const SignInScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final state = ref.watch(sessionProvider);
    final dark = theme.brightness == Brightness.dark;
    final unreachable = state.error is CloudUnreachableException;
    return Scaffold(
      appBar: AppBar(
        title: const BrandLogo.square(height: 28),
        actions: [
          IconButton(
            tooltip: dark ? 'Light theme' : 'Dark theme',
            icon: Icon(dark ? Icons.light_mode : Icons.dark_mode),
            onPressed: () => ref
                .read(settingsProvider.notifier)
                .change(
                  (s) => s.copyWith(
                    themeMode: dark ? AppThemeMode.light : AppThemeMode.dark,
                  ),
                ),
          ),
          const SizedBox(width: 8),
        ],
      ),
      body: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(16),
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 760),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    'Welcome to ${AppInfo.name}',
                    style: theme.textTheme.headlineMedium?.copyWith(
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                  const SizedBox(height: 8),
                  const Text(
                    'Sign in with your FileBrowser account. The server decides '
                    'what you can do: administrators get the NAS tools, family '
                    'members get their cloud. Tailscale must be connected.',
                  ),
                  const SizedBox(height: 16),
                  // The server may be asleep: the wake service comes first.
                  if (unreachable) ...[
                    InfoBanner(
                      icon: Icons.cloud_off_outlined,
                      text: describeError(state.error!),
                    ),
                    const SizedBox(height: 8),
                    Card(
                      child: WakePanel(
                        onReady: () =>
                            ref.read(sessionProvider.notifier).refresh(),
                      ),
                    ),
                  ] else
                    const _WakeStep(),
                  const SizedBox(height: 16),
                  if (state.error != null && !unreachable) ...[
                    InfoBanner(
                      icon: Icons.error_outline,
                      strong: true,
                      text: describeError(state.error!),
                      action: TextButton(
                        onPressed: () =>
                            ref.read(sessionProvider.notifier).refresh(),
                        style: TextButton.styleFrom(
                          foregroundColor: theme.colorScheme.surface,
                        ),
                        child: const Text('Retry'),
                      ),
                    ),
                    const SizedBox(height: 16),
                  ],
                  const FileBrowserSettingsForm(),
                  const SizedBox(height: 8),
                  Align(
                    alignment: Alignment.centerLeft,
                    child: TextButton.icon(
                      onPressed: () => importSettings(context, ref),
                      icon: const Icon(Icons.file_download_outlined),
                      label: const Text('Import a settings file'),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Optional step before the FileBrowser account: with the wake service set up,
/// a sleeping server can be woken before signing in.
class _WakeStep extends ConsumerStatefulWidget {
  const _WakeStep();

  @override
  ConsumerState<_WakeStep> createState() => _WakeStepState();
}

class _WakeStepState extends ConsumerState<_WakeStep> {
  bool _skipped = false;
  NasState? _state;
  Object? _error;
  bool _checking = false;

  @override
  void initState() {
    super.initState();
    unawaited(Future(_check));
  }

  Future<void> _check() async {
    if (!mounted) return;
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
      if (mounted) setState(() => _error = e);
    } finally {
      if (mounted) setState(() => _checking = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    ref.listen(wakeServiceProvider, (_, _) => unawaited(Future(_check)));
    final configured = ref.watch(wakeServiceProvider) != null;

    if (!configured && _skipped) {
      return Align(
        alignment: Alignment.centerLeft,
        child: TextButton.icon(
          onPressed: () => setState(() => _skipped = false),
          icon: const Icon(Icons.power_settings_new),
          label: const Text('Set up the wake service'),
        ),
      );
    }
    if (!configured) {
      return SectionCard(
        title: 'Wake service (optional)',
        icon: Icons.power_settings_new,
        subtitle:
            'If the server sleeps, this lets you wake it before signing in. '
            'Ask your administrator for the address and token.',
        child: WakeSettingsForm(
          extraButton: TextButton(
            onPressed: () => setState(() => _skipped = true),
            child: const Text('Skip'),
          ),
        ),
      );
    }
    final status = _checking
        ? 'Asking the wake service…'
        : _error != null
        ? describeError(_error!)
        : switch (_state) {
            NasState.up => 'The server is on. You can sign in.',
            NasState.down => 'The server is off.',
            null => 'The wake service is set up.',
          };
    return SectionCard(
      title: 'Wake service',
      icon: Icons.power_settings_new,
      subtitle: status,
      child: Wrap(
        spacing: 8,
        runSpacing: 8,
        children: [
          if (_state == NasState.down)
            FilledButton.icon(
              onPressed: () async {
                if (await wakeServerFlow(context, ref)) await _check();
              },
              icon: const Icon(Icons.power_settings_new),
              label: const Text('Wake up server'),
            ),
          OutlinedButton.icon(
            onPressed: _checking ? null : _check,
            icon: const Icon(Icons.refresh),
            label: const Text('Check again'),
          ),
          TextButton(
            onPressed: () => WakeSettingsPage.open(context),
            child: const Text('Wake settings'),
          ),
        ],
      ),
    );
  }
}
