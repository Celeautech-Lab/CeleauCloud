import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data/models/node.dart';
import 'ssh_providers.dart';
import 'terminal_provider.dart';

/// Whether somebody is using the app: true after any touch, key or click,
/// false after [PresenceNotifier.idleAfter] without one or as soon as the app
/// goes to the background. The app does not keep the NAS awake for nothing:
/// while this is false, periodic reads stop and idle consoles close.
final presenceProvider = NotifierProvider<PresenceNotifier, bool>(
  PresenceNotifier.new,
);

class PresenceNotifier extends Notifier<bool> {
  static const idleAfter = Duration(minutes: 2);

  DateTime _last = DateTime.now();
  bool _foreground = true;
  Timer? _timer;
  AppLifecycleListener? _lifecycle;

  @override
  bool build() {
    _last = DateTime.now();
    _foreground = true;
    _timer = Timer.periodic(const Duration(seconds: 10), (_) => _check());
    _lifecycle = AppLifecycleListener(
      onHide: () {
        _foreground = false;
        _check();
      },
      onShow: () {
        _foreground = true;
        touch();
      },
    );
    ref.onDispose(() {
      _timer?.cancel();
      _lifecycle?.dispose();
    });
    return true;
  }

  /// A pointer or key event: cheap, called all the time.
  void touch() {
    _last = DateTime.now();
    if (!state && _foreground) state = true;
  }

  void _check() {
    final idle = !_foreground || DateTime.now().difference(_last) >= idleAfter;
    if (idle && state) state = false;
  }
}

/// A console that is not at a prompt: a foreground program runs in some
/// terminal of the node. Exit code 0 = found. Read only.
const foregroundProgramScript =
    r'''ps -eo tty=,stat=,comm= 2>/dev/null | awk '$1 ~ /^pts\// && $2 ~ /\+/ && $3 !~ /^(bash|sh|zsh|fish|dash|ash|login|su|sudo|ps|awk)$/ {f=1} END {exit f ? 0 : 1}' ''';

/// When nobody is using the app any more: close the consoles that sit idle at
/// a prompt and every SSH connection nothing holds, so the app does not keep
/// the NAS awake. A console that runs a program, and any running command,
/// stay open (closing them would stop the work).
final idleCleanupProvider = Provider<void>((ref) {
  var running = false;
  Future<void> cleanup() async {
    if (running) return;
    running = true;
    try {
      final ssh = ref.read(sshServiceProvider);
      for (final node in NodeKind.values) {
        // ignore: deprecated_member_use
        if (!ref.exists(terminalSessionProvider(node))) continue;
        final session = ref.read(terminalSessionProvider(node));
        if (!session.isConnected ||
            session.quietFor < PresenceNotifier.idleAfter) {
          continue;
        }
        try {
          final result = await ssh.run(
            node,
            foregroundProgramScript,
            timeout: const Duration(seconds: 15),
          );
          // Only "nothing runs" (1) allows closing: any doubt keeps it open.
          if (result.exitCode != 1) continue;
        } catch (_) {
          continue;
        }
        if (ref.read(presenceProvider)) return;
        if (session.isConnected && session.quietFor >= PresenceNotifier.idleAfter) {
          session.disconnect(
            message: '[Closed: nobody was using the app. Press Reconnect.]',
          );
        }
      }
      if (!ref.read(presenceProvider)) ssh.closeUnheld();
    } finally {
      running = false;
    }
  }

  // While nobody is there, look again every minute: a console that was busy
  // a moment ago may have come back to its prompt.
  Timer? again;
  ref.onDispose(() => again?.cancel());
  ref.listen(presenceProvider, (previous, present) {
    again?.cancel();
    again = null;
    if (present) return;
    unawaited(cleanup());
    again = Timer.periodic(
      const Duration(minutes: 1),
      (_) => unawaited(cleanup()),
    );
  });
});
