import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import '../cloud/cloud_backend.dart';

export '../cloud/cloud_errors.dart';

/// Username and password used to obtain a JWT. Kept in secure storage,
/// loaded on demand, never logged.
class FbCredentials {
  const FbCredentials(this.username, this.password);

  final String username;
  final String password;

  @override
  String toString() => 'FbCredentials(<redacted>)';
}

typedef FileBrowserException = CloudException;
typedef FileBrowserAuthException = CloudAuthException;

typedef FbLog = void Function(bool isError, String message);

/// HTTP client for the FileBrowser REST API (filebrowser/filebrowser v2).
///
/// * Authentication: `POST /api/login` returns a JWT sent in the `X-Auth`
///   header of every request. The token lives in memory only. It is renewed
///   (`POST /api/renew`) when the server sets `X-Renew-Token` or shortly
///   before it expires, and a new login is made transparently after a 401.
/// * Only `dart:io` is used (no Flutter import), so this class is unit
///   tested against a real FileBrowser server.
class FileBrowserClient implements CloudBackend {
  FileBrowserClient({
    required Uri baseUrl,
    required this.credentials,
    this.log,
    HttpClient? httpClient,
    this.stallTimeout = const Duration(seconds: 60),
  }) : baseUrl = normalizeBaseUrl(baseUrl),
       _http = httpClient ?? HttpClient() {
    _http
      ..connectionTimeout = const Duration(seconds: 10)
      ..idleTimeout = const Duration(seconds: 20)
      ..maxConnectionsPerHost = 8
      ..userAgent = 'CeleauCloud';
  }

  @override
  final Uri baseUrl;

  /// An upload with no byte moving for this long is abandoned (typically the
  /// server powered off in the middle).
  final Duration stallTimeout;

  /// Server clock minus device clock, from the `Date` header.
  Duration? _clockSkew;
  int? _userId;
  final Future<FbCredentials?> Function() credentials;
  final FbLog? log;
  final HttpClient _http;

  String? _token;
  DateTime? _expiresAt;
  DateTime? _issuedAt;
  Future<String>? _signingIn;
  Future<void>? _renewing;
  bool? _lastSignInOk;
  bool _closed = false;

  static const _requestTimeout = Duration(seconds: 30);

  bool get isSignedIn => _token != null;

  // --- URL helpers ------------------------------------------------------------

  static Uri normalizeBaseUrl(Uri url) {
    final segments = url.pathSegments.where((s) => s.isNotEmpty).toList();
    return Uri(
      scheme: url.scheme.toLowerCase(),
      userInfo: '',
      host: url.host,
      port: url.hasPort ? url.port : null,
      pathSegments: segments,
    );
  }

  /// Returns an error message, or null when [text] is a usable server URL.
  static String? validateUrl(String text) {
    final value = text.trim();
    if (value.isEmpty) return 'Required';
    final uri = Uri.tryParse(value);
    if (uri == null || !(uri.scheme == 'http' || uri.scheme == 'https')) {
      return 'Use a full URL such as http://100.x.y.z:8080 or https://nas.your-tailnet.ts.net';
    }
    if (uri.host.isEmpty) return 'The URL has no host';
    if (uri.userInfo.isNotEmpty) {
      return 'Do not put credentials in the URL: use the username and password fields';
    }
    return null;
  }

  /// True for hosts reached through Tailscale (traffic encrypted by WireGuard)
  /// or the local machine.
  static bool isPrivateTransport(String host) {
    final h = host.toLowerCase();
    if (h == 'localhost' || h.startsWith('127.') || h == '::1') return true;
    if (h.endsWith('.ts.net')) return true;
    if (h.startsWith('fd7a:115c:a1e0:')) return true;
    final parts = h.split('.');
    if (parts.length == 4 && parts.every((p) => int.tryParse(p) != null)) {
      final a = int.parse(parts[0]);
      final b = int.parse(parts[1]);
      return a == 100 && b >= 64 && b <= 127; // 100.64.0.0/10 (Tailscale CGNAT)
    }
    return false;
  }

  /// True when the password would travel unencrypted on the network.
  bool get isInsecureTransport =>
      baseUrl.scheme == 'http' && !isPrivateTransport(baseUrl.host);

