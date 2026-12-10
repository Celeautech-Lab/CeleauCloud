import 'dart:async';
import 'dart:io';
import 'dart:math';

import '../cloud/cloud_backend.dart';


/// Lets the video/audio player stream from FileBrowser without ever seeing
/// the JWT.
///
/// FileBrowser only accepts the token in the `X-Auth` header, which libmpv
/// cannot refresh during a long playback. A tiny HTTP server bound to
/// 127.0.0.1 forwards each player request (including `Range` for seeking) to
/// `/api/raw/<path>` with a current token, renewing it when needed. URLs
/// carry a random per-session token and a per-file id, and the socket is not
/// reachable from the network.
class FbMediaProxy {
  FbMediaProxy(this._client);

  final CloudBackend _client;
  HttpServer? _server;
  final String _token = _randomHex(24);
  final Map<String, String> _files = {};

  Future<Uri> urlFor(FbItem item) async {
    final server = await _ensureStarted();
    final id = _randomHex(12);
    _files[id] = item.path;
    final name = Uri.encodeComponent(item.name);
    return Uri.parse('http://127.0.0.1:${server.port}/$_token/$id/$name');
  }

  void release(Uri url) {
    if (url.pathSegments.length >= 2) _files.remove(url.pathSegments[1]);
  }

  Future<HttpServer> _ensureStarted() async {
    final existing = _server;
    if (existing != null) return existing;
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.autoCompress = false;
    _server = server;
    server.listen((request) => unawaited(_handle(request)));
    return server;
  }

  static const _forwarded = [
    HttpHeaders.contentTypeHeader,
    HttpHeaders.contentRangeHeader,
    HttpHeaders.acceptRangesHeader,
    HttpHeaders.lastModifiedHeader,
    HttpHeaders.etagHeader,
  ];

  Future<void> _handle(HttpRequest request) async {
    final response = request.response;
    HttpClientResponse? upstream;
    try {
      final segments = request.uri.pathSegments;
      final path = segments.length >= 2 && segments[0] == _token
          ? _files[segments[1]]
          : null;
      if (path == null || (request.method != 'GET' && request.method != 'HEAD')) {
        response.statusCode = HttpStatus.notFound;
        await response.close();
        return;
      }
      if (request.method == 'HEAD') {
        await _head(path, response);
        return;
      }
      upstream = await _client.openRaw(
        path,
        range: request.headers.value(HttpHeaders.rangeHeader),
      );
      response.statusCode = upstream.statusCode;
      for (final name in _forwarded) {
        final value = upstream.headers.value(name);
        if (value != null) response.headers.set(name, value);
      }
      response.headers.set(HttpHeaders.cacheControlHeader, 'no-store');
      if (upstream.contentLength >= 0) {
        response.contentLength = upstream.contentLength;
      }
      await response.addStream(upstream);
      await response.close();
    } catch (_) {
      // The player closed the connection (seek, stop) or the server failed:
      // nothing to report, the player shows its own error.
      try {
        upstream?.detachSocket().then((s) => s.destroy()).ignore();
      } catch (_) {}
      try {
        response.statusCode = HttpStatus.badGateway;
      } catch (_) {}
      try {
        await response.close();
      } catch (_) {}
    }
  }

  /// FileBrowser only routes GET on `/api/raw`: answer HEAD from a one-byte
  /// ranged GET.
  Future<void> _head(String path, HttpResponse response) async {
    final upstream = await _client.openRaw(path, range: 'bytes=0-0');
    await upstream.drain<void>();
    final contentRange = upstream.headers.value(HttpHeaders.contentRangeHeader);
    final total = int.tryParse(contentRange?.split('/').last ?? '');
    if (upstream.statusCode >= 400) {
      response.statusCode = upstream.statusCode;
    } else {
      response.statusCode = HttpStatus.ok;
      if (total != null) response.contentLength = total;
      response.headers.set(HttpHeaders.acceptRangesHeader, 'bytes');
      final type = upstream.headers.value(HttpHeaders.contentTypeHeader);
      if (type != null) response.headers.set(HttpHeaders.contentTypeHeader, type);
    }
    await response.close();
  }

  Future<void> stop() async {
    _files.clear();
    final server = _server;
    _server = null;
    await server?.close(force: true);
  }

  static String _randomHex(int bytes) {
    final rnd = Random.secure();
    return List.generate(bytes, (_) => rnd.nextInt(256).toRadixString(16).padLeft(2, '0')).join();
  }
}
