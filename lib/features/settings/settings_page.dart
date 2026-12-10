import 'dart:async';

import 'package:file_picker/file_picker.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/constants.dart';
import '../../core/utils/platform_info.dart';
import '../../core/widgets/brand.dart';
import '../../core/widgets/common.dart';
import '../../core/widgets/dialogs.dart';
import '../../core/widgets/page_scaffold.dart';
import '../../data/models/app_settings.dart';
import '../../data/models/node.dart';
import '../../providers/app_reset.dart';
import '../../providers/cloud_providers.dart';
import '../../providers/lock_provider.dart';
import '../../providers/session_provider.dart';
import '../../providers/transfers_provider.dart';
import '../../providers/wake_provider.dart';
import '../wake/wake_settings_page.dart';
import '../../services/config/config_bundle.dart';
import '../backup/backup_page.dart';
import '../control/synchro_log_format.dart';
import '../dashboard/node_menu.dart';
import 'config_transfer.dart';
import '../family/change_password_screen.dart';
import '../update/update_page.dart';
import '../usb/cloud_root_dialog.dart';
import '../usb/usb_backup_page.dart';
import '../../providers/settings_provider.dart';
import '../../services/logging/log_sanitizer.dart';
import 'app_lock_setup.dart';
import 'filebrowser_settings_page.dart';

class SettingsPage extends ConsumerWidget {
  const SettingsPage({super.key});

  /// Opens only the "SnapRAID sync (Pi)" section (links from SnapRAID).
  static Future<void> openSyncSettings(BuildContext context) =>
      Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => Scaffold(
            appBar: AppBar(title: const Text('SnapRAID sync (Pi)')),
            body: const PageBody(
              maxWidth: 860,
              children: [SyncSettingsSection()],
            ),
          ),
        ),
      );

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return PageScaffold(
      title: 'Settings',
      body: PageBody(
        maxWidth: 860,
        children: [
          const _FilesSection(),
          const SizedBox(height: 16),
          if (ref.watch(isAdminProvider)) ...[
            const _StorageSection(),
            const SizedBox(height: 16),
          ],
          const _AppearanceSection(),
          const SizedBox(height: 16),
          const _ConnectionsSection(),
          const SizedBox(height: 16),
          const _SecuritySection(),
          const SizedBox(height: 16),
          const _TransferSection(),
          const SizedBox(height: 16),
          const _AboutSection(),
          const SizedBox(height: 32),
        ],
      ),
    );
  }
}

/// The commands the app runs on one device, opened from its card on the
/// Dashboard.
class NodeCommandsPage extends StatelessWidget {
  const NodeCommandsPage({super.key, required this.node});

  final NodeKind node;

  static Future<void> open(BuildContext context, NodeKind node) => Navigator.of(
    context,
  ).push(MaterialPageRoute<void>(builder: (_) => NodeCommandsPage(node: node)));

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: Text('${NodeEntry.commands.labelFor(node)} · ${node.label}'),
    ),
    body: PageBody(
      maxWidth: 860,
      children: [
        _CommandsSection(node: node),
        const SizedBox(height: 16),
        const InfoBanner(
          icon: Icons.admin_panel_settings_outlined,
          text:
              'Reboot, shutdown and updates run as root. Store the sudo '
              'password in the SSH connection of the device, or allow '
              'passwordless sudo for the SSH user (see docs/guide/04-first-setup.md).',
        ),
      ],
    ),
  );
}

// --- Helpers -------------------------------------------------------------------------

typedef _Edit = AppSettings Function(AppSettings s);

void _change(WidgetRef ref, _Edit edit) =>
    unawaited(ref.read(settingsProvider.notifier).change(edit));

/// A text setting edited in a dialog.
class _TextSetting extends ConsumerWidget {
  const _TextSetting({
    required this.title,
    required this.value,
    required this.onSaved,
    this.icon,
    this.hint,
    this.helper,
    this.emptyLabel = 'Not set',
    this.validator,
  });

