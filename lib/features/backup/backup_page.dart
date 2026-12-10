import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/widgets/common.dart';
import '../../core/widgets/dialogs.dart';
import '../../core/widgets/page_scaffold.dart';
import '../../providers/backup_provider.dart';
import '../../providers/session_provider.dart';
import '../../services/backup/backup_runner.dart';
import '../../services/backup/device_media.dart';

class BackupPage extends ConsumerWidget {
  const BackupPage({super.key});

  static Future<void> open(BuildContext context) => Navigator.of(
    context,
  ).push(MaterialPageRoute<void>(builder: (_) => const BackupPage()));

  Future<void> _toggle(BuildContext context, WidgetRef ref, bool on) async {
    final notifier = ref.read(backupProvider.notifier);
    if (!on) return notifier.disable();
    final everything = await confirmDialog(
      context,
      title: 'Also send existing photos?',
      message:
          'Choose "Send everything" to back up the whole library, or Cancel to '
          'send only photos and videos taken from now on.',
      confirmLabel: 'Send everything',
    );
    final granted = await notifier.enable(includeExisting: everything);
    if (!granted && context.mounted) {
      showSnack(context, 'Allow access to photos in the system settings.');
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(backupProvider);
    final session = ref.watch(sessionProvider.select((s) => s.session));
    return Scaffold(
      appBar: AppBar(title: const Text('Phone backup')),
      body: SafeArea(
        top: false,
        child: PageBody(
          maxWidth: 720,
          children: [
            if (!DeviceMedia.supported)
              const InfoBanner(
                icon: Icons.phone_android,
                text:
                    'Automatic backup is available in the Android and iOS apps. '
                    'On a computer, use Upload or "Upload a folder".',
              )
            else ...[
              SwitchListTile(
                title: const Text('Back up new photos and videos'),
                subtitle: Text(
                  session == null
                      ? 'Sign in first'
                      : 'To ${backupFolderOf(session)}, sorted by year and month',
                ),
                value: state.enabled,
                onChanged: session == null
                    ? null
                    : (v) => unawaited(_toggle(context, ref, v)),
              ),
              if (state.enabled) ...[
                if (state.running) ...[
                  const SizedBox(height: 8),
                  LinearProgressIndicator(
                    value: state.total == 0 ? null : state.done / state.total,
                  ),
                  ListTile(
                    title: Text(
                      state.total == 0
                          ? 'Looking at the library…'
                          : '${state.done + 1} of ${state.total}',
                    ),
                    subtitle: Text(state.current, maxLines: 1),
                    trailing: TextButton(
                      onPressed: ref.read(backupProvider.notifier).stop,
                      child: const Text('Stop'),
                    ),
                  ),
                ] else
                  ListTile(
                    leading: const Icon(Icons.history),
                    title: const Text('Last backup'),
                    subtitle: Text(state.lastReport ?? 'Not run yet'),
                    trailing: OutlinedButton(
                      onPressed: () => unawaited(
                        ref.read(backupProvider.notifier).runNow(),
                      ),
                      child: const Text('Back up now'),
                    ),
                  ),
              ],
              const SizedBox(height: 16),
              InfoBanner(
                icon: Icons.sync,
                text: DeviceMedia.runsInBackground
                    ? 'Android also runs the backup in the background, about '
                          'every hour when a network is available. Battery '
                          'savers can delay it. Tailscale must be connected.'
                    : 'iOS limitation: this app is not signed by Apple, so '
                          'photos are sent only when the app is open and while '
                          'you use it. Keep it open for large backups.',
              ),
            ],
            const SizedBox(height: 16),
            const InfoBanner(
              icon: Icons.verified_user_outlined,
              text:
                  'CeleauCloud never deletes your originals. If you want to '
                  'free space, you can delete them yourself after 24 hours, '
                  'once the parity sync has passed and the files show '
                  '"Protected by parity".',
            ),
            const SizedBox(height: 16),
            const InfoBanner(
              icon: Icons.fingerprint,
              text:
                  'A file already backed up is never sent twice, even after '
                  'renaming it. The size on the server is checked after each '
                  'upload, and your quota applies.',
            ),
          ],
        ),
      ),
    );
  }
}
