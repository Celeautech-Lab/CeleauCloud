/// Client of the wake service running on the Raspberry Pi: `GET /status`,
/// `POST /wake`, `POST /sync` and `GET /sync/status`, all with the same Bearer
/// token. Every role uses it; no SSH involved.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import '../../core/utils/cancel_token.dart';

enum NasState { up, down }

class WakeException implements Exception {
  const WakeException(this.message, {this.unauthorized = false});

  final String message;
  final bool unauthorized;

  @override
  String toString() => message;
}

enum WakeResult {
  sent,

  /// A request was sent less than 30 seconds ago.
  alreadySent,
}

/// Answer to a request for a SnapRAID sync.
enum SyncStart {
  started('Sync started on the server.'),
  alreadyRunning('A sync is already running.'),
  tooSoon('A sync was asked for too recently. Try again later.'),
  nasOff('The server is off: wake it first.');

  const SyncStart(this.message);
  final String message;

  /// A sync is running as far as the service says.
  bool get running => this == started || this == alreadyRunning;
}

enum SyncState { idle, running, done, failed }

class SyncStatus {
  const SyncStatus(
    this.state, {
    this.started,
    this.finished,
    this.exitCode,
    this.detail,
  });

  final SyncState state;
  final DateTime? started;
  final DateTime? finished;

  /// Exit code of SnapRAID, when the service reports it.
  final int? exitCode;

  /// Last lines of the output of SnapRAID (what it says went wrong).
  final String? detail;
}

/// The wake service answers `501 sync_not_configured`: its `SYNC_CMD` is not
/// set. Not a failure of a sync, a missing set-up.
class SyncNotConfigured extends WakeException {
  const SyncNotConfigured()
    : super('Express Sync is not set up on the Raspberry Pi.');
}

class WakeService {
  WakeService({
    required this.baseUrl,
    required this._token,
    this.timeout = const Duration(seconds: 8),
  });

  final Uri baseUrl;
  final Duration timeout;
  final Future<String?> Function() _token;

  /// A usable base URL, or null.
  static Uri? parseUrl(String text) {
    final uri = Uri.tryParse(text.trim().replaceFirst(RegExp(r'/+$'), ''));
    if (uri == null ||
        (uri.scheme != 'http' && uri.scheme != 'https') ||
        uri.host.isEmpty ||
        uri.userInfo.isNotEmpty ||
        uri.hasQuery ||
        uri.hasFragment) {
      return null;
    }
    return uri;
  }

  Future<(int, String)> _send(String method, String path) async {
    final token = await _token();
    if (token == null || token.isEmpty) {
      throw const WakeException(
        'No token for the wake service.',
        unauthorized: true,
      );
    }
    final client = HttpClient()..connectionTimeout = timeout;
    try {
      final request = await client
          .openUrl(method, baseUrl.replace(path: '${baseUrl.path}/$path'))
          .timeout(timeout);
      // Never send the token anywhere else than the configured server.
      request.followRedirects = false;
      request.headers.set(HttpHeaders.authorizationHeader, 'Bearer $token');
      if (method == 'POST') request.contentLength = 0;
      final response = await request.close().timeout(timeout);
      final body = await utf8.decoder.bind(response).join().timeout(timeout);
      if (response.statusCode == 401) {
        throw const WakeException(
          'The wake service refused the token.',
          unauthorized: true,
        );
      }
      return (response.statusCode, body);
    } on WakeException {
      rethrow;
    } on FormatException {
      throw const WakeException('The wake token contains invalid characters.');
    } catch (_) {
      throw WakeException(
        'The wake service of the Raspberry Pi does not answer (${baseUrl.host}). '
        'Check that Tailscale is connected and the Pi is on.',
      );
    } finally {
      client.close(force: true);
    }
  }

  Future<NasState> status() async {
    final (code, body) = await _send('GET', 'status');
    if (code == 200) {
      try {
        final nas = (jsonDecode(body) as Map)['nas'];
        if (nas == 'up') return NasState.up;
        if (nas == 'down') return NasState.down;
      } catch (_) {}
    }
    throw const WakeException('Unexpected answer from the wake service.');
  }

