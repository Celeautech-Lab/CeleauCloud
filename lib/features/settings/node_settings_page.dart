import 'dart:async';
import 'dart:convert';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/theme/app_theme.dart';
import '../../core/utils/picker_cache.dart';
import '../../core/utils/format.dart';
import '../../core/widgets/common.dart';
import '../../core/widgets/dialogs.dart';
import '../../data/models/log_entry.dart';
import '../../data/models/node.dart';
import '../../data/storage/host_key_store.dart';
import '../../providers/log_provider.dart';
import '../../providers/nodes_provider.dart';
import '../../providers/ssh_providers.dart';
import '../../providers/ssh_vault_provider.dart';
import '../../services/ssh/key_tools.dart';
import '../../services/ssh/ssh_errors.dart';

/// Connection settings of one node, as a page (from Settings / dashboard).
class NodeSettingsPage extends StatelessWidget {
  const NodeSettingsPage({super.key, required this.node});

  final NodeKind node;

  static Future<void> open(BuildContext context, NodeKind node) =>
      Navigator.of(context).push(
        MaterialPageRoute<void>(builder: (_) => NodeSettingsPage(node: node)),
      );

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text(node.label)),
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(16),
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 760),
            child: NodeSettingsForm(node: node),
          ),
        ),
      ),
    );
  }
}

/// Reusable form (also embedded in onboarding). Its fields are filled only once
/// the settings of the account are loaded: saving never replaces them with
/// blanks.
class NodeSettingsForm extends ConsumerWidget {
  const NodeSettingsForm({super.key, required this.node, this.onSaved});

  final NodeKind node;
  final VoidCallback? onSaved;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final status = ref.watch(sshProfileProvider.select((s) => s.status));
    final fields = _NodeFields(
      key: ValueKey('${node.name}|${ref.watch(sshAccountProvider)?.id}'),
      node: node,
      onSaved: onSaved,
    );
    return switch (status) {
      SshAccessStatus.open => fields,
      SshAccessStatus.loading => const Padding(
        padding: EdgeInsets.all(32),
        child: Center(child: CircularProgressIndicator()),
      ),
      SshAccessStatus.unreadable => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const InfoBanner(
            strong: true,
            icon: Icons.warning_amber_outlined,
            text: 'The SSH settings stored for this account cannot be opened. '
                'Saving new ones replaces them.',
          ),
          const SizedBox(height: 12),
          fields,
        ],
      ),
      SshAccessStatus.locked => const EmptyState(
        icon: Icons.lock_outline,
        title: 'SSH settings locked',
        message: 'Close and reopen the app, then enter the PIN of this account.',
      ),
      SshAccessStatus.closed => const EmptyState(
        icon: Icons.lock_outline,
        title: 'Administrator account required',
      ),
    };
  }
}

class _NodeFields extends ConsumerStatefulWidget {
  const _NodeFields({super.key, required this.node, this.onSaved});

  final NodeKind node;
  final VoidCallback? onSaved;

  @override
  ConsumerState<_NodeFields> createState() => _NodeFieldsState();
}

class _NodeFieldsState extends ConsumerState<_NodeFields> {
  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _host;
  late final TextEditingController _port;
  late final TextEditingController _user;
  final _password = TextEditingController();
  late SshAuthMethod _method;
  bool _passwordVisible = false;

  NodeSecrets _secrets = const NodeSecrets();
  KeyInfo? _keyInfo;
  String? _keyError;
  bool _loadingSecrets = true;

  NodeKind get node => widget.node;

  @override
  void initState() {
    super.initState();
    final config = ref.read(nodeConfigsProvider.notifier).of(node);
    _host = TextEditingController(text: config.host);
    _port = TextEditingController(text: '${config.port}');
    _user = TextEditingController(text: config.username);
    _method = config.authMethod;
    unawaited(_loadSecrets());
  }

  @override
  void dispose() {
    _host.dispose();
    _port.dispose();
    _user.dispose();
    _password.dispose();
    super.dispose();
  }

  Future<void> _loadSecrets() async {
    try {
      final secrets = await ref.read(sshProfileProvider.notifier).readNodeSecrets(node);
      KeyInfo? info;
      String? keyError;
      if (secrets.hasPrivateKey) {
        try {
          info = await KeyTools.inspect(secrets.privateKey!, secrets.passphrase);
        } catch (e) {
          keyError = describeError(e);
        }
      }
      if (!mounted) return;
      setState(() {
        _secrets = secrets;
        _keyInfo = info;
        _keyError = keyError;
        _loadingSecrets = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _keyError = describeError(e);
        _loadingSecrets = false;
      });
    }
  }

