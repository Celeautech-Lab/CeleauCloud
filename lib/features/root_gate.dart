import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../data/models/log_entry.dart';
import '../providers/family_provider.dart';
import '../providers/lock_provider.dart';
import '../providers/log_provider.dart';
import '../providers/opened_file_provider.dart';
import '../providers/presence_provider.dart';
import '../providers/session_provider.dart';
import '../providers/settings_provider.dart';
import '../providers/ssh_providers.dart';
import '../providers/ssh_vault_provider.dart';
import '../providers/terminal_provider.dart';
import '../services/security/app_lock.dart';
import 'family/change_password_screen.dart';
import 'family/sign_in_screen.dart';
import 'lock/lock_screen.dart';
import 'onboarding/onboarding_screen.dart';
import 'settings/app_lock_setup.dart';
import 'settings/config_transfer.dart';
import 'shell/home_shell.dart';

/// Decides what the user sees: lock screen, onboarding or the app.
class RootGate extends ConsumerStatefulWidget {
  const RootGate({super.key});

  @override
  ConsumerState<RootGate> createState() => _RootGateState();
}

class _RootGateState extends ConsumerState<RootGate> {
  late final AppLifecycleListener _lifecycle;

  /// Any key counts as someone being there (see [presenceProvider]).
  bool _onKey(KeyEvent _) {
    ref.read(presenceProvider.notifier).touch();
    return false;
  }

  void _touch([PointerEvent? _]) => ref.read(presenceProvider.notifier).touch();
  DateTime? _hiddenAt;
  bool _shellBuilt = false;
  bool _wasAdmin = false;

  bool _offering = false;

  /// Tells the App Lock whose lock applies.
  void _syncLockAccount(SessionState state) {
    final session = state.session;
    if (state.loading || session == null) return;
    ref
        .read(appLockProvider.notifier)
        .signedInAs(
          AppLockService.accountId(session.server, session.username),
        );
  }