  Future<WakeResult> wake() async {
    final (code, _) = await _send('POST', 'wake');
    if (code == 202 || code == 200) return WakeResult.sent;
    if (code == 429) return WakeResult.alreadySent;
    throw WakeException('The wake service could not wake the server ($code).');
  }

  static const _noSync =
      'This wake service cannot start a sync yet: update it on the Raspberry '
      'Pi (see docs/guide/02-raspberry-pi.md).';

  Future<SyncStart> startSync() async {
    final (code, _) = await _send('POST', 'sync');
    return switch (code) {
      202 || 200 => SyncStart.started,
      409 => SyncStart.alreadyRunning,
      429 => SyncStart.tooSoon,
      503 => SyncStart.nasOff,
      404 => throw const WakeException(_noSync),
      501 => throw const SyncNotConfigured(),
      _ => throw WakeException('The sync could not be started ($code).'),
    };
  }

  Future<SyncStatus> syncStatus() async {
    final (code, body) = await _send('GET', 'sync/status');
    if (code == 404) throw const WakeException(_noSync);
    if (code == 501) throw const SyncNotConfigured();
    if (code == 200) {
      try {
        final json = jsonDecode(body) as Map;
        DateTime? time(String key) =>
            DateTime.tryParse('${json[key] ?? ''}')?.toLocal();
        return SyncStatus(
          SyncState.values.byName(json['state'] as String),
          started: time('started'),
          finished: time('finished'),
          exitCode: (json['exit_code'] as num?)?.toInt(),
          detail: (json['detail'] as String?)?.trim().isEmpty ?? true
              ? null
              : (json['detail'] as String).trim(),
        );
      } catch (_) {}
    }
    throw const WakeException('Unexpected answer from the wake service.');
  }
}

enum WakePhase {
  sending('Sending the wake-up signal…'),
  waitingForNas('Waiting for the server to start…'),
  waitingForCloud('Server is up. Waiting for FileBrowser…'),
  ready('The server is ready.');

  const WakePhase(this.label);
  final String label;
}

/// Wakes the NAS, then polls `/status` until it is up and, when [cloudHealthy]
/// is given, until FileBrowser answers too.
Future<void> wakeAndWait({
  required WakeService wake,
  Future<bool> Function()? cloudHealthy,
  required void Function(WakePhase phase) onPhase,
  required CancelToken cancel,
  Duration timeout = const Duration(minutes: 5),
  Duration interval = const Duration(seconds: 5),
}) async {
  onPhase(WakePhase.sending);
  await wake.wake();
  cancel.throwIfCancelled();
  final cancelled = Completer<void>();
  cancel.onCancel(() {
    if (!cancelled.isCompleted) cancelled.complete();
  });
  final watch = Stopwatch()..start();
  var phase = WakePhase.waitingForNas;
  onPhase(phase);
  while (true) {
    cancel.throwIfCancelled();
    if (phase == WakePhase.waitingForNas) {
      try {
        if (await wake.status() == NasState.up) {
          phase = WakePhase.waitingForCloud;
          onPhase(phase);
        }
      } on WakeException catch (e) {
        if (e.unauthorized) rethrow;
        // The Pi may be briefly unreachable: keep trying until the timeout.
      }
    }
    if (phase == WakePhase.waitingForCloud &&
        (cloudHealthy == null || await cloudHealthy())) {
      onPhase(WakePhase.ready);
      return;
    }
    if (watch.elapsed >= timeout) {
      throw WakeException(
        phase == WakePhase.waitingForNas
            ? 'The server did not start in time. Check that it has power and '
                  'try again.'
            : 'The server is on, but FileBrowser does not answer yet. Try again '
                  'in a few minutes.',
      );
    }
    await Future.any([Future<void>.delayed(interval), cancelled.future]);
  }
}
