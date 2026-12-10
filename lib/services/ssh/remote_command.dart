import 'dart:async';
import 'dart:convert';

import 'package:dartssh2/dartssh2.dart';

/// Result of a command that ran to completion.
class CommandResult {
  const CommandResult({
    required this.exitCode,
    required this.stdout,
    required this.stderr,
  });

  final int? exitCode;
  final String stdout;
  final String stderr;

  bool get ok => exitCode == 0;

  /// stdout followed by stderr, trimmed.
  String get output {
    final parts = [stdout.trim(), stderr.trim()].where((s) => s.isNotEmpty);
    return parts.join('\n');
  }
}

/// A command whose output is consumed while it runs (updates, syncs...).
class LiveCommand {
  LiveCommand(this._session) {
    var openStreams = 2;
    void onDone() {
      openStreams--;
      if (openStreams == 0 && !_output.isClosed) _output.close();
    }

    _subscriptions = [
      const Utf8Decoder(allowMalformed: true)
          .bind(_session.stdout)
          .listen(_output.add, onError: _output.addError, onDone: onDone),
      const Utf8Decoder(allowMalformed: true)
          .bind(_session.stderr)
          .listen(_output.add, onError: _output.addError, onDone: onDone),
    ];
    exitCode = _session.done.then(
      (_) => _session.exitCode,
      onError: (Object _) => _session.exitCode,
    );
  }

  final SSHSession _session;
  final StreamController<String> _output = StreamController<String>();
  late final List<StreamSubscription<String>> _subscriptions;

  /// stdout and stderr, decoded as UTF-8, in arrival order.
  Stream<String> get output => _output.stream;

  /// Completes when the remote process exits (null when it was killed or the
  /// connection dropped).
  late final Future<int?> exitCode;

  bool _cancelled = false;
  bool get cancelled => _cancelled;

  /// Asks the server to stop the process, then closes the channel.
  Future<void> cancel() async {
    if (_cancelled) return;
    _cancelled = true;
    try {
      _session.kill(SSHSignal.TERM);
    } catch (_) {
      // Signals are optional in the SSH protocol; closing is enough.
    }
    _session.close();
    for (final s in _subscriptions) {
      await s.cancel();
    }
    if (!_output.isClosed) await _output.close();
  }
}