  void _log(String message) => ref.read(activitySinkProvider)(
    LogLevel.info,
    LogCategory.security,
    message,
  );

  NodeConfig? _readForm() {
    if (!(_formKey.currentState?.validate() ?? false)) return null;
    return NodeConfig(
      host: _host.text.trim(),
      port: int.parse(_port.text.trim()),
      username: _user.text.trim(),
      authMethod: _method,
    );
  }

  Future<bool> _save({bool quiet = false}) async {
    final config = _readForm();
    if (config == null) return false;
    try {
      if (_method == SshAuthMethod.password && _password.text.isNotEmpty) {
        await ref
            .read(sshProfileProvider.notifier)
            .writeNodeSecret(node, NodeSecret.password, _password.text);
        _password.clear();
        _log('Password of the ${node.label} updated');
      }
      await ref.read(nodeConfigsProvider.notifier).save(node, config);
      ref.read(sshServiceProvider).disconnect(node);
      await _loadSecrets();
      if (!quiet && mounted) showSnack(context, 'Saved');
      widget.onSaved?.call();
      return true;
    } catch (e) {
      if (mounted) await showErrorDialog(context, e, title: 'Could not save');
      return false;
    }
  }

  Future<void> _test() async {
    if (!await _save(quiet: true) || !mounted) return;
    ref.read(sshServiceProvider).disconnect(node);
    final output = await runWithProgress<String>(
      context,
      'Connecting to ${_host.text.trim()}…',
      () => ref
          .read(sshServiceProvider)
          .runChecked(node, r'echo "$(whoami)@$(hostname)"; uname -srm; uptime'),
      errorTitle: 'Connection failed',
    );
    if (output == null || !mounted) return;
    unawaited(ref.read(nodeStatsProvider(node).notifier).refresh());
    await showTextDialog(
      context,
      title: 'Connection successful',
      intro: 'The ${node.label} answered:',
      text: output.trim(),
    );
  }

  // --- Keys ---------------------------------------------------------------------

  Future<void> _storeKey(String pem, {String? passphrase, required String origin}) async {
    final store = ref.read(sshProfileProvider.notifier);
    await store.writeNodeSecret(node, NodeSecret.privateKey, pem.trim());
    await store.writeNodeSecret(node, NodeSecret.passphrase, passphrase);
    ref.read(sshServiceProvider).disconnect(node);
    _log('SSH key of the ${node.label} $origin');
    await _loadSecrets();
  }

  /// Validates [pem] (asking for the passphrase when needed) and stores it.
  Future<void> _importPem(String pem, {required String origin}) async {
    if (!KeyTools.looksLikePrivateKey(pem)) {
      await showErrorDialog(
        context,
        UnsupportedError(
          'This is not a private key. Use the private key file itself (for '
          'example id_ed25519, in OpenSSH, RSA or EC format), not the .pub '
          'public key, which cannot be used to log in.',
        ),
        title: 'Invalid key',
      );
      return;
    }
    String? passphrase;
    bool encrypted;
    try {
      encrypted = KeyTools.isEncrypted(pem);
    } catch (e) {
      if (mounted) await showErrorDialog(context, e, title: 'Invalid key');
      return;
    }
    if (encrypted) {
      if (!mounted) return;
      passphrase = await promptText(
        context,
        title: 'Key passphrase',
        label: 'Passphrase',
        helper: 'The key is encrypted. Its passphrase is kept in secure storage.',
        obscure: true,
        confirmLabel: 'Unlock',
      );
      if (passphrase == null) return;
    }
    if (!mounted) return;
    final info = await runWithProgress<KeyInfo>(
      context,
      'Checking the key…',
      () => KeyTools.inspect(pem, passphrase),
      errorTitle: 'Invalid key',
    );
    if (info == null) return;
    await _storeKey(pem, passphrase: passphrase, origin: origin);
    if (mounted) showSnack(context, 'Key imported (${info.type})');
  }

  Future<void> _pasteKey() async {
    final pem = await promptText(
      context,
      title: 'Paste private key',
      hint: 'Whole content of the private key file (e.g. ~/.ssh/id_ed25519)',
      multiline: true,
      monospace: true,
      sensitive: true,
      confirmLabel: 'Import',
    );
    if (pem == null || pem.trim().isEmpty || !mounted) return;
    await _importPem(pem, origin: 'imported (pasted)');
  }

