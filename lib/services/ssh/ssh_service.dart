import 'dart:async';
import 'dart:convert';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:dartssh2/dartssh2.dart';

import '../../core/constants.dart';
import '../../core/utils/shell.dart';
import '../../data/models/log_entry.dart';
import '../../data/models/node.dart';
import '../../data/storage/host_key_store.dart';
import 'remote_command.dart';
import 'ssh_errors.dart';

typedef ActivitySink =
    void Function(LogLevel level, LogCategory category, String message);

/// Owns one SSH connection per node and shares it between the dashboard, the
/// command runners, the USB import and the terminals (each of them opens its
/// own channel on the same connection). Files of the Cloud tab go through
/// FileBrowser over HTTP instead.
///
/// Connections are opened lazily, reused while alive, and transparently
/// re-opened after a drop (NAS asleep, Tailscale reconnecting...).
class SshService {
  SshService({
    required this.configOf,
    required this.secretsOf,
    required this.hostKeys,
    required this.log,
    this.allowed,
  });

  final NodeConfig Function(NodeKind node) configOf;
  final Future<NodeSecrets> Function(NodeKind node) secretsOf;
  final HostKeyStore hostKeys;
  final ActivitySink log;

  /// SSH is for administrators only: false refuses every connection.
  final bool Function()? allowed;

  final Map<NodeKind, SSHClient> _clients = {};
  final Map<NodeKind, Future<SSHClient>> _pending = {};
  final Map<NodeKind, int> _generation = {};

  /// Whether the last connection attempt failed (used to log state changes
  /// only, so a sleeping NAS polled every 30 s does not flood the log).
  final Map<NodeKind, bool> _lastAttemptFailed = {};

  bool isConnected(NodeKind node) => _clients[node]?.isClosed == false;

  /// An unused connection is closed after this delay: an open SSH session keeps
  /// the NAS from turning itself off.
  static const idleTimeout = Duration(minutes: 2);
  final Map<NodeKind, int> _holds = {};
  final Map<NodeKind, Timer> _idle = {};

  /// Keeps the connection of [node] open until the returned callback is called
  /// (a running command, an open terminal).
  void Function() hold(NodeKind node) {
    _holds[node] = (_holds[node] ?? 0) + 1;
    _idle.remove(node)?.cancel();
    var released = false;
    return () {
      if (released) return;
      released = true;
      _holds[node] = _holds[node]! - 1;
      _armIdle(node);
    };
  }

  void _armIdle(NodeKind node) {
    _idle.remove(node)?.cancel();
    if ((_holds[node] ?? 0) > 0 || !_clients.containsKey(node)) return;
    _idle[node] = Timer(idleTimeout, () => disconnect(node));
  }

  /// Returns a live, authenticated client for [node], connecting if needed.
  Future<SSHClient> client(NodeKind node) {
    if (allowed?.call() == false) {
      return Future.error(
        UnsupportedError(
          'SSH tools require a FileBrowser administrator account.',
        ),
      );
    }
    final existing = _clients[node];
    if (existing != null && !existing.isClosed) return Future.value(existing);
    // Block body on purpose: `() => _pending.remove(node)` would return the
    // pending future itself, and whenComplete would then wait on it forever.
    return _pending[node] ??= _connect(node).whenComplete(() {
      _pending.remove(node);
    });
  }