  Uri _uri(
    String api, {
    String path = '/',
    bool trailingSlash = false,
    String? rawQuery,
  }) {
    final segments = <String>[
      ...baseUrl.pathSegments,
      'api',
      ...api.split('/').where((s) => s.isNotEmpty),
      ...normalizeFbPath(path).split('/').where((s) => s.isNotEmpty),
      if (trailingSlash) '',
    ];
    return baseUrl.replace(pathSegments: segments, query: rawQuery);
  }

  static String _q(String value) => Uri.encodeQueryComponent(value);

  /// FileBrowser decodes `destination` twice (`Query().Get` then
  /// `url.QueryUnescape`), exactly like its web UI encodes it.
  static String _destination(String path) => Uri.encodeComponent(
    normalizeFbPath(path).split('/').map(Uri.encodeComponent).join('/'),
  );

  // --- Authentication ------------------------------------------------------------

  @override
  Future<String> signIn() =>
      _signingIn ??= _doSignIn().whenComplete(() => _signingIn = null);

  Future<String> _doSignIn() async {
    final creds = await credentials();
    if (creds == null || creds.username.isEmpty) {
      throw const FileBrowserAuthException(
        'No FileBrowser username / password stored. Add them in Settings > Connections > FileBrowser.',
      );
    }
    final res = await _guard(() async {
      final req = await _open('POST', _uri('login'));
      req.headers.contentType = ContentType.json;
      req.write(
        jsonEncode({
          'username': creds.username,
          'password': creds.password,
          'recaptcha': '',
        }),
      );
      return req.close().timeout(_requestTimeout);
    });
    final body = (await _readText(res, maxBytes: 64 * 1024)).trim();
    if (res.statusCode == 200 && '.'.allMatches(body).length == 2) {
      _setToken(body);
      if (_lastSignInOk != true) {
        log?.call(false, 'Signed in to FileBrowser at ${baseUrl.host} as ${creds.username}');
      }
      _lastSignInOk = true;
      return body;
    }
    _token = null;
    final error = (res.statusCode == 403 || res.statusCode == 401)
        ? FileBrowserAuthException(
            'FileBrowser rejected the username or password.',
            statusCode: res.statusCode,
          )
        : _statusError(res.statusCode, body);
    if (_lastSignInOk != false) {
      log?.call(true, 'FileBrowser sign-in failed: ${error.message}');
    }
    _lastSignInOk = false;
    throw error;
  }

  void _setToken(String token) {
    _token = token;
    _userId = jwtUserId(token) ?? _userId;
    _issuedAt = DateTime.now().toUtc();
    _expiresAt = jwtExpiry(token);
  }

  Duration get _lifetime {
    final issued = _issuedAt;
    final expires = _expiresAt;
    if (issued == null || expires == null) return const Duration(hours: 2);
    final d = expires.difference(issued);
    return d.isNegative ? Duration.zero : d;
  }

  static Duration _min(Duration a, Duration b) => a < b ? a : b;

  /// Reads the `exp` claim of a JWT (no signature check: the server does it).
  static DateTime? jwtExpiry(String token) {
    try {
      final parts = token.split('.');
      if (parts.length != 3) return null;
      final payload = utf8.decode(base64Url.decode(base64Url.normalize(parts[1])));
      final exp = (jsonDecode(payload) as Map<String, Object?>)['exp'];
      return exp is num
          ? DateTime.fromMillisecondsSinceEpoch(exp.toInt() * 1000, isUtc: true)
          : null;
    } catch (_) {
      return null;
    }
  }

  static int? jwtUserId(String token) {
    try {
      final payload = utf8.decode(
        base64Url.decode(base64Url.normalize(token.split('.')[1])),
      );
      final user = (jsonDecode(payload) as Map<String, Object?>)['user'];
      final id = user is Map ? user['id'] : null;
      return id is num ? id.toInt() : null;
    } catch (_) {
      return null;
    }
  }

  /// Current token, renewed first when it expires within [margin] (or a
  /// third of its lifetime for servers configured with very short sessions).
  Future<String> _validToken() async {
    final token = _token;
    final expires = _expiresAt;
    if (token == null) return signIn();
    final now = DateTime.now().toUtc();
    final margin = _min(const Duration(minutes: 2), _lifetime ~/ 3);
    if (expires == null || expires.isAfter(now.add(margin))) return token;
    if (expires.isAfter(now)) {
      await renew();
      final renewed = _token;
      if (renewed != null) return renewed;
    }
    return signIn();
  }