  Future<void> _importFile() async {
    try {
      final file = await FilePicker.pickFile(dialogTitle: 'Select a private key (e.g. id_ed25519)');
      if (file == null) return;
      if ((await file.length() ?? 0) > 64 * 1024) {
        throw UnsupportedError('This file is too large to be an SSH private key.');
      }
      final pem = utf8.decode(await file.readAsBytes(), allowMalformed: true);
      // The key now lives in memory only; delete the plaintext copy that
      // file_picker makes in the app cache on Android / Apple platforms.
      await clearPickerCache();
      if (!mounted) return;
      await _importPem(pem, origin: 'imported from a file');
    } catch (e) {
      await clearPickerCache();
      if (mounted) await showErrorDialog(context, e, title: 'Import failed');
    }
  }

  Future<void> _generate() async {
    if (_secrets.hasPrivateKey) {
      final ok = await confirmDialog(
        context,
        title: 'Replace the current key?',
        message:
            'A new Ed25519 key will replace the stored one. Remember to add the '
            'new public key to ~/.ssh/authorized_keys on the ${node.label}.',
        confirmLabel: 'Generate',
      );
      if (!ok || !mounted) return;
    }
    final comment = 'celeaucloud-${node.name}';
    final key = KeyTools.generateEd25519(comment: comment);
    await _storeKey(key.privatePem, origin: 'generated (Ed25519)');
    if (!mounted) return;
    await _showPublicKey(key.publicLine, justGenerated: true);
  }

