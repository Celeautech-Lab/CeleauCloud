import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/widgets/dialogs.dart';
import '../../providers/lock_provider.dart';
import '../../providers/ssh_vault_provider.dart';
import '../../services/security/app_lock.dart';

/// Dialogs to turn the App Lock on, change it or turn it off.
abstract final class AppLockSetup {
  static Future<void> enable(BuildContext context, WidgetRef ref) async {
    final result = await showDialog<(LockType, String)>(
      context: context,
      builder: (_) => const _NewCredentialDialog(),
    );
    if (result == null || !context.mounted) return;
    final ok = await runWithProgress<bool>(context, 'Securing…', () async {
      await ref.read(appLockProvider.notifier).enable(result.$1, result.$2);
      return true;
    });
    if (ok == true && context.mounted) showSnack(context, 'App Lock enabled');
  }

  static Future<bool> _verifyCurrent(BuildContext context, WidgetRef ref) async {
    final type = ref.read(appLockProvider).type ?? LockType.pin;
    final current = await promptText(
      context,
      title: 'Current ${type.label.toLowerCase()}',
      obscure: true,
      keyboardType: type == LockType.pin ? TextInputType.number : null,
      confirmLabel: 'Continue',
    );
    if (current == null || !context.mounted) return false;
    final valid = await runWithProgress<bool>(
      context,
      'Checking…',
      () => ref.read(appLockProvider.notifier).verify(current),
    );
    if (valid != true && context.mounted) {
      showSnack(context, 'Wrong ${type.label.toLowerCase()}');
    }
    return valid == true;
  }

  static Future<void> change(BuildContext context, WidgetRef ref) async {
    if (!await _verifyCurrent(context, ref) || !context.mounted) return;
    await enable(context, ref);
  }

  static Future<void> disable(BuildContext context, WidgetRef ref) async {
    if (!await _verifyCurrent(context, ref) || !context.mounted) return;
    final account = ref.read(appLockProvider).account;
    if (account != null &&
        await ref.read(sshVaultProvider).isSealed(account)) {
      if (!context.mounted) return;
      final ok = await confirmDialog(
        context,
        title: 'Stop encrypting the SSH settings?',
        message:
            'Without App Lock, the SSH keys and passwords of this account are '
            'no longer encrypted by the app: only the secure storage of the '
            'system protects them.',
        confirmLabel: 'Turn off anyway',
        icon: Icons.warning_amber_outlined,
      );
      if (!ok || !context.mounted) return;
    }
    await ref.read(appLockProvider.notifier).disable();
    if (context.mounted) showSnack(context, 'App Lock turned off');
  }
}

class _NewCredentialDialog extends StatefulWidget {
  const _NewCredentialDialog();

  @override
  State<_NewCredentialDialog> createState() => _NewCredentialDialogState();
}

class _NewCredentialDialogState extends State<_NewCredentialDialog> {
  LockType _type = LockType.pin;
  final _first = TextEditingController();
  final _second = TextEditingController();
  String? _error;

  @override
  void dispose() {
    _first.dispose();
    _second.dispose();
    super.dispose();
  }

  void _submit() {
    final a = _first.text;
    final b = _second.text;
    final error = switch (_type) {
      LockType.pin when a.length < 4 => 'Use at least 4 digits',
      LockType.pin when a.length > 12 => 'Use at most 12 digits',
      LockType.password when a.length < 6 => 'Use at least 6 characters',
      _ when a != b => 'The two entries do not match',
      _ => null,
    };
    if (error != null) {
      setState(() => _error = error);
      return;
    }
    Navigator.pop(context, (_type, a));
  }

  @override
  Widget build(BuildContext context) {
    final pin = _type == LockType.pin;
    InputDecoration deco(String label) => InputDecoration(labelText: label);
    return AlertDialog(
      icon: const Icon(Icons.lock_outline, size: 32),
      title: const Text('Set up App Lock'),
      content: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 400),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SegmentedButton<LockType>(
              segments: const [
                ButtonSegment(value: LockType.pin, label: Text('PIN'), icon: Icon(Icons.pin_outlined)),
                ButtonSegment(value: LockType.password, label: Text('Password'), icon: Icon(Icons.password)),
              ],
              selected: {_type},
              onSelectionChanged: (s) => setState(() {
                _type = s.first;
                _first.clear();
                _second.clear();
                _error = null;
              }),
            ),
            const SizedBox(height: 16),
            TextField(
              controller: _first,
              autofocus: true,
              obscureText: true,
              autocorrect: false,
              enableSuggestions: false,
              enableIMEPersonalizedLearning: false,
              keyboardType: pin ? TextInputType.number : TextInputType.visiblePassword,
              inputFormatters: pin ? [FilteringTextInputFormatter.digitsOnly] : null,
              decoration: deco(pin ? 'New PIN (4–12 digits)' : 'New password'),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _second,
              obscureText: true,
              autocorrect: false,
              enableSuggestions: false,
              enableIMEPersonalizedLearning: false,
              keyboardType: pin ? TextInputType.number : TextInputType.visiblePassword,
              inputFormatters: pin ? [FilteringTextInputFormatter.digitsOnly] : null,
              decoration: deco('Confirm'),
              onSubmitted: (_) => _submit(),
            ),
            if (_error != null) ...[
              const SizedBox(height: 12),
              Text(_error!, style: const TextStyle(fontWeight: FontWeight.w700)),
            ],
            const SizedBox(height: 12),
            const Text(
              'Only a salted PBKDF2 hash is stored, in secure storage. If you '
              'forget it, the app can only be reset (your devices are not affected).',
              style: TextStyle(fontSize: 12),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
        FilledButton(onPressed: _submit, child: const Text('Turn on')),
      ],
    );
  }
}
