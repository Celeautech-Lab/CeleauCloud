import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/utils/format.dart';
import '../../core/widgets/common.dart';
import '../../core/widgets/dialogs.dart';
import '../../providers/cloud_providers.dart';
import '../../providers/core_providers.dart';
import '../../providers/lock_provider.dart';
import '../../providers/ssh_vault_provider.dart';
import '../../services/family/session.dart';
import '../../services/filebrowser/fb_client.dart';
import 'app_lock_setup.dart';

/// FileBrowser connection settings, as a page (from Settings).
class FileBrowserSettingsPage extends StatelessWidget {
  const FileBrowserSettingsPage({super.key});

  static Future<void> open(BuildContext context) => Navigator.of(context).push(
    MaterialPageRoute<void>(builder: (_) => const FileBrowserSettingsPage()),
  );

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('FileBrowser')),
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(16),
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 760),
            child: const Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                FileBrowserSettingsForm(),
                SizedBox(height: 16),
                _ThumbnailCacheCard(),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Reusable form (also embedded in onboarding).
class FileBrowserSettingsForm extends ConsumerStatefulWidget {
  const FileBrowserSettingsForm({super.key});

  @override
  ConsumerState<FileBrowserSettingsForm> createState() => _FileBrowserSettingsFormState();
}

class _FileBrowserSettingsFormState extends ConsumerState<FileBrowserSettingsForm> {
  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _url;
  final _user = TextEditingController();
  final _password = TextEditingController();
  bool _passwordVisible = false;
  bool _hasPassword = false;
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _url = TextEditingController(text: ref.read(fileBrowserUrlProvider))
      ..addListener(() => setState(() {}));
    unawaited(_load());
  }

  @override
  void dispose() {
    _url.dispose();
    _user.dispose();
    _password.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final creds = await ref.read(secureStoreProvider).readFileBrowserCredentials();
      if (!mounted) return;
      setState(() {
        _user.text = creds.username ?? '';
        _hasPassword = (creds.password ?? '').isNotEmpty;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _loading = false);
      await showErrorDialog(context, e, title: 'Cannot read secure storage');
    }
  }

  Future<bool> _save({bool quiet = false}) async {
    if (!(_formKey.currentState?.validate() ?? false)) return false;
    if (!_hasPassword && _password.text.isEmpty) {
      showSnack(context, 'Enter the FileBrowser password');
      return false;
    }
    try {
      await saveFileBrowserSettings(
        ref,
        url: _url.text,
        username: _user.text,
        newPassword: _password.text.isEmpty ? null : _password.text,
      );
      if (_password.text.isNotEmpty) _hasPassword = true;
      _password.clear();
      if (mounted) {
        setState(() {});
        if (!quiet) showSnack(context, 'Saved');
      }
      return true;
    } catch (e) {
      if (mounted) await showErrorDialog(context, e, title: 'Could not save');
      return false;
    }
  }

  Future<void> _test() async {
    if (!await _save(quiet: true) || !mounted) return;
    final client = ref.read(cloudBackendProvider);
    if (client == null) return;
    final message = await runWithProgress<String>(
      context,
      'Connecting to ${client.baseUrl.host}…',
      () async {
        await client.signIn();
        final session = await CloudSession.resolve(client, _user.text.trim());
        return [
          'Signed in as ${session.username}.',
          'Role: ${session.isAdmin ? 'administrator' : 'standard user'}.',
          'Personal folder: ${session.home}',
        ].join('\n');
      },
      errorTitle: 'Connection failed',
    );
    if (message == null || !mounted) return;
    await showTextDialog(context, title: 'Connection successful', text: message);
  }

  static const _removed =
      'The address, username and password are erased from this device and '
      'cached previews are deleted. Files on the NAS are not affected.';

  /// With SSH settings: erase them too (the default), or keep them encrypted.
  /// Null when cancelled.
  Future<bool?> _askAboutSsh() => showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      icon: const Icon(Icons.cloud_off_outlined, size: 32),
      title: const Text('Remove the FileBrowser server?'),
      content: const Text(
        '$_removed\n\n'
        'This account also has SSH settings on this device. Delete them too, '
        'or keep them encrypted with its PIN or password (its App Lock then '
        'stays, and is asked at the next sign-in).',
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        TextButton(
          onPressed: () => Navigator.pop(context, true),
          child: const Text('Keep them encrypted'),
        ),
        FilledButton(
          autofocus: true,
          onPressed: () => Navigator.pop(context, false),
          child: const Text('Delete them too'),
        ),
      ],
    ),
  );

  /// Makes sure the SSH settings of [account] are encrypted before they are
  /// kept. False when that cannot be done: nothing is removed then.
  Future<bool> _seal(String account) async {
    final lock = ref.read(appLockProvider.notifier);
    if (!await lock.hasLock(account)) {
      if (!mounted) return false;
      if (ref.read(appLockProvider).account == account) {
        // No PIN yet: choosing one encrypts them.
        await AppLockSetup.enable(context, ref);
      }
      return await lock.hasLock(account) &&
          await ref.read(sshVaultProvider).isSealed(account);
    }
    if (!mounted) return false;
    final secret = await promptText(
      context,
      title: 'PIN or password of this account',
      helper: 'Needed to keep its SSH settings encrypted.',
      obscure: true,
      confirmLabel: 'Continue',
    );
    if (secret == null || !mounted) return false;
    final sealed = await runWithProgress<bool>(
      context,
      'Encrypting…',
      () => lock.sealFor(account, secret),
    );
    if (sealed == false && mounted) showSnack(context, 'Wrong PIN or password');
    return sealed == true;
  }

  Future<void> _remove() async {
    // The account of the App Lock when the stored address or user is gone:
    // its SSH settings are never erased without asking.
    final account =
        await storedAccountId(ref) ?? ref.read(appLockProvider).account;
    final hasSsh =
        account != null && await ref.read(sshVaultProvider).exists(account);
    if (!mounted) return;
    var keepSsh = false;
    if (hasSsh) {
      final keep = await _askAboutSsh();
      if (keep == null) return;
      keepSsh = keep;
      if (keepSsh && !await _seal(account)) {
        if (mounted) showSnack(context, 'Nothing was removed');
        return;
      }
    } else {
      final ok = await confirmDialog(
        context,
        title: 'Remove the FileBrowser server?',
        message: _removed,
        confirmLabel: 'Remove',
        icon: Icons.cloud_off_outlined,
      );
      if (!ok) return;
    }
    if (!mounted) return;
    await removeFileBrowserSettings(ref, account: account, keepSsh: keepSsh);
    if (!mounted) return;
    _url.clear();
    _user.clear();
    _password.clear();
    setState(() => _hasPassword = false);
    showSnack(context, 'FileBrowser server removed');
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final uri = Uri.tryParse(_url.text.trim());
    final insecure = uri != null &&
        FileBrowserClient.validateUrl(_url.text) == null &&
        uri.scheme == 'http' &&
        !FileBrowserClient.isPrivateTransport(uri.host);

    return Form(
      key: _formKey,
      child: SectionCard(
        title: 'FileBrowser server',
        icon: Icons.cloud_outlined,
        subtitle: 'The FileBrowser instance running on the NAS (Docker)',
        child: _loading
            ? const Padding(
                padding: EdgeInsets.all(24),
                child: Center(child: CircularProgressIndicator()),
              )
            : Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  TextFormField(
                    controller: _url,
                    autocorrect: false,
                    enableSuggestions: false,
                    keyboardType: TextInputType.url,
                    decoration: const InputDecoration(
                      labelText: 'Server URL',
                      hintText: 'http://100.x.y.z:8080 or https://nas.your-tailnet.ts.net',
                      prefixIcon: Icon(Icons.link),
                    ),
                    validator: (v) => FileBrowserClient.validateUrl(v ?? ''),
                  ),
                  if (insecure) ...[
                    const SizedBox(height: 12),
                    const InfoBanner(
                      icon: Icons.gpp_bad_outlined,
                      strong: true,
                      text:
                          'This address uses plain http:// outside Tailscale: the '
                          'password and your files would travel unencrypted on this '
                          'network. Use the NAS Tailscale address (100.x.y.z), its '
                          '*.ts.net name, or an https:// URL.',
                    ),
                  ],
                  const SizedBox(height: 12),
                  TextFormField(
                    controller: _user,
                    autocorrect: false,
                    enableSuggestions: false,
                    enableIMEPersonalizedLearning: false,
                    decoration: const InputDecoration(
                      labelText: 'Username',
                      prefixIcon: Icon(Icons.person_outline),
                    ),
                    validator: (v) => (v ?? '').trim().isEmpty ? 'Required' : null,
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: _password,
                    obscureText: !_passwordVisible,
                    autocorrect: false,
                    enableSuggestions: false,
                    enableIMEPersonalizedLearning: false,
                    decoration: InputDecoration(
                      labelText: _hasPassword ? 'Password (stored — type to replace)' : 'Password',
                      prefixIcon: const Icon(Icons.password),
                      suffixIcon: IconButton(
                        tooltip: _passwordVisible ? 'Hide' : 'Show',
                        icon: Icon(_passwordVisible ? Icons.visibility_off : Icons.visibility),
                        onPressed: () => setState(() => _passwordVisible = !_passwordVisible),
                      ),
                    ),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    'Username and password are kept in the system keychain / keystore. '
                    'The session token stays in memory and is renewed automatically.',
                    style: theme.textTheme.bodySmall,
                  ),
                  const SizedBox(height: 12),
                  const InfoBanner(
                    icon: Icons.shield_outlined,
                    text:
                        'FileBrowser no longer receives security fixes. Keep it '
                        'reachable only through your tailnet (never forward its port '
                        'to the internet). Family members need their own account, '
                        'created in "Family & quotas". See docs/guide/05-family.md.',
                  ),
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
                      if (ref.watch(fileBrowserUrlProvider).isNotEmpty)
                        OutlinedButton.icon(
                          onPressed: _remove,
                          icon: const Icon(Icons.delete_outline),
                          label: const Text('Remove'),
                        ),
                    ],
                  ),
                ],
              ),
      ),
    );
  }
}

