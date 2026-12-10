import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/widgets/brand.dart';
import '../../core/widgets/common.dart';
import '../../core/widgets/dialogs.dart';
import '../../data/models/log_entry.dart';
import '../../data/storage/secure_store.dart';
import '../../providers/cloud_providers.dart';
import '../../providers/core_providers.dart';
import '../../providers/log_provider.dart';
import '../../providers/session_provider.dart';
import '../../services/family/password.dart';
import '../../services/ssh/ssh_errors.dart';
import 'password_fields.dart';

/// Changes the password of the signed-in account. [forced]: the password was
/// chosen by the administrator and must be replaced before going further.
class ChangePasswordScreen extends ConsumerStatefulWidget {
  const ChangePasswordScreen({super.key, this.forced = false});

  final bool forced;

  static Future<void> open(BuildContext context) => Navigator.of(context).push(
    MaterialPageRoute<void>(builder: (_) => const ChangePasswordScreen()),
  );

  @override
  ConsumerState<ChangePasswordScreen> createState() => _ChangePasswordState();
}

class _ChangePasswordState extends ConsumerState<ChangePasswordScreen> {
  final _form = GlobalKey<FormState>();
  final _current = TextEditingController();
  final _next = TextEditingController();
  String? _stored;
  String? _error;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    if (widget.forced) {
      ref.read(secureStoreProvider).readFileBrowserCredentials().then((c) {
        if (mounted) setState(() => _stored = c.password);
      });
    }
  }

  @override
  void dispose() {
    _current.dispose();
    _next.dispose();
    super.dispose();
  }

  /// The forced screen already knows the provisional password.
  bool get _askCurrent => !widget.forced || _stored == null;

  Future<void> _submit() async {
    if (_busy || !_form.currentState!.validate()) return;
    final backend = ref.read(cloudBackendProvider);
    final session = ref.read(sessionProvider).session;
    if (backend == null || session == null) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    final store = ref.read(secureStoreProvider);
    final revision = ref.read(fileBrowserCredentialsRevisionProvider.notifier);
    final log = ref.read(activitySinkProvider);
    final navigator = Navigator.of(context);
    var changed = false;
    try {
      await changeOwnPassword(
        backend,
        current: _askCurrent ? _current.text : _stored!,
        next: _next.text,
        home: session.home,
        remember: (password) async {
          await store.writeFileBrowserSecret(FileBrowserSecret.password, password);
          changed = true;
        },
      );
      log(LogLevel.info, LogCategory.security, 'Password changed');
      if (!widget.forced) {
        if (mounted) showSnack(context, 'Password changed');
        navigator.pop();
      }
    } catch (e) {
      if (mounted) {
        setState(
          () => _error = changed
              ? 'Your password is changed, but the server could not be told: '
                    '${describeError(e)}'
              : describeError(e),
        );
      }
    } finally {
      // A retry starts from the password the server now has.
      if (changed && _stored != null) _stored = _next.text;
      // Signs in again with the new password and reads the flag again.
      if (changed) revision.bump();
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final form = Form(
      key: _form,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (widget.forced) ...[
            const Center(child: BrandLogo.square(height: 72)),
            const SizedBox(height: 16),
            Text(
              'Choose your own password',
              textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.headlineSmall,
            ),
            const SizedBox(height: 8),
            const Text(
              'The current one is provisional: whoever created your account '
              'knows it. Replace it to continue.',
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 24),
          ],
          if (_askCurrent) ...[
            TextFormField(
              controller: _current,
              obscureText: true,
              autocorrect: false,
              enableSuggestions: false,
              enableIMEPersonalizedLearning: false,
              decoration: const InputDecoration(labelText: 'Current password'),
              validator: (v) => (v ?? '').isEmpty ? 'Required' : null,
            ),
            const SizedBox(height: 12),
          ],
          PasswordPair(
            controller: _next,
            label: 'New password',
            differentFrom: () => _askCurrent ? _current.text : _stored!,
            onSubmitted: _submit,
          ),
          if (_error != null) ...[
            const SizedBox(height: 12),
            InfoBanner(icon: Icons.error_outline, text: _error!),
          ],
          const SizedBox(height: 20),
          FilledButton(
            onPressed: _busy ? null : _submit,
            child: Text(_busy ? 'Changing…' : 'Change password'),
          ),
          if (widget.forced) ...[
            const SizedBox(height: 8),
            TextButton(
              onPressed: _busy ? null : () => signOutFileBrowser(ref),
              child: const Text('Sign out'),
            ),
          ],
        ],
      ),
    );
    return Scaffold(
      appBar: widget.forced ? null : AppBar(title: const Text('Change password')),
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 420),
              child: form,
            ),
          ),
        ),
      ),
    );
  }
}
