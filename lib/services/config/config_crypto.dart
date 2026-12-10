/// Passphrase encryption of exported settings: PBKDF2-HMAC-SHA256 then
/// AES-256-GCM. The header is authenticated too.
library;

import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:pointycastle/export.dart';

class ConfigFileException implements Exception {
  const ConfigFileException(this.message);
  final String message;

  @override
  String toString() => message;
}

abstract final class ConfigCrypto {
  static const iterations = 600000;
  static const minIterations = 100000;
  static const maxIterations = 5000000;
  static const minPassphrase = 10;
  static const _format = 'celeaucloud-config';

  static Uint8List _random(int length) {
    final random = Random.secure();
    return Uint8List.fromList(
      List.generate(length, (_) => random.nextInt(256)),
    );
  }

  static Uint8List _key(String passphrase, Uint8List salt, int rounds) {
    final derivator = PBKDF2KeyDerivator(HMac(SHA256Digest(), 64))
      ..init(Pbkdf2Parameters(salt, rounds, 32));
    return derivator.process(Uint8List.fromList(utf8.encode(passphrase)));
  }

  static Uint8List _gcm({
    required bool encrypt,
    required Uint8List key,
    required Uint8List nonce,
    required Uint8List header,
    required Uint8List input,
  }) {
    final cipher = GCMBlockCipher(AESEngine())
      ..init(encrypt, AEADParameters(KeyParameter(key), 128, nonce, header));
    return cipher.process(input);
  }

  static Uint8List _header(int rounds, String salt) =>
      Uint8List.fromList(utf8.encode('$_format|1|$rounds|$salt'));

  /// Slow on purpose: call it outside the UI isolate.
  static String encrypt(
    String plain,
    String passphrase, {
    int rounds = iterations,
  }) {
    if (passphrase.length < minPassphrase) {
      throw const ConfigFileException('The passphrase is too short.');
    }
    final salt = _random(16);
    final nonce = _random(12);
    final saltText = base64.encode(salt);
    final data = _gcm(
      encrypt: true,
      key: _key(passphrase, salt, rounds),
      nonce: nonce,
      header: _header(rounds, saltText),
      input: Uint8List.fromList(utf8.encode(plain)),
    );
    return jsonEncode({
      'format': _format,
      'version': 1,
      'kdf': 'pbkdf2-sha256',
      'cipher': 'aes-256-gcm',
      'iterations': rounds,
      'salt': saltText,
      'nonce': base64.encode(nonce),
      'data': base64.encode(data),
    });
  }

  static String decrypt(String file, String passphrase) {
    final int rounds;
    final String saltText;
    final Uint8List salt, nonce, data;
    try {
      final j = jsonDecode(file) as Map<String, Object?>;
      if (j['format'] != _format || j['version'] != 1) {
        throw const FormatException();
      }
      rounds = j['iterations']! as int;
      saltText = j['salt']! as String;
      salt = base64.decode(saltText);
      nonce = base64.decode(j['nonce']! as String);
      data = base64.decode(j['data']! as String);
    } catch (_) {
      throw const ConfigFileException(
        'This is not a CeleauCloud settings file.',
      );
    }
    if (rounds < minIterations || rounds > maxIterations || nonce.length != 12) {
      throw const ConfigFileException('This file has unsafe parameters.');
    }
    try {
      return utf8.decode(
        _gcm(
          encrypt: false,
          key: _key(passphrase, salt, rounds),
          nonce: nonce,
          header: _header(rounds, saltText),
          input: data,
        ),
      );
    } catch (_) {
      throw const ConfigFileException(
        'Wrong passphrase, or the file was modified.',
      );
    }
  }
}