  final String title;
  final String value;
  final IconData? icon;
  final String? hint;
  final String? helper;
  final String emptyLabel;
  final String? Function(String)? validator;
  final void Function(String value) onSaved;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return ListTile(
      contentPadding: EdgeInsets.zero,
      leading: icon == null ? null : Icon(icon),
      title: Text(title),
      subtitle: Text(
        value.isEmpty ? emptyLabel : value,
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
        style: value.isNotEmpty
            ? const TextStyle(
                fontFamily: monoFontFamily,
                fontFamilyFallback: monoFontFallback,
              )
            : null,
      ),
      trailing: const Icon(Icons.edit_outlined, size: 20),
      onTap: () async {
        final result = await promptText(
          context,
          title: title,
          initial: value,
          hint: hint,
          helper: helper,
          monospace: true,
          validator: validator,
        );
        if (result != null) onSaved(result.trim());
      },
    );
  }
}

/// Commands are stored in plain preferences: secrets belong in the secure
/// "sudo password" field of each connection instead.
const _noSecretsInCommands =
    'Never put a password in a command: it would be stored unencrypted. '
    'Use "Set sudo password" in Connections instead.';

/// Required command without an inline password.
String? _commandValidator(String v) {
  if (v.trim().isEmpty) return 'Required';
  if (LogSanitizer.containsInlineSecret(v)) {
    return 'This looks like an inline password. Store it with "Set sudo '
        'password" in Connections instead.';
  }
  return null;
}

String? _absolutePathOrEmpty(String v) {
  final s = v.trim();
  if (s.isEmpty || s.startsWith('/') || s.startsWith('~/')) return null;
  return 'Use an absolute path (/…) or a path in the home folder (~/…)';
}

// --- Sections ---------------------------------------------------------------------------

class _AppearanceSection extends ConsumerWidget {
  const _AppearanceSection();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final mode = ref.watch(settingsProvider.select((s) => s.themeMode));
    final platformDark =
        MediaQuery.platformBrightnessOf(context) == Brightness.dark;
    final effectiveDark =
        mode == AppThemeMode.dark ||
        (mode == AppThemeMode.system && platformDark);
    return SectionCard(
      title: 'Appearance',
      icon: Icons.contrast,
      child: Column(
        children: [
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            secondary: Icon(effectiveDark ? Icons.dark_mode : Icons.light_mode),
            title: const Text('Dark mode'),
            subtitle: const Text('Light text on a dark background'),
            value: effectiveDark,
            onChanged: (v) => _change(
              ref,
              (s) => s.copyWith(
                themeMode: v ? AppThemeMode.dark : AppThemeMode.light,
              ),
            ),
          ),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            secondary: const Icon(Icons.brightness_auto_outlined),
            title: const Text('Follow the system theme'),
            value: mode == AppThemeMode.system,
            onChanged: (v) => _change(
              ref,
              (s) => s.copyWith(
                themeMode: v
                    ? AppThemeMode.system
                    : (platformDark ? AppThemeMode.dark : AppThemeMode.light),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _ConnectionsSection extends ConsumerWidget {
  const _ConnectionsSection();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final fbUrl = ref.watch(fileBrowserUrlProvider);
    final fbUser = ref.watch(fileBrowserUsernameProvider).value;
    final fbHost = Uri.tryParse(fbUrl)?.authority ?? fbUrl;
    return SectionCard(
      title: 'Connections',
      icon: Icons.settings_ethernet,
      subtitle: 'Your account and the server',
      child: Column(
        children: [
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.password),
            title: const Text('Change password'),
            subtitle: const Text('Password of your FileBrowser account'),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => ChangePasswordScreen.open(context),
          ),
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.logout),
            title: const Text('Sign out'),
            subtitle: const Text('Forgets the password on this device'),
            onTap: () async {
              final navigator = Navigator.of(context);
              final ok = await confirmDialog(
                context,
                title: 'Sign out?',
                message: 'You will need your password to sign in again.',
                confirmLabel: 'Sign out',
              );
              if (!ok) return;
              navigator.popUntil((route) => route.isFirst);
              // Unfinished transfers belong to this account only.
              ref.read(transfersProvider.notifier)
                ..cancelAll()
                ..clearFinished();
              await signOutFileBrowser(ref);
            },
          ),
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.power_settings_new),
            title: const Text('Wake service'),
            subtitle: Text(
              ref.watch(wakeUrlProvider).isEmpty
                  ? 'Not configured'
                  : Uri.tryParse(ref.watch(wakeUrlProvider))?.authority ?? '',
            ),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => WakeSettingsPage.open(context),
          ),
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.cloud_outlined),
            title: const Text('FileBrowser (Cloud)'),
            subtitle: Text(
              fbUrl.isEmpty
                  ? 'Not configured'
                  : '${fbUser == null || fbUser.isEmpty ? '' : '$fbUser@'}$fbHost',
            ),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => FileBrowserSettingsPage.open(context),
          ),
        ],
      ),
    );
  }
}

