/// Export and import of an encrypted settings file.
library;

import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/utils/platform_info.dart';
import '../../core/widgets/dialogs.dart';
import '../../data/models/log_entry.dart';
import '../../providers/cloud_providers.dart';
import '../../providers/core_providers.dart';
import '../../providers/log_provider.dart';
import '../../providers/opened_file_provider.dart';
import '../../providers/session_provider.dart';
import '../../providers/settings_provider.dart';
import '../../providers/ssh_vault_provider.dart';
import '../../providers/wake_provider.dart';
import '../../services/config/config_bundle.dart';
import '../../services/config/config_crypto.dart';
import '../../services/filebrowser/fb_client.dart';
import '../../services/security/app_lock.dart';

// Top level so that only plain values are sent to the isolate.
Future<String> _encrypt(String plain, String passphrase) =>
    Isolate.run(() => ConfigCrypto.encrypt(plain, passphrase));
Future<String> _decrypt(String file, String passphrase) =>
    Isolate.run(() => ConfigCrypto.decrypt(file, passphrase));

Future<String?> _askPassphrase(BuildContext context, {required bool confirm}) async {
  final first = await promptText(
    context,
    title: confirm ? 'Choose a passphrase' : 'Passphrase of the file',
    label: 'Passphrase',
    obscure: true,
    sensitive: true,
    validator: (v) => confirm && v.length < ConfigCrypto.minPassphrase
        ? 'At least ${ConfigCrypto.minPassphrase} characters'
        : v.isEmpty
        ? 'Required'
        : null,
  );
  if (first == null || !confirm || !context.mounted) return first;
  final second = await promptText(
    context,
    title: 'Repeat the passphrase',
    label: 'Passphrase',
    obscure: true,
    sensitive: true,
    validator: (v) => v == first ? null : 'The passphrases differ',
  );
  return second == null ? null : first;
}

Future<void> exportSettings(
  BuildContext context,
  WidgetRef ref,
  ConfigKind kind,
) async {
  final session = ref.read(sessionProvider).session;
  if (session == null) return;
  if (kind == ConfigKind.admin && !session.isAdmin) return;

  var familyUser = '';
  if (kind == ConfigKind.admin) {
    final ok = await confirmDialog(
      context,
      title: 'Export everything?',
      message:
          'This file contains your SSH keys, SSH and sudo passwords, your '
          'FileBrowser administrator password and the wake token. Anyone with '
          'the file and its passphrase controls your servers. Keep it private '
          'and delete it after use. Never give it to family members.',
      confirmLabel: 'I understand',
      icon: Icons.warning_amber_outlined,
    );
    if (!ok) return;
  } else {
    final name = await promptText(
      context,
      title: 'Family profile for…',
      label: 'Their user name (optional)',
      initial: session.isAdmin ? '' : session.username,
      validator: (v) => session.isAdmin && v.trim() == session.username
          ? 'Not the administrator account'
          : null,
    );
    if (name == null) return;
    familyUser = name;
  }
  if (!context.mounted) return;
  final passphrase = await _askPassphrase(context, confirm: true);
  if (passphrase == null || !context.mounted) return;

  final encrypted = await runWithProgress<String>(
    context,
    'Encrypting…',
    () async {
      final ssh = await ref.read(sshProfileProvider.notifier).ready();
      if (kind == ConfigKind.admin && ssh.status != SshAccessStatus.open) {
        // A "full" export without the SSH settings would mislead.
        throw const ConfigFileException(
          'The SSH settings of this account cannot be read.',
        );
      }
      final bundle = await ConfigBundle.collect(
        kind: kind,
        prefs: ref.read(sharedPreferencesProvider),
        store: ref.read(secureStoreProvider),
        ssh: ssh.profile,
        familyUser: familyUser,
      );
      return _encrypt(bundle.encode(), passphrase);
    },
    errorTitle: 'Export failed',
  );
  if (encrypted == null) return;
  final bytes = Uint8List.fromList(utf8.encode(encrypted));
  try {
    final uri = await FilePicker.saveFile(
      fileName: 'celeaucloud-${kind.name}.$settingsFileExtension',
      bytes: bytes,
      mimeType: 'application/octet-stream',
      dialogTitle: 'Save the settings file',
    );
    if (uri == null) return;
    if (PlatformInfo.isDesktop && uri.scheme == 'file') {
      await File(uri.toFilePath()).writeAsBytes(bytes, flush: true);
    }
    ref.read(activitySinkProvider)(
      LogLevel.info,
      LogCategory.security,
      'Settings exported (${kind.label})',
    );
    if (context.mounted) showSnack(context, 'Settings exported');
  } catch (e) {
    if (context.mounted) await showErrorDialog(context, e);
  }
}