  Future<SSHClient> _connect(NodeKind node) async {
    final generation = _generation[node] ?? 0;
    final config = configOf(node);
    try {
      if (!config.isConfigured) throw NodeNotConfiguredError(node);
      final secrets = await secretsOf(node);

      List<SSHKeyPair>? identities;
      if (config.authMethod == SshAuthMethod.key) {
        if (!secrets.hasPrivateKey) {
          throw MissingCredentialsError(node, 'private key');
        }
        identities = await parsePrivateKey(
          secrets.privateKey!,
          secrets.passphrase,
        );
      } else if (!secrets.hasPassword) {
        throw MissingCredentialsError(node, 'password');
      }

      final socket = await SSHSocket.connect(
        config.host.trim(),
        config.port,
        timeout: Timeouts.connect,
      );

      HostKeyMismatchError? mismatch;
      final client = SSHClient(
        socket,
        username: config.username.trim(),
        identities: identities,
        onPasswordRequest: config.authMethod == SshAuthMethod.password
            ? () => secrets.password
            : null,
        onVerifyHostKey: (type, fingerprintBytes) async {
          final fingerprint = utf8.decode(fingerprintBytes);
          final known = hostKeys.get(node);
          final sameEndpoint =
              known != null &&
              known.host == config.host.trim() &&
              known.port == config.port;
          if (!sameEndpoint) {
            await hostKeys.save(
              node,
              TrustedHostKey(
                host: config.host.trim(),
                port: config.port,
                type: type,
                fingerprint: fingerprint,
                firstSeen: DateTime.now(),
              ),
            );
            log(
              LogLevel.info,
              LogCategory.security,
              'Trusted host key of the ${node.label}: $type $fingerprint',
            );
            return true;
          }
          if (known.fingerprint == fingerprint) return true;
          mismatch = HostKeyMismatchError(
            node: node,
            expected: known.fingerprint,
            actual: fingerprint,
          );
          return false;
        },
        keepAliveInterval: const Duration(seconds: 20),
      );

      try {
        await client.authenticated.timeout(Timeouts.auth);
      } catch (e) {
        unawaited(client.close());
        if (mismatch != null) throw mismatch!;
        rethrow;
      }

      // The configuration changed (or disconnect() was called) while we were
      // connecting: this client is stale.
      if ((_generation[node] ?? 0) != generation) {
        unawaited(client.close());
        return await _connect(node);
      }

      _clients[node] = client;
      _armIdle(node);
      unawaited(
        client.done.then(
          (_) => _onClosed(node, client),
          onError: (Object _) => _onClosed(node, client),
        ),
      );
      if (_lastAttemptFailed[node] ?? true) {
        log(
          LogLevel.info,
          LogCategory.connection,
          'Connected to the ${node.label} '
          '(${config.username.trim()}@${config.address})',
        );
      }
      _lastAttemptFailed[node] = false;
      return client;
    } catch (e) {
      if (!(_lastAttemptFailed[node] ?? false) || e is HostKeyMismatchError) {
        log(
          LogLevel.error,
          LogCategory.connection,
          'Connection to the ${node.label} failed: ${describeError(e)}',
        );
      }
      _lastAttemptFailed[node] = true;
      rethrow;
    }
  }

  void _onClosed(NodeKind node, SSHClient client) {
    if (identical(_clients[node], client)) _clients.remove(node);
  }

  /// Closes the connection of [node] (after a configuration change...).
  void disconnect(NodeKind node) {
    _idle.remove(node)?.cancel();
    _generation[node] = (_generation[node] ?? 0) + 1;
    final client = _clients.remove(node);
    if (client != null && !client.isClosed) unawaited(client.close());
  }

  /// Closes the connections nothing holds (no running command, no open
  /// console), so an idle app leaves no SSH session on the NAS.
  void closeUnheld() {
    for (final node in NodeKind.values) {
      if ((_holds[node] ?? 0) == 0 && _clients.containsKey(node)) {
        disconnect(node);
      }
    }
  }

  void disconnectAll() {
    for (final node in NodeKind.values) {
      disconnect(node);
    }
  }

  void dispose() => disconnectAll();

  /// Runs [action] with a client; when the connection turns out to be dead
  /// (silently dropped), reconnects once and retries.
  Future<T> _withClient<T>(
    NodeKind node,
    Future<T> Function(SSHClient client) action,
  ) async {
    final first = await client(node);
    try {
      return await action(first);
    } on SSHStateError {
      _forget(node, first);
    } on SSHSocketError {
      _forget(node, first);
    } on SSHChannelOpenError {
      _forget(node, first);
    }
    return action(await client(node));
  }

  void _forget(NodeKind node, SSHClient client) {
    if (identical(_clients[node], client)) {
      _clients.remove(node);
      unawaited(client.close());
    }
  }

