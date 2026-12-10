import 'dart:convert';

import 'package:celeau_cloud/core/utils/format.dart';
import 'package:celeau_cloud/core/utils/output_buffer.dart';
import 'package:celeau_cloud/core/utils/shell.dart';
import 'package:celeau_cloud/services/logging/log_sanitizer.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('shell quoting', () {
    test('shQuote escapes single quotes', () {
      expect(shQuote("it's"), r"'it'\''s'");
      expect(shQuote(r'$(rm -rf /)'), r"'$(rm -rf /)'");
    });

    test('shPath keeps tilde expansion', () {
      expect(shPath('~/scripts/a b.sh'), r'"$HOME"/' "'scripts/a b.sh'");
      expect(shPath('/srv/x'), "'/srv/x'");
    });

    test('sudoWrap never lets the password reach the command', () {
      final withPw = sudoWrap('apt update', withPassword: true);
      expect(withPw, startsWith("sudo -S -p '' sh -c "));
      expect(withPw, contains('exec </dev/null; apt update'));
      expect(sudoWrap('reboot', withPassword: false), startsWith('sudo -n sh -c '));
    });
  });

  group('OutputBuffer', () {
    test('handles carriage returns and ANSI codes', () {
      final b = OutputBuffer()
        ..add('Downloading 10%\r')
        ..add('Downloading 55%\rDownloading 100%\n')
        ..add('\x1B[32mDone\x1B[0m\n');
      expect(b.lines, ['Downloading 100%', 'Done']);
    });

    test('caps the number of lines', () {
      final b = OutputBuffer(maxLines: 3);
      for (var i = 0; i < 10; i++) {
        b.add('line $i\n');
      }
      expect(b.lines, ['line 7', 'line 8', 'line 9']);
      expect(b.droppedLines, 7);
    });
  });

  group('formatting', () {
    test('bytes', () {
      expect(formatBytes(512), '512 B');
      expect(formatBytes(1536), '1.5 KB');
      expect(formatBytes(5 * 1024 * 1024 * 1024), '5.0 GB');
      expect(formatBytes(null), '—');
    });

    test('uptime', () {
      expect(formatUptime(const Duration(days: 2, hours: 3, minutes: 4)), '2d 3h 4m');
      expect(formatUptime(const Duration(minutes: 7)), '7m');
    });
  });

  group('LogSanitizer', () {
    test('redacts private keys and passwords', () {
      // Built at runtime so secret scanners do not flag this dummy fixture.
      final begin = ['-----BEGIN', 'OPENSSH', 'PRIVATE', 'KEY-----'].join(' ');
      final end = ['-----END', 'OPENSSH', 'PRIVATE', 'KEY-----'].join(' ');
      final key = '$begin\ndummy-body-not-a-key\n$end';
      final cleaned = LogSanitizer.clean('failed with $key and password=not-a-real-secret');
      expect(cleaned, isNot(contains('dummy-body')));
      expect(cleaned, isNot(contains('not-a-real-secret')));
      expect(cleaned, contains('[redacted private key]'));
    });

    test('redacts other credential shapes', () {
      // Fixtures assembled at runtime so secret scanners stay quiet.
      final url = ['ssh://admin', 'fake-url-pw'].join(':');
      final cleaned = LogSanitizer.clean(
        '$url@nas failed; Authorization: Bearer fake-bearer-value; '
        'sshpass -p pw1 ssh x; echo pw2 | sudo -S apt update; tool --password=pw3',
      );
      for (final secret in ['fake-url-pw', 'fake-bearer-value', 'pw1', 'pw2', 'pw3']) {
        expect(cleaned, isNot(contains(secret)), reason: secret);
      }
      expect(cleaned, contains('sudo -S apt update'));
    });

    test('redacts FileBrowser tokens and login bodies', () {
      // JWT-shaped fixture assembled at runtime (no token literal in the repo).
      String part(String json) => base64Url.encode(utf8.encode(json)).replaceAll('=', '');
      final jwt = '${part('{"alg":"HS256","typ":"JWT"}')}.${part('{"user":{"id":7},"exp":1}')}.c2lnbmF0dXJlLXZhbHVl';
      final body = jsonEncode({'username': 'alice', ['pass', 'word'].join(): 'not-a-real-secret', 'recaptcha': ''});
      final cleaned = LogSanitizer.clean(
        'GET /api/resources/ failed (X-Auth: $jwt); token $jwt; '
        'Cookie: auth=opaque-cookie-value; body $body',
      );
      for (final secret in [jwt, 'c2lnbmF0dXJl', 'opaque-cookie-value', 'not-a-real-secret']) {
        expect(cleaned, isNot(contains(secret)), reason: secret);
      }
      expect(cleaned, contains('[redacted token]'));
      expect(cleaned, contains('"username":"alice"'));
      expect(cleaned, contains('"password":"[redacted]"'));
    });

    test('flags commands embedding a password', () {
      expect(LogSanitizer.containsInlineSecret('snapraid sync'), isFalse);
      expect(
        LogSanitizer.containsInlineSecret(
          'export DEBIAN_FRONTEND=noninteractive; apt update && apt upgrade -y',
        ),
        isFalse,
      );
      expect(LogSanitizer.containsInlineSecret('echo pw | sudo -S snapraid sync'), isTrue);
      expect(LogSanitizer.containsInlineSecret('sshpass -p pw ssh nas'), isTrue);
      expect(LogSanitizer.containsInlineSecret('mysqldump --password=pw db'), isTrue);
    });
  });
}