  Future<void> _showPublicKey(String publicLine, {bool justGenerated = false}) {
    final install = KeyTools.authorizedKeysInstallCommand(publicLine);
    return showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(justGenerated ? 'New key generated' : 'Public key'),
        content: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 640),
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'Add this public key to ~/.ssh/authorized_keys of the SSH user '
                  'on the device. The private key never leaves this app\'s '
                  'secure storage.',
                ),
                const SizedBox(height: 12),
                _CodeBox(text: publicLine),
                const SizedBox(height: 16),
                const Text('Or run this one-liner on the device:'),
                const SizedBox(height: 8),
                _CodeBox(text: install),
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () {
              Clipboard.setData(ClipboardData(text: install));
              showSnack(context, 'Command copied');
            },
            child: const Text('Copy command'),
          ),
          TextButton(
            onPressed: () {
              Clipboard.setData(ClipboardData(text: publicLine));
              showSnack(context, 'Public key copied');
            },
            child: const Text('Copy public key'),
          ),
          FilledButton(onPressed: () => Navigator.pop(context), child: const Text('Done')),
        ],
      ),
    );
  }

  /// Appends the public key to authorized_keys through the current (password)
  /// connection.
  Future<void> _installKey() async {
    final info = _keyInfo;
    if (info == null) return;
    final ok = await confirmDialog(
      context,
      title: 'Install the key on the ${node.label}?',
      message:
          'CeleauCloud connects with the current settings (e.g. password) and '
          'appends the public key to ~/.ssh/authorized_keys of '
          '${_user.text.trim()}. You can then switch to key authentication.',
      confirmLabel: 'Install',
    );
    if (!ok || !mounted) return;
    final done = await runWithProgress<bool>(context, 'Installing the public key…', () async {
      await ref
          .read(sshServiceProvider)
          .runChecked(node, KeyTools.authorizedKeysInstallCommand(info.publicLine));
      return true;
    }, errorTitle: 'Could not install the key');
    if (done == true && mounted) {
      _log('Public key installed on the ${node.label}');
      showSnack(context, 'Key installed. You can now use "Private key" authentication.');
    }
  }

  Future<void> _removeKey() async {
    final ok = await confirmDialog(
      context,
      title: 'Remove the stored key?',
      message: 'The private key and its passphrase will be erased from this device.',
      confirmLabel: 'Remove',
      icon: Icons.key_off_outlined,
    );
    if (!ok) return;
    final store = ref.read(sshProfileProvider.notifier);
    await store.writeNodeSecret(node, NodeSecret.privateKey, null);
    await store.writeNodeSecret(node, NodeSecret.passphrase, null);
    ref.read(sshServiceProvider).disconnect(node);
    _log('SSH key of the ${node.label} removed');
    await _loadSecrets();
  }

  Future<void> _copyKeyFromOther() async {
    final other = node.other;
    final store = ref.read(sshProfileProvider.notifier);
    final secrets = await store.readNodeSecrets(other);
    if (!secrets.hasPrivateKey) {
      if (mounted) showSnack(context, 'No key stored for the ${other.label}');
      return;
    }
    await _storeKey(
      secrets.privateKey!,
      passphrase: secrets.passphrase,
      origin: 'copied from the ${other.label}',
    );
    if (mounted) showSnack(context, 'Key copied from the ${other.label}');
  }

  Future<void> _editSudoPassword() async {
    final value = await promptText(
      context,
      title: 'sudo password',
      label: 'Password of ${_user.text.trim().isEmpty ? 'the SSH user' : _user.text.trim()}',
      helper:
          'Used only for root actions (reboot, shutdown, updates, sync). Leave '
          'empty to remove it and rely on passwordless sudo instead.',
      obscure: true,
    );
    if (value == null) return;
    await ref
        .read(sshProfileProvider.notifier)
        .writeNodeSecret(node, NodeSecret.sudoPassword, value.isEmpty ? null : value);
    _log('sudo password of the ${node.label} ${value.isEmpty ? 'removed' : 'updated'}');
    await _loadSecrets();
    if (mounted) showSnack(context, value.isEmpty ? 'sudo password removed' : 'sudo password saved');
  }

  Future<void> _forgetHostKey() async {
    final ok = await confirmDialog(
      context,
      title: 'Forget the trusted host key?',
      message:
          'The next connection will trust whatever key the server presents. Only '
          'do this if you know why the key changed (device reinstalled...).',
      confirmLabel: 'Forget',
      icon: Icons.gpp_maybe_outlined,
    );
    if (!ok) return;
    await ref.read(hostKeyStoreProvider).forget(node);
    ref.read(sshServiceProvider).disconnect(node);
    _log('Trusted host key of the ${node.label} forgotten');
    if (mounted) setState(() {});
  }

  // --- Build -------------------------------------------------------------------------

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final hostKey = ref.read(hostKeyStoreProvider).get(node);

    return Form(
      key: _formKey,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SectionCard(
            title: 'Connection',
            icon: Icons.settings_ethernet,
            subtitle: 'Through Tailscale: use the 100.x.y.z address or the MagicDNS name',
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                TextFormField(
                  controller: _host,
                  autocorrect: false,
                  keyboardType: TextInputType.url,
                  decoration: const InputDecoration(
                    labelText: 'Tailscale IP or hostname',
                    hintText: '100.x.y.z or my-device.tailnet-name.ts.net',
                    prefixIcon: Icon(Icons.lan_outlined),
                  ),
                  validator: (v) {
                    final s = (v ?? '').trim();
                    if (s.isEmpty) return 'Required';
                    if (s.contains(' ') || s.contains('/')) return 'Invalid host';
                    return null;
                  },
                ),
                const SizedBox(height: 12),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      flex: 3,
                      child: TextFormField(
                        controller: _user,
                        autocorrect: false,
                        decoration: const InputDecoration(
                          labelText: 'SSH username',
                          prefixIcon: Icon(Icons.person_outline),
                        ),
                        validator: (v) => (v ?? '').trim().isEmpty ? 'Required' : null,
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      flex: 2,
                      child: TextFormField(
                        controller: _port,
                        keyboardType: TextInputType.number,
                        inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                        decoration: const InputDecoration(labelText: 'SSH port'),
                        validator: (v) {
                          final p = int.tryParse((v ?? '').trim());
                          return p == null || p < 1 || p > 65535 ? '1–65535' : null;
                        },
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 16),
                SegmentedButton<SshAuthMethod>(
                  segments: [
                    for (final m in SshAuthMethod.values)
                      ButtonSegment(
                        value: m,
                        label: Text(m.label),
                        icon: Icon(m == SshAuthMethod.key ? Icons.key : Icons.password),
                      ),
                  ],
                  selected: {_method},
                  onSelectionChanged: (s) => setState(() => _method = s.first),
                ),
                if (_method == SshAuthMethod.password) ...[
                  const SizedBox(height: 12),
                  TextField(
                    controller: _password,
                    obscureText: !_passwordVisible,
                    autocorrect: false,
                    enableSuggestions: false,
                    enableIMEPersonalizedLearning: false,
                    decoration: InputDecoration(
                      labelText: _secrets.hasPassword
                          ? 'Password (stored — type to replace)'
                          : 'Password',
                      prefixIcon: const Icon(Icons.password),
                      suffixIcon: IconButton(
                        icon: Icon(_passwordVisible ? Icons.visibility_off : Icons.visibility),
                        onPressed: () => setState(() => _passwordVisible = !_passwordVisible),
                      ),
                    ),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    'Key authentication is recommended. A password is handy to '
                    'install a key the first time (see below).',
                    style: theme.textTheme.bodySmall,
                  ),
                ],
                const SizedBox(height: 16),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    FilledButton.icon(
                      onPressed: () => _save(),
                      icon: const Icon(Icons.save_outlined),
                      label: const Text('Save'),
                    ),
                    OutlinedButton.icon(
                      onPressed: _test,
                      icon: const Icon(Icons.network_check),
                      label: const Text('Test connection'),
                    ),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(height: 16),
          SectionCard(
            title: 'SSH key',
            icon: Icons.key,
            subtitle: 'Stored in the system keychain / keystore',
            child: _loadingSecrets
                ? const Center(child: CircularProgressIndicator())
                : Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      if (_keyInfo != null)
                        InfoBanner(
                          icon: Icons.verified_user_outlined,
                          text: '${_keyInfo!.type} · ${_keyInfo!.fingerprint}',
                        )
                      else if (_keyError != null)
                        InfoBanner(icon: Icons.error_outline, strong: true, text: _keyError!)
                      else
                        const InfoBanner(
                          icon: Icons.key_off_outlined,
                          text: 'No private key stored. Generate one here or import yours.',
                        ),
                      const SizedBox(height: 12),
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          FilledButton.icon(
                            onPressed: _generate,
                            icon: const Icon(Icons.auto_awesome),
                            label: const Text('Generate Ed25519'),
                          ),
                          OutlinedButton.icon(
                            onPressed: _pasteKey,
                            icon: const Icon(Icons.content_paste),
                            label: const Text('Paste key'),
                          ),
                          OutlinedButton.icon(
                            onPressed: _importFile,
                            icon: const Icon(Icons.file_open_outlined),
                            label: const Text('Import file'),
                          ),
                          OutlinedButton.icon(
                            onPressed: _copyKeyFromOther,
                            icon: const Icon(Icons.copy_outlined),
                            label: Text('Use ${node.other.shortLabel} key'),
                          ),
                          if (_keyInfo != null) ...[
                            OutlinedButton.icon(
                              onPressed: () => _showPublicKey(_keyInfo!.publicLine),
                              icon: const Icon(Icons.visibility_outlined),
                              label: const Text('Public key'),
                            ),
                            OutlinedButton.icon(
                              onPressed: _installKey,
                              icon: const Icon(Icons.upload),
                              label: const Text('Install on device'),
                            ),
                          ],
                          if (_secrets.hasPrivateKey)
                            OutlinedButton.icon(
                              onPressed: _removeKey,
                              icon: const Icon(Icons.delete_outline),
                              label: const Text('Remove'),
                            ),
                        ],
                      ),
                    ],
                  ),
          ),
          const SizedBox(height: 16),
          SectionCard(
            title: 'Root actions',
            icon: Icons.admin_panel_settings_outlined,
            subtitle: 'Reboot, shutdown, updates and SnapRAID need root',
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  _secrets.hasSudoPassword
                      ? 'A sudo password is stored: commands run with "sudo -S".'
                      : 'No sudo password stored: commands run with "sudo -n", which '
                            'requires a NOPASSWD rule for this user (or log in as root).',
                ),
                const SizedBox(height: 12),
                Align(
                  alignment: Alignment.centerLeft,
                  child: OutlinedButton.icon(
                    onPressed: _editSudoPassword,
                    icon: const Icon(Icons.lock_outline),
                    label: Text(_secrets.hasSudoPassword ? 'Change sudo password' : 'Set sudo password'),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 16),
          SectionCard(
            title: 'Trusted host key',
            icon: Icons.gpp_good_outlined,
            subtitle: 'Accepted on first connection, verified on every connection',
            child: hostKey == null
                ? const Text('No host key trusted yet. It will be recorded on the first connection.')
                : _HostKeyView(hostKey: hostKey, onForget: _forgetHostKey),
          ),
        ],
      ),
    );
  }
}

class _HostKeyView extends StatelessWidget {
  const _HostKeyView({required this.hostKey, required this.onForget});

  final TrustedHostKey hostKey;
  final VoidCallback onForget;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _CodeBox(text: '${hostKey.type}\n${hostKey.fingerprint}'),
        const SizedBox(height: 8),
        Text(
          'For ${hostKey.host}:${hostKey.port} · first seen ${formatDateTime(hostKey.firstSeen, seconds: false)}',
          style: Theme.of(context).textTheme.bodySmall,
        ),
        const SizedBox(height: 12),
        Align(
          alignment: Alignment.centerLeft,
          child: OutlinedButton.icon(
            onPressed: onForget,
            icon: const Icon(Icons.gpp_maybe_outlined),
            label: const Text('Forget trusted host key'),
          ),
        ),
      ],
    );
  }
}

class _CodeBox extends StatelessWidget {
  const _CodeBox({required this.text});

  final String text;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: Theme.of(context).colorScheme.surfaceContainer,
        borderRadius: BorderRadius.circular(10),
      ),
      child: SelectableText(text, style: AppTheme.mono(context, size: 12)),
    );
  }
}
