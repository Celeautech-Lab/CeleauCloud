import 'dart:convert';
import 'dart:typed_data';

import 'package:dartssh2/dartssh2.dart';
import 'package:pinenacl/ed25519.dart' as ed25519;
import 'package:pointycastle/digests/sha256.dart';

import '../../core/utils/shell.dart';
import 'ssh_service.dart';

/// A freshly generated key pair.
class GeneratedKey {
  const GeneratedKey({required this.privatePem, required this.publicLine});

  /// The private key, in OpenSSH PEM format.
  final String privatePem;

  /// `ssh-ed25519 AAAA... comment`, ready for `authorized_keys`.
  final String publicLine;
}

/// Information about a stored private key, safe to display.
class KeyInfo {
  const KeyInfo({
    required this.type,
    required this.publicLine,
    required this.fingerprint,
  });

  final String type;
  final String publicLine;

  /// `SHA256:...` as printed by `ssh-keygen -lf`.
  final String fingerprint;
}

abstract final class KeyTools {
  /// Generates an Ed25519 key pair with a cryptographically secure RNG.
  static GeneratedKey generateEd25519({required String comment}) {
    final signingKey = ed25519.SigningKey.generate();
    final publicKey = Uint8List.fromList(signingKey.verifyKey.toList());
    // OpenSSH stores the 64-byte form: 32-byte seed followed by the public key.
    final privateKey = Uint8List.fromList(signingKey.toList());
    final pair = OpenSSHEd25519KeyPair(publicKey, privateKey, comment);
    return GeneratedKey(
      privatePem: pair.toPem(),
      publicLine: publicLineOf(pair, comment: comment),
    );
  }

  static String publicLineOf(SSHKeyPair pair, {String? comment}) {
    final blob = pair.toPublicKey().encode();
    final c = (comment ?? pair.comment ?? '').trim();
    return '${pair.type} ${base64.encode(blob)}${c.isEmpty ? '' : ' $c'}';
  }

  static String fingerprintOf(SSHKeyPair pair) {
    final blob = pair.toPublicKey().encode();
    final digest = SHA256Digest().process(blob);
    return 'SHA256:${base64.encode(digest).replaceAll('=', '')}';
  }

  /// Decodes [pem] (with [passphrase] when encrypted) and describes it.
  static Future<KeyInfo> inspect(String pem, String? passphrase) async {
    final pairs = await parsePrivateKey(pem, passphrase);
    if (pairs.isEmpty) {
      throw SSHKeyDecodeError('The file does not contain a private key.');
    }
    final pair = pairs.first;
    return KeyInfo(
      type: pair.type,
      publicLine: publicLineOf(pair),
      fingerprint: fingerprintOf(pair),
    );
  }

  /// Throws [SSHKeyDecodeError] when [pem] is malformed.
  static bool isEncrypted(String pem) => SSHKeyPair.isEncryptedPem(pem.trim());

  static bool looksLikePrivateKey(String text) =>
      text.contains('-----BEGIN') && text.contains('PRIVATE KEY-----');

  /// Shell one-liner that appends [publicLine] to `~/.ssh/authorized_keys`
  /// once, with the permissions sshd expects.
  static String authorizedKeysInstallCommand(String publicLine) {
    final key = shQuote(publicLine.trim());
    return 'umask 077; mkdir -p ~/.ssh && touch ~/.ssh/authorized_keys && '
        'chmod 700 ~/.ssh && chmod 600 ~/.ssh/authorized_keys && '
        '(grep -qxF $key ~/.ssh/authorized_keys || echo $key >> ~/.ssh/authorized_keys)';
  }
}