class SyncSettingsSection extends ConsumerWidget {
  const SyncSettingsSection({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = ref.watch(settingsProvider);
    return SectionCard(
      title: 'SnapRAID sync (Pi)',
      icon: Icons.developer_board,
      subtitle:
          'Paths on the Pi (absolute, or relative to the home folder with ~/)',
      child: Column(
        children: [
          _TextSetting(
            title: 'SnapRAID sync script',
            icon: Icons.sync,
            value: s.syncScriptPath,
            hint: '~/scripts/snapraid_sync.sh',
            helper: 'The script run by cron every night (wake NAS, sync, log).',
            validator: _absolutePathOrEmpty,
            onSaved: (v) => _change(ref, (s) => s.copyWith(syncScriptPath: v)),
          ),
          _TextSetting(
            title: 'Sync log file (synchro.log)',
            icon: Icons.article_outlined,
            value: s.syncLogPath,
            hint: '~/scripts/synchro.log',
            validator: _absolutePathOrEmpty,
            onSaved: (v) => _change(ref, (s) => s.copyWith(syncLogPath: v)),
          ),
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.rule),
            title: const Text('Format of the sync log'),
            subtitle: const Text('The lines the app reads in it'),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => showSynchroLogFormat(context),
          ),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            secondary: const Icon(Icons.admin_panel_settings_outlined),
            title: const Text('Run the Pi script as root'),
            subtitle: const Text(
              'Needed if the script uses etherwake or writes root-owned files',
            ),
            value: s.piScriptsUseSudo,
            onChanged: (v) =>
                _change(ref, (s) => s.copyWith(piScriptsUseSudo: v)),
          ),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            secondary: const Icon(Icons.event_repeat),
            title: const Text('Schedule lives in the root crontab'),
            subtitle: const Text(
              'Edit "sudo crontab -e" instead of the user crontab',
            ),
            value: s.cronUseRootCrontab,
            onChanged: (v) =>
                _change(ref, (s) => s.copyWith(cronUseRootCrontab: v)),
          ),
        ],
      ),
    );
  }
}

class _CommandsSection extends ConsumerWidget {
  const _CommandsSection({required this.node});

  final NodeKind node;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = ref.watch(settingsProvider);
    final nas = node == NodeKind.nas;
    return SectionCard(
      title: 'Commands',
      icon: Icons.code,
      subtitle: 'What the buttons run',
      child: Column(
        children: [
          if (nas) ...[
            _TextSetting(
              title: 'Express sync command',
              icon: Icons.bolt,
              value: s.expressSyncCommand,
              hint: DefaultCommands.expressSync,
              helper: _noSecretsInCommands,
              validator: _commandValidator,
              onSaved: (v) =>
                  _change(ref, (s) => s.copyWith(expressSyncCommand: v)),
            ),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              secondary: const Icon(Icons.admin_panel_settings_outlined),
              title: const Text('Run the sync as root'),
              value: s.expressSyncUseSudo,
              onChanged: (v) =>
                  _change(ref, (s) => s.copyWith(expressSyncUseSudo: v)),
            ),
          ],
          _TextSetting(
            title: 'System update command (NAS and Pi, as root)',
            icon: Icons.system_update_alt,
            value: s.updateCommand,
            hint: DefaultCommands.update,
            helper: _noSecretsInCommands,
            validator: _commandValidator,
            onSaved: (v) => _change(ref, (s) => s.copyWith(updateCommand: v)),
          ),
          if (nas) ...[
            const _StorageTiles(),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              secondary: const Icon(Icons.notifications_active_outlined),
              title: const Text('Open a window when a USB drive is plugged in'),
              subtitle: const Text('While you are using the app'),
              value: s.usbPopup,
              onChanged: (v) => _change(ref, (s) => s.copyWith(usbPopup: v)),
            ),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              secondary: const Icon(Icons.admin_panel_settings_outlined),
              title: const Text('USB transfers as root'),
              subtitle: const Text(
                'When files on the drive or the destination belong to root',
              ),
              value: s.usbTransferUseSudo,
              onChanged: (v) =>
                  _change(ref, (s) => s.copyWith(usbTransferUseSudo: v)),
            ),
          ],
        ],
      ),
    );
  }
}

