import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/constants.dart';
import '../../core/widgets/brand.dart';
import '../../core/widgets/dialogs.dart';
import '../../providers/app_reset.dart';
import '../../providers/lock_provider.dart';
import '../../services/security/app_lock.dart';

class LockScreen extends ConsumerStatefulWidget {
  const LockScreen({super.key});

  @override
  ConsumerState<LockScreen> createState() => _LockScreenState();
}

class _LockScreenState extends ConsumerState<LockScreen> {
  final _controller = TextEditingController();
  final _focus = FocusNode();
  bool _busy = false;
  bool _visible = false;
  String? _message;
  Timer? _countdown;

  @override
  void dispose() {
    _countdown?.cancel();
    _controller.dispose();
    _focus.dispose();
    super.dispose();
  }

  Future<void> _unlock() async {
    final secret = _controller.text;
    if (secret.isEmpty || _busy) return;
    setState(() {
      _busy = true;
      _message = null;
    });
    final result = await ref.read(appLockProvider.notifier).unlock(secret);
    if (!mounted) return;
    _controller.clear();
    setState(() => _busy = false);
    switch (result) {
      case UnlockResult.success:
        return;
      case UnlockResult.wrong:
        unawaited(HapticFeedback.heavyImpact());
        _startCountdownIfNeeded();
        setState(() => _message ??= 'Wrong ${_typeLabel.toLowerCase()}.');
      case UnlockResult.throttled:
        _startCountdownIfNeeded();
    }
    _focus.requestFocus();
  }

  void _startCountdownIfNeeded() {
    final retryAt = ref.read(appLockProvider).retryAt;
    if (retryAt == null) return;
    _countdown?.cancel();
    void tick() {
      final left = retryAt.difference(DateTime.now()).inSeconds;
      if (!mounted) return;
      setState(() {
        _message = left > 0 ? 'Too many attempts. Try again in $left s.' : null;
      });
      if (left <= 0) _countdown?.cancel();
    }

    tick();
    _countdown = Timer.periodic(const Duration(seconds: 1), (_) => tick());
  }

  String get _typeLabel => ref.read(appLockProvider).type?.label ?? 'PIN';

  Future<void> _forgot() async {
    final ok = await typedConfirmDialog(
      context,
      title: 'Reset CeleauCloud?',
      message:
          'Without the ${_typeLabel.toLowerCase()} the only way in is to erase '
          'everything stored by the app on this device: connection settings, '
          'SSH keys, passwords, paths and activity logs. Your Pi and NAS are '
          'not affected.',
      phrase: 'RESET',
      confirmLabel: 'Erase everything',
    );
    if (!ok || !mounted) return;
    await resetApp(ref);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final lock = ref.watch(appLockProvider);
    final isPin = lock.type != LockType.password;
    final throttled =
        lock.retryAt != null && DateTime.now().isBefore(lock.retryAt!);

    return Scaffold(
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 380),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const BrandLogo.square(height: 88),
                  const SizedBox(height: 20),
                  Text(
                    AppInfo.name,
                    style: theme.textTheme.headlineSmall?.copyWith(
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    'Enter your ${isPin ? 'PIN' : 'password'} to unlock',
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                  const SizedBox(height: 28),
                  TextField(
                    controller: _controller,
                    focusNode: _focus,
                    autofocus: true,
                    obscureText: !_visible,
                    enabled: !throttled,
                    autocorrect: false,
                    enableSuggestions: false,
                    enableIMEPersonalizedLearning: false,
                    keyboardType: isPin ? TextInputType.number : TextInputType.visiblePassword,
                    inputFormatters: isPin
                        ? [FilteringTextInputFormatter.digitsOnly]
                        : null,
                    textAlign: isPin ? TextAlign.center : TextAlign.start,
                    style: isPin
                        ? const TextStyle(fontSize: 24, letterSpacing: 10)
                        : null,
                    decoration: InputDecoration(
                      hintText: isPin ? '• • • •' : 'Password',
                      suffixIcon: IconButton(
                        tooltip: _visible ? 'Hide' : 'Show',
                        icon: Icon(
                          _visible ? Icons.visibility_off : Icons.visibility,
                        ),
                        onPressed: () => setState(() => _visible = !_visible),
                      ),
                    ),
                    onSubmitted: (_) => _unlock(),
                  ),
                  const SizedBox(height: 12),
                  SizedBox(
                    height: 20,
                    child: _message == null
                        ? null
                        : Text(
                            _message!,
                            style: const TextStyle(fontWeight: FontWeight.w700),
                          ),
                  ),
                  const SizedBox(height: 12),
                  SizedBox(
                    width: double.infinity,
                    child: FilledButton.icon(
                      onPressed: _busy || throttled ? null : _unlock,
                      icon: _busy
                          ? const SizedBox.square(
                              dimension: 18,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : const Icon(Icons.lock_open),
                      label: const Text('Unlock'),
                    ),
                  ),
                  const SizedBox(height: 24),
                  TextButton(
                    onPressed: _forgot,
                    child: Text('Forgot your ${isPin ? 'PIN' : 'password'}?'),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