  /// Exchanges the current token for a fresh one (`POST /api/renew`).
  Future<void> renew() => _renewing ??= _doRenew().whenComplete(() => _renewing = null);

  Future<void> _doRenew() async {
    final token = _token;
    if (token == null) return;
    try {
      final res = await _guard(() async {
        final req = await _open('POST', _uri('renew'));
        req.headers.set('X-Auth', token);
        return req.close().timeout(_requestTimeout);
      });
      final body = (await _readText(res, maxBytes: 64 * 1024)).trim();
      if (res.statusCode == 200 && '.'.allMatches(body).length == 2) {
        _setToken(body);
      } else {
        _token = null;
      }
    } catch (_) {
      // A failed renewal is not fatal: the next request signs in again.
    }
  }

  void signOut() {
    _token = null;
    _expiresAt = null;
  }

  // --- Requests ---------------------------------------------------------------------

  Future<HttpClientRequest> _open(String method, Uri uri) {
    if (_closed) throw StateError('FileBrowser client closed');
    return _http.openUrl(method, uri);
  }

  /// Translates network failures into readable messages.
  Future<T> _guard<T>(Future<T> Function() action) async {
    try {
      return await action();
    } on FileBrowserException {
      rethrow;
    } on HandshakeException catch (e) {
      throw FileBrowserException(
        'TLS error with ${baseUrl.host}: the certificate is not trusted (${e.message}).',
      );
    } on SocketException catch (e) {
      final detail = e.osError?.message ?? e.message;
      throw CloudUnreachableException(
        'Cannot reach FileBrowser at ${baseUrl.host} ($detail). Check that '
        'Tailscale is connected, the NAS is awake and the URL is right.',
      );
    } on TimeoutException {
      throw CloudUnreachableException('FileBrowser at ${baseUrl.host} did not answer in time.');
    } on HttpException catch (e) {
      throw CloudUnreachableException('Connection to FileBrowser lost: ${e.message}');
    }
  }

  /// Sends an authenticated request; after a 401 signs in again and retries
  /// once.
  Future<HttpClientResponse> _send(
    String method,
    Uri uri, {
    Map<String, String> headers = const {},
    Duration timeout = _requestTimeout,
    List<int>? body,
  }) async {
    for (var attempt = 0; ; attempt++) {
      final token = await _validToken();
      final res = await _guard(() async {
        final req = await _open(method, uri);
        // The session token must never follow a redirect elsewhere.
        req.followRedirects = false;
        req.headers.set('X-Auth', token);
        headers.forEach(req.headers.set);
        if (body != null) {
          req.contentLength = body.length;
          req.add(body);
        }
        return req.close().timeout(timeout);
      });
      _readClock(res);
      _maybeRenew(res);
      if (res.statusCode == 401) {
        await res.drain<void>();
        _token = null;
        if (attempt == 0) continue;
        throw const FileBrowserAuthException(
          'The FileBrowser session expired and signing in again failed.',
          statusCode: 401,
        );
      }
      return res;
    }
  }

  /// FileBrowser flags every response once the token has less than an hour
  /// left; renew at most once per few minutes rather than on each request.
  void _maybeRenew(HttpClientResponse res) {
    if (res.headers.value('x-renew-token') != 'true') return;
    final issued = _issuedAt;
    if (issued == null) return;
    final age = DateTime.now().toUtc().difference(issued);
    if (age >= _min(const Duration(minutes: 5), _lifetime ~/ 2)) unawaited(renew());
  }

  void _readClock(HttpClientResponse res) {
    final value = res.headers.value(HttpHeaders.dateHeader);
    if (value == null) return;
    try {
      _clockSkew = HttpDate.parse(value).difference(DateTime.now().toUtc());
    } catch (_) {}
  }

  Future<void> _expectOk(HttpClientResponse res) async {
    if (res.statusCode >= 200 && res.statusCode < 300) return;
    final body = await _readText(res, maxBytes: 4096);
    throw _statusError(res.statusCode, body);
  }

  static FileBrowserException _statusError(int code, String body) {
    final detail = body.trim().split('\n').first;
    final suffix = detail.isEmpty || detail.length > 200 ? '' : ': $detail';
    final message = switch (code) {
      400 => 'FileBrowser rejected the request$suffix',
      403 => 'Permission denied by FileBrowser (check this user\'s permissions and rules).',
      404 => 'Not found on the server (it may have been moved or deleted).',
      409 => 'An item with this name already exists there.',
      413 => 'The file is too large for the server.',
      >= 500 => 'FileBrowser server error ($code)$suffix',
      _ => 'Unexpected answer from FileBrowser ($code)$suffix',
    };
    return FileBrowserException(message, statusCode: code);
  }

