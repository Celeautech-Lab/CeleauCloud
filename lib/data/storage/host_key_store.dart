import 'dart:convert';

import '../models/node.dart';

/// A host key accepted on first connection (trust on first use).
class TrustedHostKey {
  const TrustedHostKey({
    required this.host,
    required this.port,
    required this.type,
    required this.fingerprint,
    required this.firstSeen,
  });

  final String host;
  final int port;
  final String type;

  /// OpenSSH style: `SHA256:base64...`
  final String fingerprint;
  final DateTime firstSeen;

  Map<String, Object?> toJson() => {
    'host': host,
    'port': port,
    'type': type,
    'fingerprint': fingerprint,
    'firstSeen': firstSeen.toIso8601String(),
  };

  static TrustedHostKey? tryParse(String? raw) {
    if (raw == null) return null;
    try {
      final j = jsonDecode(raw) as Map<String, Object?>;
      return TrustedHostKey(
        host: j['host']! as String,
        port: (j['port']! as num).toInt(),
        type: j['type']! as String,
        fingerprint: j['fingerprint']! as String,
        firstSeen:
            DateTime.tryParse(j['firstSeen'] as String? ?? '') ??
            DateTime.now(),
      );
    } catch (_) {
      return null;
    }
  }
}

/// Where the trusted host keys of the account signed in are kept (see
/// `SshVault`).
abstract interface class HostKeyStore {
  TrustedHostKey? get(NodeKind node);
  Future<void> save(NodeKind node, TrustedHostKey key);
  Future<void> forget(NodeKind node);
}
