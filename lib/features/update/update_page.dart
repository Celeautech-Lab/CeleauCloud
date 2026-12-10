import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path_provider/path_provider.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/constants.dart';
import '../../core/utils/cancel_token.dart';
import '../../core/widgets/common.dart';
import '../../core/widgets/dialogs.dart';
import '../../core/widgets/page_scaffold.dart';
import '../../providers/update_provider.dart';
import '../../services/ssh/ssh_errors.dart';
import '../../services/update/update_service.dart';

const _installer = MethodChannel('celeaucloud/installer');

/// What is new, then "Install" or "Later". Nothing happens without a tap.
class UpdatePage extends ConsumerStatefulWidget {
  const UpdatePage({super.key, required this.release});

  final Release release;

  static Future<void> open(BuildContext context, Release release) =>
      Navigator.of(context).push(
        MaterialPageRoute<void>(
          fullscreenDialog: true,
          builder: (_) => UpdatePage(release: release),
        ),
      );

  @override
  ConsumerState<UpdatePage> createState() => _UpdatePageState();
}

class _UpdatePageState extends ConsumerState<UpdatePage> {
  CancelToken? _cancel;
  double? _progress;
  Object? _error;

  /// File suffix installable from the app on this platform.
  static String? get _suffix => Platform.isAndroid
      ? '.apk'
      : Platform.isWindows
      ? '-setup.exe'
      : null;

  @override
  void dispose() {
    _cancel?.cancel();
    super.dispose();
  }

  Future<void> _install(ReleaseAsset asset) async {
    if (_cancel != null) return;
    if (Platform.isAndroid &&
        await _installer.invokeMethod<bool>('canInstall') != true) {
      if (!mounted) return;
      final open = await confirmDialog(
        context,
        title: 'Permission needed',
        message:
            'Android must allow CeleauCloud to install apps. Enable it in the '
            'next screen, come back and press Install again.',
        confirmLabel: 'Open settings',
      );
      if (open) await _installer.invokeMethod<void>('openInstallSettings');
      return;
    }
    final cancel = _cancel = CancelToken();
    setState(() {
      _error = null;
      _progress = 0;
    });
    try {
      final temp = await getTemporaryDirectory();
      final folder = Directory('${temp.path}${Platform.pathSeparator}updates');
      if (await folder.exists()) await folder.delete(recursive: true);
      final file = await ref
          .read(updateServiceProvider)
          .download(
            widget.release,
            asset,
            folder,
            cancel: cancel,
            onProgress: (received, total) {
              if (mounted && total > 0) {
                setState(() => _progress = received / total);
              }
            },
          );
      if (Platform.isAndroid) {
        await _installer.invokeMethod<void>('install', {'path': file.path});
      } else {
        await Process.start(file.path, const [], mode: ProcessStartMode.detached);
        if (mounted) {
          showSnack(context, 'Installer started. Close CeleauCloud when asked.');
        }
      }
    } on TransferCancelled {
      // Cancelled by the user.
    } catch (e) {
      if (mounted) setState(() => _error = e);
    } finally {
      _cancel = null;
      if (mounted) setState(() => _progress = null);
    }
  }

  String get _manualSteps {
    if (Platform.isIOS) {
      return 'iOS: download CeleauCloud-ios-unsigned.ipa from the release page, '
          'then sign and install it with the same tool as the first time '
          '(Xcode, AltStore or Sideloadly). Your settings are kept.';
    }
    if (Platform.isMacOS) {
      return 'macOS: download CeleauCloud-macos.zip, unzip it and replace the '
          'application. Check it against SHA256SUMS.txt with '
          '"shasum -a 256 <file>".';
    }
    return 'Linux: download CeleauCloud-linux-x64.tar.gz, check it against '
        'SHA256SUMS.txt with "sha256sum <file>", and replace the folder.';
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final release = widget.release;
    final suffix = _suffix;
    final asset = suffix == null ? null : release.asset(suffix);
    final busy = _progress != null;
    return Scaffold(
      appBar: AppBar(title: const Text('Update available')),
      body: SafeArea(
        top: false,
        child: PageBody(
          maxWidth: 720,
          children: [
            Text(
              'CeleauCloud ${release.tag}',
              style: theme.textTheme.headlineSmall?.copyWith(
                fontWeight: FontWeight.w800,
              ),
            ),
            const Text('You have ${AppInfo.version}.'),
            const SizedBox(height: 16),
            SectionCard(
              title: "What's new",
              icon: Icons.new_releases_outlined,
              child: SelectableText(
                release.notes.trim().isEmpty
                    ? 'See the release page.'
                    : release.notes.trim(),
              ),
            ),
            const SizedBox(height: 16),
            if (asset == null) ...[
              InfoBanner(
                icon: Icons.info_outline,
                text: suffix == null
                    ? _manualSteps
                    : 'This release has no installer for this device.',
              ),
              const SizedBox(height: 12),
              SelectableText(release.page.toString()),
            ] else
              const InfoBanner(
                icon: Icons.verified_outlined,
                text:
                    'The file is checked against the SHA-256 published with the '
                    'release before anything is installed.',
              ),
            if (_error != null) ...[
              const SizedBox(height: 12),
              InfoBanner(
                icon: Icons.error_outline,
                strong: true,
                text: describeError(_error!),
              ),
            ],
            if (busy) ...[
              const SizedBox(height: 16),
              LinearProgressIndicator(value: _progress),
            ],
            const SizedBox(height: 16),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                if (asset != null)
                  FilledButton.icon(
                    onPressed: busy ? null : () => _install(asset),
                    icon: const Icon(Icons.download),
                    label: const Text('Install'),
                  ),
                OutlinedButton.icon(
                  onPressed: () => launchUrl(
                    release.page,
                    mode: LaunchMode.externalApplication,
                  ),
                  icon: const Icon(Icons.open_in_new),
                  label: const Text('Open release page'),
                ),
                TextButton(
                  onPressed: () => Navigator.pop(context),
                  child: const Text('Later'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// "Check for updates" in Settings.
Future<void> checkForUpdates(BuildContext context, WidgetRef ref) async {
  final result = await runWithProgress<(Release?,)>(
    context,
    'Checking for updates…',
    () async => (
      await ref.read(updateServiceProvider).newerThan(AppInfo.version),
    ),
    errorTitle: 'Update check failed',
  );
  if (result == null || !context.mounted) return;
  final release = result.$1;
  if (release == null) {
    showSnack(context, 'CeleauCloud is up to date.');
  } else {
    await UpdatePage.open(context, release);
  }
}