/// The content of [path], or of the file the user picks. Null when no file was
/// picked.
Future<String?> _readSettingsFile(String? path) async {
  final int size;
  final Stream<List<int>> bytes;
  if (path != null) {
    final file = File(path);
    size = await file.length();
    bytes = file.openRead();
  } else {
    // Phones do not know this extension: any file can be picked there, and its
    // content tells whether it is a settings file.
    final files = await FilePicker.pickFiles(
      dialogTitle: 'Settings file',
      type: PlatformInfo.isDesktop ? FileType.custom : FileType.any,
      allowedExtensions: PlatformInfo.isDesktop
          ? const [settingsFileExtension]
          : null,
    );
    if (files.isEmpty) return null;
    size = await files.first.length() ?? 0;
    bytes = files.first.readAsByteStream();
  }
  if (size > 1 << 20) {
    throw const ConfigFileException('This is not a CeleauCloud settings file.');
  }
  return utf8.decoder.bind(bytes).join();
}

/// Imports the file at [path] (the app was opened with it), or one that the
/// user picks. The passphrase and a confirmation are asked in both cases.
Future<void> importSettings(
  BuildContext context,
  WidgetRef ref, {
  String? path,
}) async {
  // Read before any screen change.
  final prefs = ref.read(sharedPreferencesProvider);
  final store = ref.read(secureStoreProvider);
  final vault = ref.read(sshVaultProvider);
  final log = ref.read(activitySinkProvider);
  final container = ProviderScope.containerOf(context, listen: false);
  try {
    final content = await _readSettingsFile(path);
    if (content == null || !context.mounted) return;
    final passphrase = await _askPassphrase(context, confirm: false);
    if (passphrase == null || !context.mounted) return;
    final bundle = await runWithProgress<ConfigBundle>(
      context,
      'Decrypting…',
      () async => ConfigBundle.decode(await _decrypt(content, passphrase)),
      errorTitle: 'Import failed',
    );
    if (bundle == null || !context.mounted) return;
    final ok = await confirmDialog(
      context,
      title: 'Import these settings?',
      message:
          '${bundle.summary().map((l) => '• $l').join('\n')}\n\n'
          'Current values of these items are replaced. Import only a file you '
          'trust.',
      confirmLabel: 'Import',
      icon: Icons.file_download_outlined,
    );
    if (!ok || !context.mounted) return;
    final navigator = Navigator.of(context);
    final sshImported = await bundle.apply(
      prefs,
      store,
      vault: vault,
      // The same identity as the session and the App Lock.
      accountOf: (server, username) => AppLockService.accountId(
        FileBrowserClient.normalizeBaseUrl(Uri.parse(server)).toString(),
        username,
      ),
    );
    log(LogLevel.info, LogCategory.security, 'Settings imported (${bundle.kind.label})');
    if (!sshImported && context.mounted) {
      await showTextDialog(
        context,
        title: 'SSH settings not imported',
        text:
            'This device keeps the SSH settings of that account encrypted. '
            'Sign in with it, enter its PIN or password, then import the file '
            'again. Everything else was imported.',
      );
    }
    navigator.popUntil((route) => route.isFirst);
    container
      ..invalidate(settingsProvider)
      ..invalidate(sshProfileProvider)
      ..invalidate(fileBrowserUrlProvider)
      ..invalidate(wakeUrlProvider);
    container.read(fileBrowserCredentialsRevisionProvider.notifier).bump();
  } catch (e) {
    if (context.mounted) await showErrorDialog(context, e);
  }
}