  static Future<String> _readText(HttpClientResponse res, {required int maxBytes}) async {
    final bytes = await _readLimited(res, maxBytes, throwIfLarger: false);
    return utf8.decode(bytes, allowMalformed: true);
  }

  static Future<Uint8List> _readLimited(
    HttpClientResponse res,
    int maxBytes, {
    bool throwIfLarger = true,
  }) async {
    final builder = BytesBuilder(copy: false);
    final completer = Completer<Uint8List>();
    late final StreamSubscription<List<int>> sub;
    sub = res.listen(
      (chunk) {
        final room = maxBytes - builder.length;
        if (chunk.length > room) {
          builder.add(chunk.sublist(0, room < 0 ? 0 : room));
          unawaited(sub.cancel());
          if (throwIfLarger) {
            completer.completeError(
              const FileBrowserException('The file is too large to preview.'),
            );
          } else {
            completer.complete(builder.takeBytes());
          }
          return;
        }
        builder.add(chunk);
      },
      onError: (Object e, StackTrace st) {
        if (!completer.isCompleted) completer.completeError(e, st);
      },
      onDone: () {
        if (!completer.isCompleted) completer.complete(builder.takeBytes());
      },
      cancelOnError: true,
    );
    return completer.future;
  }

  Future<Object?> _readJson(HttpClientResponse res) async {
    final text = await _readText(res, maxBytes: 64 << 20);
    try {
      return jsonDecode(text);
    } on FormatException {
      throw const FileBrowserException(
        'The server did not answer like FileBrowser (is the URL right?).',
      );
    }
  }

  // --- API ------------------------------------------------------------------------------

  /// Checks URL and credentials: signs in and lists the root folder.
  @override
  Future<FbListing> testConnection() async {
    signOut();
    await signIn();
    return list('/');
  }

  /// `GET /api/resources/<path>/`
  @override
  Future<FbListing> list(String path) async {
    final normalized = normalizeFbPath(path);
    // `/api/resources/recursive/...` is a route of its own, which hides a root
    // folder literally named "recursive".
    if (normalized == '/recursive' || normalized.startsWith('/recursive/')) {
      final all = await listRecursive(normalized);
      return FbListing(
        folder: FbItem(path: normalized, name: fbPath.basename(normalized), isDir: true),
        items: all.where((i) => fbPath.dirname(i.path) == normalized).toList(),
      );
    }
    final res = await _send('GET', _uri('resources', path: path, trailingSlash: true));
    await _expectOk(res);
    final json = await _readJson(res);
    if (json is! Map<String, Object?>) {
      throw const FileBrowserException('Unexpected listing format from FileBrowser.');
    }
    return FbListing.fromJson(json);
  }

  /// Metadata of one file or folder.
  @override
  Future<FbItem> stat(String path) async {
    final res = await _send('GET', _uri('resources', path: path));
    await _expectOk(res);
    final json = await _readJson(res);
    if (json is! Map<String, Object?>) {
      throw const FileBrowserException('Unexpected answer from FileBrowser.');
    }
    return FbItem.fromJson(json);
  }

  @override
  Future<String?> sha256(String path) async {
    final res = await _send(
      'GET',
      _uri('resources', path: path, rawQuery: 'checksum=sha256'),
      timeout: const Duration(minutes: 5),
    );
    await _expectOk(res);
    final json = await _readJson(res);
    final sums = json is Map<String, Object?> ? json['checksums'] : null;
    return sums is Map ? sums['sha256'] as String? : null;
  }

  @override
  Future<bool> exists(String path) async {
    try {
      await stat(path);
      return true;
    } on FileBrowserException catch (e) {
      if (e.statusCode == 404) return false;
      rethrow;
    }
  }

