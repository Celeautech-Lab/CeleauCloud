import 'dart:async';
import 'dart:convert';

import 'package:dartssh2/dartssh2.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:xterm/xterm.dart';

import '../data/models/log_entry.dart';
import '../data/models/node.dart';
import '../services/ssh/ssh_errors.dart';
import '../services/ssh/ssh_service.dart';
import 'log_provider.dart';
import 'ssh_providers.dart';

enum TerminalStatus { idle, connecting, connected, closed, failed }

/// The part of a remote shell the terminal uses.
abstract interface class TerminalShell {
  Stream<Uint8List> get stdout;
  Stream<Uint8List> get stderr;

  /// Completes when the shell is over, whoever ended it.
  Future<void> get done;
  void write(Uint8List data);
  void resize(int width, int height, int pixelWidth, int pixelHeight);

  /// Ends the shell now, without waiting for the server.
  void close();
}

class _SshShell implements TerminalShell {
  _SshShell(this._session);

  final SSHSession _session;

  @override
  Stream<Uint8List> get stdout => _session.stdout;
  @override
  Stream<Uint8List> get stderr => _session.stderr;
  @override
  Future<void> get done => _session.done;
  @override
  void write(Uint8List data) => _session.write(data);
  @override
  void resize(int width, int height, int pixelWidth, int pixelHeight) =>
      _session.resizeTerminal(width, height, pixelWidth, pixelHeight);

  // `SSHSession.close()` only sends end-of-file and waits for the server to
  // close; a shell with a terminal never does, so the channel is destroyed.
  @override
  void close() => _session.channel.destroy();
}

typedef ShellOpener = Future<TerminalShell> Function(int width, int height);

ShellOpener sshShellOpener(SshService ssh, NodeKind node) =>
    (width, height) async {
      final client = await ssh.client(node);
      return _SshShell(
        await client.shell(pty: SSHPtyConfig(width: width, height: height)),
      );
    };

TerminalTargetPlatform _platform() => switch (defaultTargetPlatform) {
  TargetPlatform.android => TerminalTargetPlatform.android,
  TargetPlatform.iOS => TerminalTargetPlatform.ios,
  TargetPlatform.macOS => TerminalTargetPlatform.macos,
  TargetPlatform.windows => TerminalTargetPlatform.windows,
  TargetPlatform.linux => TerminalTargetPlatform.linux,
  TargetPlatform.fuchsia => TerminalTargetPlatform.fuchsia,
};

/// An interactive shell on a node. It lives as long as the app, so switching
/// tabs or pages never kills a running session.
class TerminalSession extends ChangeNotifier {
  TerminalSession({
    required this.node,
    required this.open,
    required this.log,
    this.hold,
  }) {
    terminal = Terminal(
      maxLines: 10000,
      platform: _platform(),
      onOutput: _onOutput,
      onResize: (width, height, pixelWidth, pixelHeight) {
        if (width > 0 && height > 0) {
          _shell?.resize(width, height, pixelWidth, pixelHeight);
        }
      },
    );
  }

  final NodeKind node;
  final ShellOpener open;
  final ActivitySink log;

  /// Keeps the shared SSH connection open while the shell runs.
  final void Function() Function()? hold;
  late final Terminal terminal;

  /// The last key typed or byte received: a console that keeps quiet can be
  /// closed when nobody is there.
  DateTime _lastActivity = DateTime.now();
  Duration get quietFor => DateTime.now().difference(_lastActivity);

  TerminalStatus _status = TerminalStatus.idle;
  TerminalStatus get status => _status;

  String? _error;
  String? get error => _error;

  TerminalShell? _shell;
  void Function()? _release;
  final List<StreamSubscription<String>> _subscriptions = [];

  /// Changes whenever a connection attempt becomes obsolete.
  int _generation = 0;
  bool _disposed = false;

  bool get isConnected => _status == TerminalStatus.connected;

  Future<void> connect() async {
    if (_disposed || _status == TerminalStatus.connecting || isConnected) {
      return;
    }
    final generation = ++_generation;
    _cancelOutput();
    _setStatus(TerminalStatus.connecting);
    terminal.write('\x1b[2mConnecting to the ${node.label}…\x1b[0m\r\n');
    final release = hold?.call();
    try {
      final shell = await open(terminal.viewWidth, terminal.viewHeight);
      if (_disposed || generation != _generation) {
        shell.close();
        release?.call();
        return;
      }
      _shell = shell;
      _release = release;
      for (final stream in [shell.stdout, shell.stderr]) {
        _subscriptions.add(
          const Utf8Decoder(allowMalformed: true)
              .bind(stream)
              .listen((text) {
                _lastActivity = DateTime.now();
                terminal.write(text);
              }, onError: (Object _) {}),
        );
      }
      unawaited(
        shell.done.then(
          (_) => _onClosed(shell),
          onError: (Object _) => _onClosed(shell),
        ),
      );
      // The view may have been resized while connecting.
      shell.resize(terminal.viewWidth, terminal.viewHeight, 0, 0);
      _error = null;
      _setStatus(TerminalStatus.connected);
      log(LogLevel.info, LogCategory.terminal, 'Terminal opened on the ${node.label}');
    } catch (e) {
      release?.call();
      if (_disposed || generation != _generation) return;
      _error = describeError(e);
      terminal.write('\r\n\x1b[1m$_error\x1b[0m\r\n');
      _setStatus(TerminalStatus.failed);
    }
  }

  void _onOutput(String data) {
    if (!isConnected) return;
    _lastActivity = DateTime.now();
    _shell?.write(Uint8List.fromList(utf8.encode(data)));
  }

  /// The shell ended by itself ("exit", dropped connection).
  void _onClosed(TerminalShell shell) {
    if (_disposed || !identical(shell, _shell)) return;
    _finish('[Session closed]');
  }

  void _finish(String message) {
    _lastActivity = DateTime.now();
    _shell = null;
    _release?.call();
    _release = null;
    terminal.write('\r\n\x1b[2m$message\x1b[0m\r\n');
    log(LogLevel.info, LogCategory.terminal, 'Terminal closed on the ${node.label}');
    _setStatus(TerminalStatus.closed);
  }

  /// Ends the shell at once, also while it is still being opened. [message]
  /// is what the screen then says.
  void disconnect({String message = '[Disconnected]'}) {
    _generation++;
    final shell = _shell;
    if (shell == null) {
      if (_status == TerminalStatus.connecting) {
        _setStatus(TerminalStatus.closed);
      }
      return;
    }
    _cancelOutput();
    _finish(message);
    shell.close();
  }

  Future<void> reconnect() async {
    disconnect();
    await connect();
  }

  /// Empties the screen and the scrollback, locally.
  void clear() => terminal.write('\x1b[H\x1b[2J\x1b[3J');

  void _cancelOutput() {
    for (final s in _subscriptions) {
      unawaited(s.cancel());
    }
    _subscriptions.clear();
  }

  void _setStatus(TerminalStatus s) {
    _status = s;
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _generation++;
    _cancelOutput();
    _shell?.close();
    _shell = null;
    _release?.call();
    _release = null;
    super.dispose();
  }
}

final terminalSessionProvider = Provider.family<TerminalSession, NodeKind>((
  ref,
  node,
) {
  final ssh = ref.read(sshServiceProvider);
  final session = TerminalSession(
    node: node,
    open: sshShellOpener(ssh, node),
    hold: () => ssh.hold(node),
    log: ref.read(activitySinkProvider),
  );
  ref.onDispose(session.dispose);
  return session;
});