/// Where the files are on the NAS and their backup: administrators only. Also
/// among the commands of the NAS, where they were first.
class _StorageSection extends StatelessWidget {
  const _StorageSection();

  @override
  Widget build(BuildContext context) => const SectionCard(
    title: 'Server storage',
    icon: Icons.dns_outlined,
    child: _StorageTiles(),
  );
}

class _StorageTiles extends ConsumerWidget {
  const _StorageTiles();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = ref.watch(settingsProvider);
    return Column(
      children: [
        ListTile(
          contentPadding: EdgeInsets.zero,
          leading: const Icon(Icons.cloud_outlined),
          title: const Text('Cloud folder on the NAS'),
          subtitle: Text(
            s.cloudRootOnNas.isEmpty
                ? 'Not set: needed for USB drives'
                : s.cloudRootOnNas,
          ),
          trailing: const Icon(Icons.chevron_right),
          onTap: () => chooseCloudRoot(context),
        ),
        const CloudRootWarning(),
        ListTile(
          contentPadding: EdgeInsets.zero,
          leading: const Icon(Icons.usb),
          title: const Text('Backup to a USB drive'),
          subtitle: Text(
            s.lastUsbBackupAt.isEmpty
                ? 'Copy the cloud to a drive plugged into the NAS'
                : 'Last complete backup: ${s.lastUsbBackupAt.substring(0, 10)}',
          ),
          trailing: const Icon(Icons.chevron_right),
          onTap: () => Navigator.of(context).push(
            MaterialPageRoute<void>(builder: (_) => const UsbBackupPage()),
          ),
        ),
      ],
    );
  }
}