  /// Streams search results (`GET /api/search/<scope>?query=`) as the server
  /// finds them. Cancel the subscription to stop the search.
  @override
  Stream<FbItem> search(String scope, String query) async* {
    final normalized = normalizeFbPath(scope);
    final res = await _send(
      'GET',
      _uri('search', path: normalized, trailingSlash: true, rawQuery: 'query=${_q(query)}'),
      timeout: const Duration(minutes: 2),
    );
    await _expectOk(res);
    final lines = res.transform(const Utf8Decoder(allowMalformed: true)).transform(const LineSplitter());
    await for (final line in lines) {
      if (line.trim().isEmpty) continue; // heartbeat
      try {
        final hit = FbItem.fromSearchHit(normalized, jsonDecode(line) as Map<String, Object?>);
        if (hit != null) yield hit;
      } catch (_) {
        // Ignore a malformed line rather than stopping the search.
      }
    }
  }

  /// `POST /api/resources/<path>/` (creates parents too).
  @override
  Future<void> createFolder(String path) async {
    final res = await _send('POST', _uri('resources', path: path, trailingSlash: true));
    await _expectOk(res);
    await res.drain<void>();
  }

  Future<void> _patch(String from, String action, String to, {bool autoRename = false}) async {
    final query = [
      'action=$action',
      'destination=${_destination(to)}',
      'override=false',
      'rename=$autoRename',
    ].join('&');
    final res = await _send(
      'PATCH',
      _uri('resources', path: from, rawQuery: query),
      timeout: const Duration(minutes: 30),
    );
    await _expectOk(res);
    await res.drain<void>();
  }

  /// Renames in place.
  @override
  Future<void> rename(String path, String newName) =>
      _patch(path, 'rename', fbPath.join(fbPath.dirname(path), newName));

  /// Moves into [folder], keeping the name.
  @override
  Future<void> move(String path, String folder) =>
      _patch(path, 'rename', fbPath.join(folder, fbPath.basename(path)));

  /// Copies into [folder]; a "(1)" suffix is added if the name is taken.
  @override
  Future<void> copy(String path, String folder) => _patch(
    path,
    'copy',
    fbPath.join(folder, fbPath.basename(path)),
    autoRename: true,
  );

  @override
  Future<void> delete(String path) async {
    final res = await _send('DELETE', _uri('resources', path: path), timeout: const Duration(minutes: 30));
    await _expectOk(res);
    await res.drain<void>();
  }

  @override
  Future<FbUsage> usage(String path) async {
    final res = await _send('GET', _uri('usage', path: path, trailingSlash: true));
    await _expectOk(res);
    final json = await _readJson(res);
    return json is Map<String, Object?> ? FbUsage.fromJson(json) : const FbUsage(total: 0, used: 0);
  }

  /// Downloads [path] into [target] (`GET /api/raw/<path>`).
  @override
  Future<void> download({
    required String path,
    required File target,
    required void Function(int receivedBytes) onProgress,
    required CancelToken cancel,
  }) => _save(_uri('raw', path: path), target, onProgress, cancel);

  /// `GET /api/raw/<folder>?algo=zip&files=a,b`. The server decodes each name
  /// twice (once with the query, once after splitting on commas).
  @override
  Future<void> downloadArchive({
    required String folder,
    required List<String> names,
    required File target,
    required void Function(int receivedBytes) onProgress,
    required CancelToken cancel,
  }) => _save(
    _uri(
      'raw',
      path: folder,
      rawQuery: [
        'algo=zip',
        if (names.isNotEmpty)
          'files=${names.map((n) => Uri.encodeComponent(Uri.encodeComponent(n))).join(',')}',
      ].join('&'),
    ),
    target,
    onProgress,
    cancel,
  );

  Future<void> _save(
    Uri uri,
    File target,
    void Function(int receivedBytes) onProgress,
    CancelToken cancel,
  ) async {
    cancel.throwIfCancelled();
    final res = await _send('GET', uri, timeout: const Duration(minutes: 2));
    await _expectOk(res);
    // Accounts without the download permission get an empty "202 Accepted".
    if (res.statusCode == 202) {
      await res.drain<void>();
      throw const FileBrowserException(
        'This account is not allowed to download files.',
        statusCode: 403,
      );
    }
    final expected = res.contentLength;
    final sink = target.openWrite();
    var received = 0;
    final completer = Completer<void>();
    late final StreamSubscription<List<int>> sub;
    // A server switched off mid-transfer may never close the connection.
    Timer? watchdog;
    void alive() {
      watchdog?.cancel();
      watchdog = Timer(stallTimeout, () {
        unawaited(sub.cancel());
        if (!completer.isCompleted) {
          completer.completeError(
            const CloudUnreachableException(
              'The download stopped: the server no longer answers.',
            ),
          );
        }
      });
    }

    sub = res.listen(
      (chunk) {
        alive();
        sink.add(chunk);
        received += chunk.length;
        onProgress(received);
      },
      onError: (Object e, StackTrace st) {
        if (!completer.isCompleted) completer.completeError(e, st);
      },
      onDone: () {
        if (!completer.isCompleted) completer.complete();
      },
      cancelOnError: true,
    );
    cancel.onCancel(() {
      unawaited(sub.cancel());
      if (!completer.isCompleted) completer.completeError(const TransferCancelled());
    });
    alive();
    try {
      await completer.future;
      if (expected >= 0 && received != expected) {
        throw const CloudUnreachableException('The download was cut short.');
      }
      await sink.flush();
      await sink.close();
    } catch (e) {
      await sink.close();
      if (await target.exists()) await target.delete();
      if (e is SocketException || e is HttpException) {
        throw const CloudUnreachableException('The download was interrupted.');
      }
      rethrow;
    } finally {
      watchdog?.cancel();
    }
  }