  /// After signing in to an account without a lock.
  Future<void> _offerLock() async {
    if (_offering || !mounted) return;
    _offering = true;
    final wanted = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (context) => AlertDialog(
        icon: const Icon(Icons.lock_outline, size: 32),
        title: const Text('Protect this account?'),
        content: const Text(
          'A PIN or password asked when the app opens. It belongs to this '
          'account on this device only. For an administrator, it also '
          'encrypts the SSH settings.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('No PIN'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Set up'),
          ),
        ],
      ),
    );
    if (mounted) {
      if (wanted == false) {
        await ref.read(appLockProvider.notifier).declineSetup();
      } else if (wanted == true) {
        await AppLockSetup.enable(context, ref);
      }
    }
    _offering = false;
  }

  /// The app was opened with a settings file: same import as from the settings,
  /// with its passphrase and its confirmation.
  Future<void> _importOpened() async {
    if (!mounted) return;
    final path = ref.read(openedFileProvider.notifier).take();
    if (path != null) await importSettings(context, ref, path: path);
  }

  /// Grace period before re-locking (switching apps briefly, file dialogs).
  static const _relockAfter = Duration(seconds: 60);

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(
      onHide: () => _hiddenAt = DateTime.now(),
      onShow: _maybeRelock,
      // An administrator may have changed what this account may do.
      onResume: () =>
          unawaited(ref.read(sessionProvider.notifier).refreshPermissions()),
    );
    HardwareKeyboard.instance.addHandler(_onKey);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      ref.read(activityLogProvider.notifier).info(LogCategory.app, 'App started');
    });
  }

  void _maybeRelock() {
    final hiddenAt = _hiddenAt;
    _hiddenAt = null;
    if (hiddenAt == null) return;
    final settings = ref.read(settingsProvider);
    if (!settings.relockOnBackground) return;
    if (DateTime.now().difference(hiddenAt) >= _relockAfter) {
      ref.read(appLockProvider.notifier).lock();
    }
  }

  @override
  void dispose() {
    HardwareKeyboard.instance.removeHandler(_onKey);
    _lifecycle.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final lock = ref.watch(appLockProvider);
    final onboarded = ref.watch(settingsProvider.select((s) => s.onboardingDone));

    final locked = lock.enabled && lock.locked;

    // The lock screen below is part of the first page: when pages are open
    // above it, relocking must cover them too.
    ref.listen(appLockProvider.select((l) => l.enabled && l.locked), (
      previous,
      now,
    ) {
      if (previous == true || !now || !_shellBuilt) return;
      final navigator = Navigator.of(context);
      if (navigator.canPop()) {
        navigator.push(
          MaterialPageRoute<void>(builder: (_) => const _CoveringLock()),
        );
      }
    });

    // SSH settings of one account are never used by another one: its
    // connections and terminals end with it. Watching also keeps them loaded.
    ref.listen(sshAccountProvider.select((a) => a?.id), (previous, next) {
      if (previous == null || previous == next) return;
      ref.read(sshServiceProvider).disconnectAll();
      ref.invalidate(terminalSessionProvider);
    });
    // Encrypted with the PIN and the PIN was not asked yet: ask it.
    ref.listen(sshProfileProvider.select((s) => s.status), (_, status) {
      final lock = ref.read(appLockProvider);
      if (status == SshAccessStatus.locked && lock.enabled && !lock.locked) {
        ref.read(appLockProvider.notifier).lock();
      }
    });

    // Losing the administrator role closes everything administrative. Judged
    // once the server (or the cache) answered, not while reloading.
    ref.listen(sessionProvider, (_, next) {
      if (next.loading) return;
      _syncLockAccount(next);
      final admin = next.session?.isAdmin ?? false;
      final lost = _wasAdmin && !admin;
      _wasAdmin = admin;
      if (!lost) return;
      ref.read(sshServiceProvider).disconnectAll();
      ref.invalidate(terminalSessionProvider);
      Navigator.of(context).popUntil((route) => route.isFirst);
    });

    // The account may have been judged while the app was still locked.
    ref.listen(appLockProvider.select((l) => l.locked), (_, locked) {
      if (!locked) _syncLockAccount(ref.read(sessionProvider));
    });
    ref.listen(appLockProvider.select((l) => l.offerSetup), (_, offer) {
      if (!offer) return;
      WidgetsBinding.instance.addPostFrameCallback((_) => _offerLock());
    });

    // A provisional password closes whatever is open above the first page.
    ref.listen(mustChangePasswordProvider, (_, next) {
      if (next.value == true) {
        Navigator.of(context).popUntil((route) => route.isFirst);
      }
    });

    final Widget child;
    if (locked && !_shellBuilt) {
      // At launch nothing behind the lock is built: no dashboard, no SSH
      // connection before the user unlocks.
      child = const LockScreen(key: ValueKey('lock'));
    } else {
      final state = ref.watch(sessionProvider);
      final session = state.session;
      final Widget content;
      if (session == null) {
        content = state.loading
            ? const Scaffold(body: Center(child: CircularProgressIndicator()))
            : const SignInScreen();
      } else if (ref.watch(mustChangePasswordProvider).value ?? false) {
        content = const ChangePasswordScreen(forced: true);
      } else if (session.isAdmin && !onboarded) {
        content = const OnboardingScreen();
      } else {
        content = HomeShell(key: ValueKey('${session.username}|${session.role}'));
      }
      _shellBuilt = true;
      // Never above the lock, nor before the account is known.
      if (ref.watch(openedFileProvider) != null &&
          !locked &&
          !state.loading &&
          content is! ChangePasswordScreen) {
        WidgetsBinding.instance.addPostFrameCallback((_) => _importOpened());
      }
      // Re-locking later keeps the app state (open folder, terminals) alive
      // but hidden and inert under the lock screen.
      child = Stack(
        key: const ValueKey('home'),
        children: [
          Offstage(
            offstage: locked,
            child: TickerMode(
              enabled: !locked,
              // Without this, a focused terminal would keep receiving the
              // keys typed on the lock screen.
              child: ExcludeFocus(
                excluding: locked,
                child: ExcludeSemantics(excluding: locked, child: content),
              ),
            ),
          ),
          if (locked) const LockScreen(),
        ],
      );
    }
    // Closes idle consoles and SSH connections once nobody is there.
    ref.watch(idleCleanupProvider);
    return Listener(
      behavior: HitTestBehavior.translucent,
      onPointerDown: _touch,
      onPointerMove: _touch,
      onPointerSignal: _touch,
      child: AnimatedSwitcher(
        duration: const Duration(milliseconds: 220),
        child: child,
      ),
    );
  }
}

class _CoveringLock extends ConsumerWidget {
  const _CoveringLock();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    ref.listen(appLockProvider.select((l) => l.enabled && l.locked), (_, locked) {
      final route = ModalRoute.of(context);
      if (!locked && route != null) Navigator.of(context).removeRoute(route);
    });
    return const PopScope(canPop: false, child: LockScreen());
  }
}