class _FilesSection extends ConsumerWidget {
  const _FilesSection();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = ref.watch(settingsProvider);
    return SectionCard(
      title: 'Cloud',
      icon: Icons.cloud_outlined,
      child: Column(
        children: [
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.backup_outlined),
            title: const Text('Phone backup'),
            subtitle: const Text('Send new photos and videos automatically'),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => BackupPage.open(context),
          ),
          _DropdownSetting(
            title: 'Versions kept per file',
            subtitle: 'When you replace a file from the app, the old content is kept',
            icon: Icons.history,
            value: s.versionsMaxCount,
            choices: const [1, 2, 3, 5, 8, 10],
            label: (n) => n == 1 ? '1 version' : '$n versions',
            onChanged: (v) =>
                _change(ref, (s) => s.copyWith(versionsMaxCount: v)),
          ),
          _DropdownSetting(
            title: 'Keep versions for',
            subtitle: 'Older versions are removed with the trash purge',
            icon: Icons.schedule,
            value: s.versionsKeepDays,
            choices: const [7, 14, 30, 60, 90],
            label: (n) => '$n days',
            onChanged: (v) =>
                _change(ref, (s) => s.copyWith(versionsKeepDays: v)),
          ),
          _TextSetting(
            title: 'Start folder in the Cloud tab',
            icon: Icons.home_outlined,
            value: s.cloudStartPath,
            emptyLabel: 'Your own folder',
            hint: '/photos',
            validator: (v) => v.trim().isEmpty || v.trim().startsWith('/')
                ? null
                : 'Use a path starting with / (inside the FileBrowser scope)',
            onSaved: (v) => _change(ref, (s) => s.copyWith(cloudStartPath: v)),
          ),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            secondary: const Icon(Icons.grid_view_outlined),
            title: const Text('Grid view by default'),
            subtitle: const Text('Thumbnails grid instead of a detailed list'),
            value: s.cloudGridView,
            onChanged: (v) => _change(ref, (s) => s.copyWith(cloudGridView: v)),
          ),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            secondary: const Icon(Icons.visibility_outlined),
            title: const Text('Show hidden files'),
            value: s.showHiddenFiles,
            onChanged: (v) =>
                _change(ref, (s) => s.copyWith(showHiddenFiles: v)),
          ),
          if (PlatformInfo.isDesktop) ...[
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.download_outlined),
              title: const Text('Download folder'),
              subtitle: Text(
                s.downloadDirectory.isEmpty
                    ? 'System Downloads folder'
                    : s.downloadDirectory,
              ),
              trailing: s.downloadDirectory.isEmpty
                  ? const Icon(Icons.edit_outlined, size: 20)
                  : IconButton(
                      tooltip: 'Use the system Downloads folder',
                      icon: const Icon(Icons.close),
                      onPressed: () => _change(
                        ref,
                        (s) => s.copyWith(downloadDirectory: ''),
                      ),
                    ),
              onTap: () async {
                final uri = await FilePicker.pickDirectory(
                  dialogTitle: 'Download folder',
                );
                if (uri != null && uri.scheme == 'file') {
                  _change(
                    ref,
                    (s) => s.copyWith(downloadDirectory: uri.toFilePath()),
                  );
                }
              },
            ),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              secondary: const Icon(Icons.folder_special_outlined),
              title: const Text('Ask where to save each download'),
              value: s.askDownloadLocation,
              onChanged: (v) =>
                  _change(ref, (s) => s.copyWith(askDownloadLocation: v)),
            ),
          ],
        ],
      ),
    );
  }
}

class _SecuritySection extends ConsumerWidget {
  const _SecuritySection();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final lock = ref.watch(appLockProvider);
    final relock = ref.watch(
      settingsProvider.select((s) => s.relockOnBackground),
    );
    return SectionCard(
      title: 'App Lock',
      icon: Icons.lock_outline,
      subtitle: lock.enabled
          ? 'Enabled with a ${lock.type?.label.toLowerCase() ?? 'PIN'}'
          : 'Ask for a PIN or password when the app starts. Each account of this device has its own.',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: lock.enabled
                ? [
                    OutlinedButton.icon(
                      onPressed: () => AppLockSetup.change(context, ref),
                      icon: const Icon(Icons.password),
                      label: const Text('Change'),
                    ),
                    OutlinedButton.icon(
                      onPressed: () => AppLockSetup.disable(context, ref),
                      icon: const Icon(Icons.lock_open),
                      label: const Text('Turn off'),
                    ),
                  ]
                : [
                    FilledButton.icon(
                      onPressed: () => AppLockSetup.enable(context, ref),
                      icon: const Icon(Icons.lock),
                      label: const Text('Turn on App Lock'),
                    ),
                  ],
          ),
          if (lock.enabled)
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Lock again after leaving the app'),
              subtitle: const Text(
                'When the app stays in the background for more than a minute',
              ),
              value: relock,
              onChanged: (v) =>
                  _change(ref, (s) => s.copyWith(relockOnBackground: v)),
            ),
        ],
      ),
    );
  }
}

class _TransferSection extends ConsumerWidget {
  const _TransferSection();