  /// Whole content of a small file (text preview).
  @override
  Future<Uint8List> readBytes(String path, {int maxBytes = 2 << 20}) async {
    final res = await _send('GET', _uri('raw', path: path, rawQuery: 'inline=true'));
    await _expectOk(res);
    if (res.contentLength > maxBytes) {
      await res.drain<void>();
      throw const FileBrowserException('The file is too large to preview.');
    }
    return _readLimited(res, maxBytes);
  }

  /// Server-generated preview (`/api/preview/thumb|big/<path>`). Returns null
  /// when FileBrowser cannot make one or when it would exceed [maxBytes]
  /// (thumbnails disabled on the server: it then sends the original).
  @override
  Future<Uint8List?> preview(String path, {bool big = false, int maxBytes = 8 << 20}) async {
    final res = await _send('GET', _uri('preview/${big ? 'big' : 'thumb'}', path: path));
    if (res.statusCode != 200) {
      await res.drain<void>();
      if (res.statusCode == 404 || res.statusCode == 403) throw _statusError(res.statusCode, '');
      return null;
    }
    if (res.contentLength > maxBytes) {
      await res.detachSocket().then((s) => s.destroy()).catchError((Object _) {});
      return null;
    }
    try {
      return await _readLimited(res, maxBytes);
    } on FileBrowserException {
      return null;
    }
  }

  /// Raw response for the media proxy (supports `Range` and `HEAD`).
  @override
  Future<HttpClientResponse> openRaw(String path, {String? range}) {
    return _send(
      'GET',
      _uri('raw', path: path, rawQuery: 'inline=true'),
      headers: {'Range': ?range},
      timeout: const Duration(minutes: 1),
    );
  }

  @override
  Future<bool> isHealthy({Duration timeout = const Duration(seconds: 5)}) async {
    try {
      final url = baseUrl.replace(
        pathSegments: [...baseUrl.pathSegments, 'health'],
      );
      final res = await _guard(() async {
        final req = await _open('GET', url);
        return req.close().timeout(timeout);
      }).timeout(timeout);
      _readClock(res);
      await res.drain<void>();
      return res.statusCode == 200;
    } on CloudException {
      return false;
    } on TimeoutException {
      return false;
    }
  }

  @override
  Future<DateTime> serverTime() async {
    if (_clockSkew == null) await isHealthy();
    final skew = _clockSkew;
    if (skew == null) {
      throw const CloudException('The server did not tell its time.');
    }
    return DateTime.now().toUtc().add(skew);
  }

  @override
  Future<CloudUser> currentUser() async {
    await _validToken();
    final id = _userId;
    if (id == null) {
      throw const CloudException('The session does not identify an account.');
    }
    final res = await _send('GET', _uri('users/$id'));
    await _expectOk(res);
    final json = await _readJson(res);
    if (json is! Map<String, Object?>) {
      throw const CloudException('Unexpected account format from FileBrowser.');
    }
    return CloudUser.fromJson(json);
  }

  @override
  Future<void> showDotFiles(CloudUser user) => _updateUser(
    user.id,
    fields: const ['hideDotfiles'],
    data: {'hideDotfiles': false},
  );

