import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:celeau_cloud/core/utils/cancel_token.dart';
import 'package:celeau_cloud/services/cloud/cloud_errors.dart';
import 'package:celeau_cloud/services/wake/wake_service.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fakes/fake_filebrowser.dart';

const _token = 'example-token';

void main() {
  late HttpServer server;
  var nas = 'down';
  var wakeStatus = 202;
  var statusCalls = 0;
  var upAfter = 2;
  var syncCode = 202;
  var syncBody = '';

  setUp(() async {
    nas = 'down';
    wakeStatus = 202;
    statusCalls = 0;
    upAfter = 2;
    syncCode = 202;
    syncBody = '';
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((request) async {
      final response = request.response;
      if (request.headers.value('authorization') != 'Bearer $_token') {
        response.statusCode = 401;
      } else if (request.method == 'GET' && request.uri.path == '/status') {
        if (++statusCalls > upAfter) nas = 'up';
        response.write(jsonEncode({'nas': nas}));
      } else if (request.method == 'POST' && request.uri.path == '/wake') {
        response.statusCode = wakeStatus;
        response.write('{"sent":true}');
      } else if (request.method == 'POST' && request.uri.path == '/sync') {
        response.statusCode = syncCode;
      } else if (request.method == 'GET' &&
          request.uri.path == '/sync/status' &&
          syncBody.isNotEmpty) {
        response.write(syncBody);
      } else {
        response.statusCode = 404;
      }
      await response.close();
    });
  });

  tearDown(() => server.close(force: true));

  WakeService service([String token = _token]) => WakeService(
    baseUrl: Uri.parse('http://127.0.0.1:${server.port}'),
    token: () async => token,
  );

  Future<List<WakePhase>> run({
    Future<bool> Function()? healthy,
    CancelToken? cancel,
    Duration timeout = const Duration(seconds: 2),
  }) async {
    final phases = <WakePhase>[];
    await wakeAndWait(
      wake: service(),
      cloudHealthy: healthy ?? () async => true,
      onPhase: phases.add,
      cancel: cancel ?? CancelToken(),
      timeout: timeout,
      interval: const Duration(milliseconds: 10),
    );
    return phases;
  }

  test('only plain http(s) addresses are accepted', () {
    expect(WakeService.parseUrl('http://100.64.0.1:8787/'), isNotNull);
    for (final bad in ['', 'host:8787', 'ftp://x', 'http://a:b@host', 'http://h?q=1']) {
      expect(WakeService.parseUrl(bad), isNull, reason: bad);
    }
  });

  test('reads the status and sends the token', () async {
    expect(await service().status(), NasState.down);
    await expectLater(
      service('wrong').status(),
      throwsA(isA<WakeException>().having((e) => e.unauthorized, '401', isTrue)),
    );
  });

  test('429 means a request is already on its way', () async {
    expect(await service().wake(), WakeResult.sent);
    wakeStatus = 429;
    expect(await service().wake(), WakeResult.alreadySent);
  });

  test('each answer of POST /sync has its own meaning', () async {
    for (final (code, expected) in [
      (202, SyncStart.started),
      (409, SyncStart.alreadyRunning),
      (429, SyncStart.tooSoon),
      (503, SyncStart.nasOff),
    ]) {
      syncCode = code;
      expect(await service().startSync(), expected, reason: '$code');
    }
    expect(SyncStart.alreadyRunning.running, isTrue);
    expect(SyncStart.nasOff.running, isFalse);
    for (final code in [404, 500]) {
      syncCode = code;
      await expectLater(service().startSync(), throwsA(isA<WakeException>()));
    }
    await expectLater(
      service('wrong').startSync(),
      throwsA(isA<WakeException>().having((e) => e.unauthorized, '401', isTrue)),
    );
  });

  test('501 sync_not_configured is a missing set-up, not a failed sync', () async {
    syncCode = 501;
    await expectLater(
      service().startSync(),
      throwsA(
        isA<SyncNotConfigured>().having(
          (e) => e.message,
          'message',
          'Express Sync is not set up on the Raspberry Pi.',
        ),
      ),
    );
  });

  test('a failed sync carries its exit code and what SnapRAID said', () async {
    syncBody = jsonEncode({
      'state': 'failed',
      'started': '2026-01-02T03:04:05Z',
      'finished': '2026-01-02T03:04:09Z',
      'exit_code': 2,
      'detail': "WARNING! All the files previously present in disk 'd1'\n"
          "use 'snapraid --force-empty sync'.\n",
    });
    final status = await service().syncStatus();
    expect(status.state, SyncState.failed);
    expect(status.exitCode, 2);
    expect(status.detail, contains('--force-empty'));
    expect(status.detail, isNot(endsWith('\n')));
    syncBody = jsonEncode({'state': 'done', 'exit_code': 0, 'detail': ' '});
    expect((await service().syncStatus()).detail, isNull);
  });

  test('reads GET /sync/status, and refuses anything else', () async {
    syncBody = jsonEncode({
      'state': 'running',
      'started': '2026-01-02T03:04:05Z',
      'finished': null,
    });
    final status = await service().syncStatus();
    expect(status.state, SyncState.running);
    expect(status.started!.toUtc(), DateTime.utc(2026, 1, 2, 3, 4, 5));
    expect(status.finished, isNull);
    syncBody = '{"state":"paused"}';
    await expectLater(service().syncStatus(), throwsA(isA<WakeException>()));
    syncBody = '';
    await expectLater(service().syncStatus(), throwsA(isA<WakeException>()));
  });

  test('waits for the server, then for FileBrowser', () async {
    var checks = 0;
    final phases = await run(healthy: () async => ++checks > 2);
    expect(phases, [
      WakePhase.sending,
      WakePhase.waitingForNas,
      WakePhase.waitingForCloud,
      WakePhase.ready,
    ]);
  });

  test('gives up after the timeout', () async {
    upAfter = 1 << 30;
    await expectLater(
      run(timeout: const Duration(milliseconds: 100)),
      throwsA(isA<WakeException>()),
    );
  });

  test('waiting can be cancelled', () async {
    upAfter = 1 << 30;
    final cancel = CancelToken();
    final future = run(cancel: cancel);
    final check = expectLater(future, throwsA(isA<TransferCancelled>()));
    await Future<void>.delayed(const Duration(milliseconds: 50));
    cancel.cancel();
    await check;
  });

  test('a download from a server that goes silent fails clearly', () async {
    final fake = await FakeFileBrowser.start();
    addTearDown(fake.close);
    fake.putFile('/a.bin', Uint8List(10));
    final client = fake.adminClient();
    addTearDown(client.close);
    await client.signIn();
    await fake.powerOff();
    final target = File('${Directory.systemTemp.createTempSync().path}/a.bin');
    addTearDown(() => target.parent.deleteSync(recursive: true));
    await expectLater(
      client.download(
        path: '/a.bin',
        target: target,
        onProgress: (_) {},
        cancel: CancelToken(),
      ),
      throwsA(isA<CloudUnreachableException>()),
    );
    expect(target.existsSync(), isFalse);
  });
}
