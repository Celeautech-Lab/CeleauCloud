/// Last line of defence keeping secrets out of the activity log (and out of
/// exported `.log` files).
///
/// Callers never pass secrets on purpose; this redacts anything that slips
/// through: a private key pasted in an error message, `password=...`,
/// credentials in a URL, a bearer token, a FileBrowser JWT or `X-Auth`
/// header, a JSON login body, a password piped into sudo...
abstract final class LogSanitizer {
  static final _pem = RegExp(
    r'-----BEGIN [A-Z0-9 ]*PRIVATE KEY-----[\s\S]*?(?:-----END [A-Z0-9 ]*PRIVATE KEY-----|$)',
  );

  /// `password=x`, `passphrase: x`, `token=x`, `pin=x`, `--password=x`...
  static final _assignment = RegExp(
    r'\b((?:pass(?:word|phrase|wd)?|pwd|secret|token|api[_-]?key|pin)\s*[:=]\s*)(\S+)',
    caseSensitive: false,
  );

  /// Credentials embedded in a URL: `scheme://user:{secret}@host`
  static final _urlCredentials = RegExp(r'(\b[a-z][a-z0-9+.-]*://[^\s/:@]+:)[^\s@/]+@', caseSensitive: false);

  /// `Authorization: Bearer x`, `Bearer x`
  static final _bearer = RegExp(r'\b(Bearer|Basic)\s+[A-Za-z0-9._~+/=-]{6,}', caseSensitive: false);

  /// JSON Web Tokens (FileBrowser sessions): `eyJhbGci...`.
  static final _jwt = RegExp(r'\beyJ[A-Za-z0-9_-]{4,}\.[A-Za-z0-9_-]{4,}\.[A-Za-z0-9_-]*');

  /// `X-Auth: <token>` header or `auth=<token>` cookie of FileBrowser.
  static final _authHeader = RegExp(
    r'\b(X-Auth\s*[:=]\s*|auth=)[^\s;,]+',
    caseSensitive: false,
  );

  /// `"password":"x"` in a JSON body (FileBrowser login).
  static final _jsonSecret = RegExp(
    r'("(?:pass(?:word|phrase|wd)?|pwd|secret|token|recaptcha)"\s*:\s*)"(?:[^"\\]|\\.)*"',
    caseSensitive: false,
  );

  /// `sshpass -p secret`
  static final _sshpass = RegExp(r'\b(sshpass\s+-p)\s*\S+');

  /// `echo secret | sudo -S ...`, `printf 'secret\n' | sudo -S ...`
  static final _pipedSudo = RegExp(
    r'\b(echo|printf)\s+.+?\|\s*(sudo\b)',
    caseSensitive: false,
  );

  static const maxLength = 2000;

  static String clean(String input) {
    var s = input.replaceAll(_pem, '[redacted private key]');
    s = s.replaceAllMapped(_urlCredentials, (m) => '${m[1]}[redacted]@');
    s = s.replaceAllMapped(_bearer, (m) => '${m[1]} [redacted]');
    s = s.replaceAll(_jwt, '[redacted token]');
    s = s.replaceAllMapped(_authHeader, (m) => '${m[1]}[redacted]');
    s = s.replaceAllMapped(_jsonSecret, (m) => '${m[1]}"[redacted]"');
    s = s.replaceAllMapped(_sshpass, (m) => '${m[1]} [redacted]');
    s = s.replaceAllMapped(_pipedSudo, (m) => '${m[1]} [redacted] | ${m[2]}');
    s = s.replaceAllMapped(_assignment, (m) => '${m[1]}[redacted]');
    s = s.replaceAll(RegExp(r'\s+'), ' ').trim();
    if (s.length > maxLength) s = '${s.substring(0, maxLength)}…';
    return s;
  }

  static final _inlineSecret = RegExp(
    r'(echo|printf)\s+\S.*\|\s*sudo\b.*\s-S\b|\bsshpass\b|--password[= ]|\b(pass(word|phrase)?|pwd)\s*=',
    caseSensitive: false,
  );

  /// True when a user-configured command seems to embed a password (such a
  /// command would be stored in plain preferences).
  static bool containsInlineSecret(String command) =>
      _inlineSecret.hasMatch(command);
}