  @override
  Future<List<FbItem>> listRecursive(String path) async {
    final res = await _send(
      'GET',
      _uri('resources/recursive', path: path),
      timeout: const Duration(minutes: 5),
    );
    await _expectOk(res);
    final json = await _readJson(res);
    if (json is! List) {
      throw const CloudException('Unexpected folder listing from FileBrowser.');
    }
    return [
      for (final e in json.whereType<Map<String, Object?>>()) FbItem.fromJson(e),
    ];
  }

  @override
  Future<void> moveTo(String from, String to) => _patch(from, 'rename', to);

  @override
  Future<void> writeBytes(
    String path,
    List<int> bytes, {
    bool overwrite = false,
  }) async {
    final res = await _send(
      'POST',
      _uri('resources', path: path, rawQuery: 'override=$overwrite'),
      headers: const {'Content-Type': 'application/octet-stream'},
      body: bytes,
      timeout: const Duration(minutes: 2),
    );
    await _expectOk(res);
    await res.drain<void>();
  }

  // --- Resumable uploads (TUS) -------------------------------------------------

  static const _tus = {'Tus-Resumable': '1.0.0'};

  @override
  Future<int?> uploadOffset(String path) async {
    final res = await _send('HEAD', _uri('tus', path: path), headers: _tus);
    await res.drain<void>();
    if (res.statusCode == 404) return null;
    if (res.statusCode >= 300) throw _statusError(res.statusCode, '');
    return int.tryParse(res.headers.value('upload-offset') ?? '');
  }

  @override
  Future<void> createUpload(
    String path, {
    required int length,
    bool overwrite = false,
  }) async {
    final res = await _send(
      'POST',
      _uri('tus', path: path, rawQuery: 'override=$overwrite'),
      headers: {..._tus, 'Upload-Length': '$length'},
      body: const [],
    );
    await _expectOk(res);
    await res.drain<void>();
  }

  @override
  Future<int> appendUpload(
    String path, {
    required int offset,
    required int length,
    required Stream<List<int>> data,
    required void Function(int sentBytes) onProgress,
    required CancelToken cancel,
  }) async {
    cancel.throwIfCancelled();
    // A streamed body cannot be replayed after a 401.
    final token = await _validToken();
    HttpClientRequest? request;
    Timer? watchdog;
    var lastActivity = DateTime.now();
    void abort() => request?.abort(const TransferCancelled());
    cancel.onCancel(abort);
    try {
      return await _guard(() async {
        final req = await _open('PATCH', _uri('tus', path: path));
        request = req;
        watchdog = Timer.periodic(const Duration(seconds: 1), (_) {
          if (DateTime.now().difference(lastActivity) > stallTimeout) {
            req.abort(TimeoutException('upload stalled'));
          }
        });
        req.followRedirects = false;
        _tus.forEach(req.headers.set);
        req.headers
          ..set('X-Auth', token)
          ..set('Content-Type', 'application/offset+octet-stream')
          ..set('Upload-Offset', '$offset');
        req.contentLength = length;
        var sent = 0;
        await req.addStream(
          data.map((chunk) {
            cancel.throwIfCancelled();
            lastActivity = DateTime.now();
            sent += chunk.length;
            onProgress(sent);
            return chunk;
          }),
        );
        lastActivity = DateTime.now();
        final res = await req.close();
        _readClock(res);
        if (res.statusCode == 401) {
          await res.drain<void>();
          _token = null;
          throw const CloudUnreachableException(
            'The session expired during the upload.',
          );
        }
        await _expectOk(res);
        await res.drain<void>();
        return int.tryParse(res.headers.value('upload-offset') ?? '') ??
            offset + length;
      });
    } catch (e) {
      request?.abort();
      if (cancel.isCancelled) throw const TransferCancelled();
      if (e is CloudException || e is FileSystemException) rethrow;
      throw CloudUnreachableException('The upload was interrupted: $e');
    } finally {
      watchdog?.cancel();
    }
  }

  // --- Public links --------------------------------------------------------------

  static CloudShare _share(Object? json) {
    try {
      return CloudShare.fromJson(json! as Map<String, Object?>);
    } catch (_) {
      throw const CloudException('Unexpected shared link from FileBrowser.');
    }
  }

  /// `GET /api/shares`
  @override
  Future<List<CloudShare>> listShares() async {
    final res = await _send('GET', _uri('shares'));
    await _expectOk(res);
    final json = await _readJson(res);
    // The server answers null rather than an empty list.
    if (json == null) return const [];
    if (json is! List) {
      throw const CloudException('Unexpected list of links from FileBrowser.');
    }
    return [for (final e in json) _share(e)];
  }

