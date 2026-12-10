import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/constants.dart';
import '../../core/widgets/brand.dart';
import '../../core/widgets/common.dart';
import '../../data/models/log_entry.dart';
import '../../data/models/node.dart';
import '../../providers/log_provider.dart';
import '../../providers/nodes_provider.dart';
import '../../providers/settings_provider.dart';
import '../../providers/cloud_providers.dart';
import '../settings/node_settings_page.dart';
import '../settings/settings_page.dart';

/// First-launch wizard: welcome, NAS, Raspberry Pi, Cloud (FileBrowser),
/// scripts, done.
/// Every step can be skipped and changed later in Settings.
class OnboardingScreen extends ConsumerStatefulWidget {
  const OnboardingScreen({super.key});

  @override
  ConsumerState<OnboardingScreen> createState() => _OnboardingScreenState();
}

class _OnboardingScreenState extends ConsumerState<OnboardingScreen> {
  int _step = 0;
  static const _titles = ['Welcome', 'NAS Server', 'Raspberry Pi', 'SnapRAID sync', 'Ready'];

  Future<void> _finish() async {
    await ref.read(settingsProvider.notifier).change((s) => s.copyWith(onboardingDone: true));
    ref.read(activityLogProvider.notifier).info(LogCategory.app, 'Initial setup completed');
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final last = _step == _titles.length - 1;
    final Widget content = switch (_step) {
      0 => const _Welcome(),
      1 => const NodeSettingsForm(node: NodeKind.nas),
      2 => const NodeSettingsForm(node: NodeKind.pi),
      3 => const SyncSettingsSection(),
      _ => const _Ready(),
    };

    return Scaffold(
      appBar: AppBar(
        title: Row(
          children: [
            const BrandLogo.square(height: 26),
            const SizedBox(width: 12),
            Text('Setup · ${_titles[_step]}'),
          ],
        ),
        actions: [
          if (!last)
            TextButton(onPressed: _finish, child: const Text('Skip setup')),
          const SizedBox(width: 8),
        ],
        bottom: PreferredSize(
          preferredSize: const Size.fromHeight(4),
          child: LinearProgressIndicator(value: (_step + 1) / _titles.length, minHeight: 4),
        ),
      ),
      body: SafeArea(
        child: Column(
          children: [
            Expanded(
              child: SingleChildScrollView(
                padding: const EdgeInsets.all(16),
                child: Center(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 760),
                    child: AnimatedSwitcher(
                      duration: const Duration(milliseconds: 200),
                      child: KeyedSubtree(key: ValueKey(_step), child: content),
                    ),
                  ),
                ),
              ),
            ),
            Container(
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                border: Border(top: BorderSide(color: theme.colorScheme.outlineVariant)),
              ),
              child: Row(
                children: [
                  if (_step > 0)
                    OutlinedButton.icon(
                      onPressed: () => setState(() => _step--),
                      icon: const Icon(Icons.arrow_back),
                      label: const Text('Back'),
                    ),
                  const Spacer(),
                  if (_step >= 1 && _step <= 2)
                    Padding(
                      padding: const EdgeInsets.only(right: 12),
                      child: Text(
                        'Save before continuing',
                        style: theme.textTheme.bodySmall,
                      ),
                    ),
                  FilledButton.icon(
                    onPressed: last ? _finish : () => setState(() => _step++),
                    icon: Icon(last ? Icons.check : Icons.arrow_forward),
                    label: Text(last ? 'Open the dashboard' : (_step == 0 ? 'Get started' : 'Next')),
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

class _Welcome extends StatelessWidget {
  const _Welcome();

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    Widget point(IconData icon, String title, String text) => ListTile(
      contentPadding: EdgeInsets.zero,
      leading: Icon(icon),
      title: Text(title, style: const TextStyle(fontWeight: FontWeight.w700)),
      subtitle: Text(text),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SizedBox(height: 16),
        const BrandLogo.wide(height: 44),
        const SizedBox(height: 28),
        Text(
          'Welcome to ${AppInfo.name}',
          style: theme.textTheme.headlineMedium?.copyWith(fontWeight: FontWeight.w800),
        ),
        const SizedBox(height: 8),
        Text(
          'Monitor and control your NAS and its Raspberry Pi companion from '
          'anywhere, over Tailscale and SSH.',
          style: theme.textTheme.bodyLarge,
        ),
        const SizedBox(height: 20),
        point(Icons.admin_panel_settings_outlined, 'Admin', 'CPU, memory, temperature, uptime and disks of both devices.'),
        point(Icons.power_settings_new, 'Power & SnapRAID', 'Wake the NAS, reboot, updates, syncs and their schedule.'),
        point(Icons.cloud_outlined, 'Cloud', 'Your FileBrowser files: photos, videos and documents with thumbnails, uploads and downloads.'),
        point(Icons.usb, 'USB imports', 'Copy or move a USB drive plugged into the NAS, directly on the server.'),
        point(Icons.terminal, 'Terminals', 'Full SSH terminals for the Pi and the NAS.'),
        const SizedBox(height: 16),
        const InfoBanner(
          icon: Icons.vpn_lock_outlined,
          text:
              'Before you start: install Tailscale on this device and log in to '
              'your tailnet, and make sure SSH is enabled on the Pi and on the '
              'NAS. You will need their Tailscale addresses (100.x.y.z or '
              'MagicDNS names) and SSH usernames.',
        ),
      ],
    );
  }
}

class _Ready extends ConsumerWidget {
  const _Ready();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final configs = ref.watch(nodeConfigsProvider);
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SizedBox(height: 16),
        const Icon(Icons.check_circle_outline, size: 56),
        const SizedBox(height: 16),
        Text("You're all set", style: theme.textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w800)),
        const SizedBox(height: 12),
        for (final node in [NodeKind.nas, NodeKind.pi])
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: Icon(configs[node]?.isConfigured ?? false ? Icons.check : Icons.remove),
            title: Text(node.label),
            subtitle: Text(
              configs[node]?.isConfigured ?? false
                  ? '${configs[node]!.username}@${configs[node]!.address}'
                  : 'Not configured — you can do it later on the Dashboard',
            ),
          ),
        Builder(
          builder: (context) {
            final url = ref.watch(fileBrowserUrlProvider);
            return ListTile(
              contentPadding: EdgeInsets.zero,
              leading: Icon(url.isEmpty ? Icons.remove : Icons.check),
              title: const Text('Cloud (FileBrowser)'),
              subtitle: Text(
                url.isEmpty
                    ? 'Not configured — you can do it later in Settings'
                    : Uri.tryParse(url)?.authority ?? url,
              ),
            );
          },
        ),
        const SizedBox(height: 12),
        const InfoBanner(
          icon: Icons.lock_outline,
          text: 'Tip: turn on the App Lock in Settings to protect access to your devices.',
        ),
      ],
    );
  }
}