  /// Runs [command] and waits for it to finish.
  ///
  /// [stdin] is written to the process before closing its input.
  Future<CommandResult> run(
    NodeKind node,
    String command, {
    String? stdin,
    Duration? timeout = Timeouts.command,
  }) {
    final release = hold(node);
    return _withClient(node, (client) async {
      final session = await client.execute(command);
      if (stdin != null) session.stdin.add(utf8.encode(stdin));
      unawaited(session.stdin.close());

      final out = BytesBuilder(copy: false);
      final err = BytesBuilder(copy: false);
      final done = Future.wait<void>([
        session.stdout.listen(out.add).asFuture<void>(),
        session.stderr.listen(err.add).asFuture<void>(),
        session.done,
      ]);
      try {
        if (timeout == null) {
          await done;
        } else {
          await done.timeout(timeout);
        }
      } on TimeoutException {
        session.close();
        rethrow;
      }
      return CommandResult(
        exitCode: session.exitCode,
        stdout: utf8.decode(out.takeBytes(), allowMalformed: true),
        stderr: utf8.decode(err.takeBytes(), allowMalformed: true),
      );
    }).whenComplete(release);
  }

  /// Like [run] but throws [CommandFailedError] on a non-zero exit code.
  Future<String> runChecked(
    NodeKind node,
    String command, {
    String? stdin,
    Duration? timeout = Timeouts.command,
  }) async {
    final result = await run(node, command, stdin: stdin, timeout: timeout);
    if (!result.ok) throw CommandFailedError(result.exitCode, result.output);
    return result.stdout;
  }

  /// Starts [command] and streams its output.
  Future<LiveCommand> stream(NodeKind node, String command, {String? stdin}) async {
    final release = hold(node);
    try {
      final live = await _withClient(node, (client) async {
        final session = await client.execute(command);
        if (stdin != null) session.stdin.add(utf8.encode(stdin));
        unawaited(session.stdin.close());
        return LiveCommand(session);
      });
      unawaited(live.exitCode.whenComplete(release));
      return live;
    } catch (_) {
      release();
      rethrow;
    }
  }

  // --- Root commands ------------------------------------------------------

  /// Builds the command line and stdin needed to run [command] as root on
  /// [node]: nothing when the SSH user is root, `sudo -S` when a sudo password
  /// is stored, `sudo -n` (NOPASSWD) otherwise.
  Future<({String command, String? stdin})> asRoot(
    NodeKind node,
    String command,
  ) async {
    if (configOf(node).isRoot) {
      return (command: 'sh -c ${shQuote(command)}', stdin: null);
    }
    final secrets = await secretsOf(node);
    if (secrets.hasSudoPassword) {
      return (
        command: sudoWrap(command, withPassword: true),
        stdin: '${secrets.sudoPassword}\n',
      );
    }
    return (command: sudoWrap(command, withPassword: false), stdin: null);
  }

  Future<CommandResult> runAsRoot(
    NodeKind node,
    String command, {
    Duration? timeout = Timeouts.command,
  }) async {
    final root = await asRoot(node, command);
    return run(node, root.command, stdin: root.stdin, timeout: timeout);
  }

  Future<LiveCommand> streamAsRoot(NodeKind node, String command) async {
    final root = await asRoot(node, command);
    return stream(node, root.command, stdin: root.stdin);
  }

  /// Runs [command] as root when [asRoot] is true, as the SSH user otherwise.
  Future<CommandResult> runMaybeRoot(
    NodeKind node,
    String command, {
    required bool asRoot,
    Duration? timeout = Timeouts.command,
  }) => asRoot
      ? runAsRoot(node, command, timeout: timeout)
      : run(node, command, timeout: timeout);

  Future<LiveCommand> streamMaybeRoot(
    NodeKind node,
    String command, {
    required bool asRoot,
  }) => asRoot ? streamAsRoot(node, command) : stream(node, command);
}

/// Decodes a PEM private key. Encrypted keys are decrypted in a background
/// isolate because bcrypt_pbkdf takes a while in pure Dart.
Future<List<SSHKeyPair>> parsePrivateKey(String pem, String? passphrase) async {
  final text = pem.trim();
  final encrypted = SSHKeyPair.isEncryptedPem(text);
  if (!encrypted) return SSHKeyPair.fromPem(text);
  if (passphrase == null || passphrase.isEmpty) {
    throw SSHKeyDecodeError('This private key is encrypted: enter its passphrase.');
  }
  return Isolate.run(() => SSHKeyPair.fromPem(text, passphrase));
}