  /// `POST /api/share/<path>` with `{password, expires, unit}`, all strings;
  /// an empty `expires` never expires.
  @override
  Future<CloudShare> createShare(
    String path, {
    Duration? lifetime,
    String password = '',
  }) async {
    final days = lifetime != null && lifetime.inHours % 24 == 0;
    final res = await _send(
      'POST',
      _uri('share', path: path),
      headers: const {'Content-Type': 'application/json'},
      body: utf8.encode(
        jsonEncode({
          'password': password,
          'expires': lifetime == null
              ? ''
              : '${days ? lifetime.inDays : lifetime.inHours}',
          'unit': days ? 'days' : 'hours',
        }),
      ),
    );
    await _expectOk(res);
    return _share(await _readJson(res));
  }

  /// `DELETE /api/share/<hash>`
  @override
  Future<void> deleteShare(String hash) async {
    final res = await _send('DELETE', _uri('share/$hash'));
    await _expectOk(res);
    await res.drain<void>();
  }

  @override
  Uri shareUrl(CloudShare share) => baseUrl.replace(
    pathSegments: [...baseUrl.pathSegments, 'share', share.hash],
  );

  // --- Accounts ----------------------------------------------------------------

  @override
  Future<List<CloudUser>> listUsers() async {
    final res = await _send('GET', _uri('users'));
    await _expectOk(res);
    final json = await _readJson(res);
    if (json is! List) {
      throw const CloudException('Unexpected list of accounts from FileBrowser.');
    }
    return [
      for (final e in json.whereType<Map<String, Object?>>()) CloudUser.fromJson(e),
    ];
  }

  Future<void> _userRequest(String method, Uri uri, Map<String, Object?> body) async {
    final res = await _send(
      method,
      uri,
      headers: const {'Content-Type': 'application/json'},
      body: utf8.encode(jsonEncode(body)),
    );
    if (res.statusCode == 400) {
      await res.drain<void>();
      throw const CloudException(
        'The server refused the change. Check your own password, and that the '
        'new password is long enough (12 characters or more by default).',
        statusCode: 400,
      );
    }
    await _expectOk(res);
    await res.drain<void>();
  }

  Future<void> _updateUser(
    int id, {
    required List<String> fields,
    required Map<String, Object?> data,
    String? actingPassword,
  }) => _userRequest('PUT', _uri('users/$id'), {
    'what': 'user',
    'which': fields,
    'current_password': ?actingPassword,
    'data': {'id': id, ...data},
  });

  @override
  Future<void> createUser(
    CloudUser user, {
    required String password,
    required String actingPassword,
  }) => _userRequest('POST', _uri('users'), {
    'what': 'user',
    'which': <String>[],
    'current_password': actingPassword,
    'data': {
      'username': user.username,
      'password': password,
      'scope': user.scope,
      'perm': user.permissions.toJson(),
      'rules': [for (final r in user.rules) r.toJson()],
      'hideDotfiles': user.hideDotfiles,
      'lockPassword': false,
      'locale': 'en',
      'viewMode': 'list',
      'singleClick': false,
      'commands': <String>[],
      'sorting': {'by': 'name', 'asc': false},
    },
  });

  @override
  Future<void> setUserPassword(
    CloudUser user, {
    required String password,
    required String actingPassword,
    bool allowOwnChange = false,
  }) => _updateUser(
    user.id,
    fields: ['password', if (allowOwnChange) 'lockPassword'],
    data: {'password': password, if (allowOwnChange) 'lockPassword': false},
    actingPassword: actingPassword,
  );

  @override
  Future<void> setUserAccess(CloudUser user, {required String actingPassword}) =>
      _updateUser(
        user.id,
        fields: const ['scope', 'rules', 'perm', 'hideDotfiles'],
        data: {
          'scope': user.scope,
          'rules': [for (final r in user.rules) r.toJson()],
          'perm': user.permissions.toJson(),
          'hideDotfiles': user.hideDotfiles,
        },
        actingPassword: actingPassword,
      );

  @override
  Future<void> deleteUser(CloudUser user, {required String actingPassword}) =>
      _userRequest('DELETE', _uri('users/${user.id}'), {
        'current_password': actingPassword,
      });

  @override
  void close() {
    _closed = true;
    _token = null;
    _http.close(force: true);
  }
}
