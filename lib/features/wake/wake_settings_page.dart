import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/widgets/common.dart';
import '../../core/widgets/dialogs.dart';
import '../../core/widgets/page_scaffold.dart';
import '../../providers/core_providers.dart';
import '../../providers/wake_provider.dart';
import '../../services/filebrowser/fb_client.dart';
import '../../services/wake/wake_service.dart';

class WakeSettingsPage extends StatelessWidget {
  const WakeSettingsPage({super.key});

  static Future<void> open(BuildContext context) => Navigator.of(
    context,
  ).push(MaterialPageRoute<void>(builder: (_) => const WakeSettingsPage()));

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Wake service')),
    body: const SafeArea(
      top: false,
      child: PageBody(
        maxWidth: 720,
        children: [
          InfoBanner(
            icon: Icons.power_settings_new,
            text:
                'A small service on the Raspberry Pi that can wake the server. '
                'Use its Tailscale address, for example '
                'http://100.x.y.z:8787, and its token.',
          ),
          SizedBox(height: 16),
          WakeSettingsForm(),
        ],
      ),
    ),
  );
}

/// Address and token of the wake service (also on the sign-in screen).
class WakeSettingsForm extends ConsumerStatefulWidget {
  const WakeSettingsForm({super.key, this.extraButton});

  final Widget? extraButton;

  @override
  ConsumerState<WakeSettingsForm> createState() => _WakeSettingsFormState();
}

class _WakeSettingsFormState extends ConsumerState<WakeSettingsForm> {
  final _form = GlobalKey<FormState>();
  late final _url = TextEditingController(text: ref.read(wakeUrlProvider));
  final _token = TextEditingController();
  bool _hasToken = false;

  @override
  void initState() {
    super.initState();
    unawaited(_readToken());
  }

  Future<void> _readToken() async {
    final token = await ref.read(secureStoreProvider).read(wakeTokenKey);
    if (mounted) setState(() => _hasToken = token != null && token.isNotEmpty);
  }

  @override
  void dispose() {
    _url.dispose();
    _token.dispose();
    super.dispose();
  }

  bool _valid() => _form.currentState!.validate();

  Future<void> _save() async {
    await saveWakeSettings(ref, _url.text, _token.text);
    if (!mounted) return;
    _token.clear();
    await _readToken();
  }

  /// Asks `/status` with what is typed, then keeps it only when it answers.
  Future<void> _test() async {
    if (!_valid()) return;
    final store = ref.read(secureStoreProvider);
    final typed = _token.text.trim();
    final service = WakeService(
      baseUrl: WakeService.parseUrl(_url.text)!,
      token: () async => typed.isNotEmpty ? typed : store.read(wakeTokenKey),
    );
    final state = await runWithProgress<NasState>(
      context,
      'Asking the wake service…',
      service.status,
      errorTitle: 'Wake service test failed',
    );
    if (state == null || !mounted) return;
    showSnack(
      context,
      'Wake service OK. The server is ${state == NasState.up ? 'on' : 'off'}.',
    );
    await _save();
  }

  @override
  Widget build(BuildContext context) {
    final uri = WakeService.parseUrl(_url.text);
    final insecure =
        uri != null &&
        uri.scheme == 'http' &&
        !FileBrowserClient.isPrivateTransport(uri.host);
    return Form(
      key: _form,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          TextFormField(
            controller: _url,
            autocorrect: false,
            keyboardType: TextInputType.url,
            onChanged: (_) => setState(() {}),
            decoration: const InputDecoration(
              labelText: 'Wake service address',
              hintText: 'http://100.x.y.z:8787',
            ),
            validator: (v) => WakeService.parseUrl(v ?? '') == null
                ? 'Enter an http:// or https:// address'
                : null,
          ),
          const SizedBox(height: 12),
          TextFormField(
            controller: _token,
            obscureText: true,
            autocorrect: false,
            enableSuggestions: false,
            enableIMEPersonalizedLearning: false,
            decoration: InputDecoration(
              labelText: 'Wake service token',
              helperText: _hasToken
                  ? 'A token is saved. Leave empty to keep it.'
                  : null,
            ),
            validator: (v) =>
                !_hasToken && (v ?? '').trim().isEmpty ? 'Required' : null,
          ),
          if (insecure) ...[
            const SizedBox(height: 12),
            const InfoBanner(
              icon: Icons.warning_amber_outlined,
              strong: true,
              text:
                  'This http:// address is not on Tailscale: the token would '
                  'travel unencrypted.',
            ),
          ],
          const SizedBox(height: 16),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              FilledButton(
                onPressed: () async {
                  if (!_valid()) return;
                  await _save();
                  if (context.mounted) showSnack(context, 'Saved');
                },
                child: const Text('Save'),
              ),
              OutlinedButton(onPressed: _test, child: const Text('Test')),
              if (_hasToken)
                TextButton(
                  onPressed: () async {
                    await removeWakeSettings(ref);
                    _url.clear();
                    await _readToken();
                  },
                  child: const Text('Remove'),
                ),
              ?widget.extraButton,
            ],
          ),
        ],
      ),
    );
  }
}