  @override
  Widget build(BuildContext context, WidgetRef ref) => SectionCard(
    title: 'Export & import',
    icon: Icons.import_export,
    subtitle: 'A settings file encrypted with your passphrase',
    child: Wrap(
      spacing: 8,
      runSpacing: 8,
      children: [
        if (ref.watch(isAdminProvider))
          OutlinedButton.icon(
            onPressed: () => exportSettings(context, ref, ConfigKind.admin),
            icon: const Icon(Icons.admin_panel_settings_outlined),
            label: const Text('Export Admin (full)'),
          ),
        OutlinedButton.icon(
          onPressed: () => exportSettings(context, ref, ConfigKind.family),
          icon: const Icon(Icons.family_restroom),
          label: const Text('Export Family profile'),
        ),
        OutlinedButton.icon(
          onPressed: () => importSettings(context, ref),
          icon: const Icon(Icons.file_download_outlined),
          label: const Text('Import'),
        ),
      ],
    ),
  );
}

class _AboutSection extends ConsumerWidget {
  const _AboutSection();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    return SectionCard(
      title: 'About',
      icon: Icons.info_outline,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const BrandLogo.wide(height: 28),
          const SizedBox(height: 12),
          Text('${AppInfo.name} ${AppInfo.version}'),
          const SizedBox(height: 4),
          Text(AppInfo.copyright, style: theme.textTheme.bodySmall),
          SelectableText(AppInfo.sourceUrl, style: theme.textTheme.bodySmall),
          const SizedBox(height: 12),
          InfoBanner(
            icon: Icons.gavel_outlined,
            text:
                'Licensed under the ${AppInfo.license} for personal and '
                'non-commercial use only. Any commercial use requires a written '
                'agreement. Commercial licensing and partnerships: '
                '${AppInfo.commercialContact}',
          ),
          const SizedBox(height: 4),
          Text(
            'No telemetry: settings, keys and logs stay on this device. At '
            'launch the app asks GitHub for the latest release.',
            style: theme.textTheme.bodySmall,
          ),
          const SizedBox(height: 16),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              OutlinedButton.icon(
                onPressed: () => checkForUpdates(context, ref),
                icon: const Icon(Icons.system_update_alt),
                label: const Text('Check for updates'),
              ),
              OutlinedButton.icon(
                onPressed: () => showLicensePage(
                  context: context,
                  applicationName: AppInfo.name,
                  applicationVersion: AppInfo.version,
                  applicationIcon: const Padding(
                    padding: EdgeInsets.all(12),
                    child: BrandLogo.square(height: 48),
                  ),
                  applicationLegalese:
                      '${AppInfo.copyright}\n${AppInfo.license}\n${AppInfo.licenseUrl}\n\n'
                      'Commercial licensing: ${AppInfo.commercialContact}',
                ),
                icon: const Icon(Icons.description_outlined),
                label: const Text('Third-party licenses'),
              ),
              OutlinedButton.icon(
                onPressed: () async {
                  final ok = await typedConfirmDialog(
                    context,
                    title: 'Reset CeleauCloud?',
                    message:
                        'Erases every setting, SSH key, password, trusted host '
                        'key and log entry stored by the app on this device.',
                    phrase: 'RESET',
                    confirmLabel: 'Erase everything',
                  );
                  if (ok) await resetApp(ref);
                },
                icon: const Icon(Icons.restart_alt),
                label: const Text('Reset app'),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// A setting with a short list of whole-number choices.
class _DropdownSetting extends StatelessWidget {
  const _DropdownSetting({
    required this.title,
    required this.subtitle,
    required this.icon,
    required this.value,
    required this.choices,
    required this.label,
    required this.onChanged,
  });

  final String title;
  final String subtitle;
  final IconData icon;
  final int value;
  final List<int> choices;
  final String Function(int) label;
  final ValueChanged<int> onChanged;

  @override
  Widget build(BuildContext context) {
    final options = {...choices, value}.toList()..sort();
    return ListTile(
      contentPadding: EdgeInsets.zero,
      leading: Icon(icon),
      title: Text(title),
      subtitle: Text(subtitle),
      trailing: DropdownButton<int>(
        value: value,
        items: [
          for (final n in options)
            DropdownMenuItem(value: n, child: Text(label(n))),
        ],
        onChanged: (n) {
          if (n != null) onChanged(n);
        },
      ),
    );
  }
}