class _ThumbnailCacheCard extends ConsumerStatefulWidget {
  const _ThumbnailCacheCard();

  @override
  ConsumerState<_ThumbnailCacheCard> createState() => _ThumbnailCacheCardState();
}

class _ThumbnailCacheCardState extends ConsumerState<_ThumbnailCacheCard> {
  int? _bytes;

  @override
  void initState() {
    super.initState();
    unawaited(_measure());
  }

  Future<void> _measure() async {
    final size = await ref.read(thumbnailCacheProvider).diskUsage();
    if (mounted) setState(() => _bytes = size);
  }

  Future<void> _clear() async {
    await ref.read(thumbnailCacheProvider).clear();
    await _measure();
    if (mounted) showSnack(context, 'Preview cache cleared');
  }

  @override
  Widget build(BuildContext context) {
    final bytes = _bytes;
    return SectionCard(
      title: 'Preview cache',
      icon: Icons.photo_library_outlined,
      subtitle: 'Thumbnails kept on this device for smooth scrolling',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            bytes == null
                ? 'Measuring…'
                : '${formatBytes(bytes)} used (limit 200 MB). Stored in the app\'s '
                      'private cache with hashed names; never backed up.',
          ),
          const SizedBox(height: 12),
          Align(
            alignment: Alignment.centerLeft,
            child: OutlinedButton.icon(
              onPressed: bytes == null || bytes == 0 ? null : _clear,
              icon: const Icon(Icons.cleaning_services_outlined),
              label: const Text('Clear cache'),
            ),
          ),
        ],
      ),
    );
  }
}
