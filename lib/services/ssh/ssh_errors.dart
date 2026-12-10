import 'dart:async';
import 'dart:io';

import 'package:dartssh2/dartssh2.dart';
import 'package:flutter/services.dart';

import '../../data/models/node.dart';

class NodeNotConfiguredError implements Exception {
  const NodeNotConfiguredError(this.node);
  final NodeKind node;

  @override
  String toString() =>
      '${node.label} is not configured yet. Open Dashboard > its menu > SSH connection.';
}

class MissingCredentialsError implements Exception {
  const MissingCredentialsError(this.node, this.what);
  final NodeKind node;
  final String what;

  @override
  String toString() => 'No $what stored for the ${node.label}. '
      'Add it in Dashboard > menu of the ${node.label} > SSH connection.';
}

class HostKeyMismatchError implements Exception {
  const HostKeyMismatchError({
    required this.node,
    required this.expected,
    required this.actual,
  });

  final NodeKind node;
  final String expected;
  final String actual;

  @override
  String toString() =>
      'HOST KEY CHANGED for the ${node.label}! Expected $expected but the server '
      'presented $actual. This can mean the device was reinstalled, or that '
      'someone is intercepting the connection. If you trust the change, use '
      '"Forget trusted host key" in Dashboard > menu of the ${node.label} > '
      'SSH connection.';
}

class CommandFailedError implements Exception {
  const CommandFailedError(this.exitCode, this.output);
  final int? exitCode;
  final String output;

  @override
  String toString() {
    final text = output.trim();
    final head = exitCode == null
        ? 'Command failed'
        : 'Command failed (exit code $exitCode)';
    if (text.isEmpty) return head;
    final short = text.length > 600 ? '…${text.substring(text.length - 600)}' : text;
    return '$head: $short';
  }
}

/// Turns any error from the SSH stack into a sentence for the user.
String describeError(Object error) {
  if (error is NodeNotConfiguredError ||
      error is MissingCredentialsError ||
      error is HostKeyMismatchError ||
      error is CommandFailedError) {
    return error.toString();
  }
  if (error is SocketException) {
    final detail = error.osError?.message ?? error.message;
    return 'Cannot reach the host ($detail). Check that Tailscale is connected '
        'and that the device is powered on.';
  }
  if (error is TimeoutException) {
    return 'Connection timed out. The device may be offline, asleep or '
        'unreachable through Tailscale.';
  }
  if (error is SSHAuthFailError) {
    return 'Authentication failed: check the username and the SSH key or '
        'password.';
  }
  if (error is SSHAuthAbortError) {
    return 'The server aborted authentication: ${error.message}';
  }
  if (error is SSHKeyDecryptError) {
    return 'Cannot decrypt the private key: the passphrase is wrong.';
  }
  if (error is SSHKeyDecodeError) {
    return 'Invalid private key: ${error.message}';
  }
  if (error is SSHHostkeyError) {
    return 'Host key verification failed: ${error.message}';
  }
  if (error is SSHDisconnectError) {
    return 'The server closed the connection: ${error.message}';
  }
  if (error is SSHSocketError) {
    return 'Connection error: ${error.error}';
  }
  if (error is SSHChannelOpenError) {
    return 'The server refused to open a channel: ${error.description}';
  }
  if (error is SSHStateError) {
    return 'Connection closed: ${error.message}';
  }
  if (error is PlatformException) {
    return 'Secure storage error: ${error.message ?? error.code}. On Linux, '
        'make sure a Secret Service (GNOME Keyring / KWallet) is running.';
  }
  if (error is FileSystemException) {
    final detail = error.osError?.message ?? error.message;
    return 'File error: $detail${error.path == null ? '' : ' (${error.path})'}';
  }
  if (error is UnsupportedError) {
    return error.message ?? 'Unsupported operation.';
  }
  return error.toString();
}
