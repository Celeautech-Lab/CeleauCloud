import 'dart:convert';
import 'dart:io';

import 'package:celeau_cloud/services/update/update_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pointycastle/digests/sha256.dart';

void main() {
  test('compares versions numerically', () {
    expect(compareVersions('v3.0.0', '2.9.9'), greaterThan(0));
    expect(compareVersions('3.0.10', '3.0.9'), greaterThan(0));
    expect(compareVersions('v3.0.0', '3.0.0+3'), 0);
    expect(compareVersions('3.0.0', '3.0.0-beta.1'), greaterThan(0));
    expect(compareVersions('3.0.0-beta.10', '3.0.0-beta.2'), greaterThan(0));
    expect(compareVersions('3.0.0-alpha', '3.0.0-beta'), lessThan(0));
    expect(compareVersions('2.0.0', '3.0.0'), lessThan(0));
    expect(compareVersions('latest', '3.0.0'), isNull);
  });

  test('reads a sha256sum listing', () {
    final hash = 'A' * 64;
    expect(checksumFor('$hash  app.apk\n', 'app.apk'), 'a' * 64);
    expect(checksumFor('$hash *app.apk', 'app.apk'), 'a' * 64);
    expect(checksumFor('$hash  other.apk', 'app.apk'), isNull);
    expect(checksumFor('abc  app.apk', 'app.apk'), isNull);
  });

  group('with a release server', () {
    late HttpServer server;
    late Directory folder;
    late String sums;
    const content = 'installer bytes';

    String hashOf(String text) => SHA256Digest()
        .process(utf8.encode(text))
        .map((b) => b.toRadixString(16).padLeft(2, '0'))
        .join();

    setUp(() async {
      sums = '${hashOf(content)}  app.apk\n';
      folder = Directory.systemTemp.createTempSync('update');
      server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      server.listen((request) async {
        final base = 'http://127.0.0.1:${server.port}';
        final response = request.response;
        switch (request.uri.path) {
          case '/repos/example/app/releases/latest':
            response.write(
              jsonEncode({
                'tag_name': 'v3.1.0',
                'body': 'News',
                'html_url': '$base/page',
                'assets': [
                  for (final name in ['app.apk', checksumFileName])
                    {'name': name, 'browser_download_url': '$base/$name'},
                ],
              }),
            );
          case '/repos/example/norelease':
            response.write(jsonEncode({'full_name': 'example/norelease'}));
          case '/app.apk':
            response.write(content);
          case '/$checksumFileName':
            response.write(sums);
          default:
            response.statusCode = 404;
        }
        await response.close();
      });
    });

    tearDown(() async {
      await server.close(force: true);
      folder.deleteSync(recursive: true);
    });

    UpdateService service([String repository = 'example/app']) => UpdateService(
      repository: repository,
      api: Uri.parse('http://127.0.0.1:${server.port}'),
      requireHttps: false,
    );

    test('offers only a newer release', () async {
      expect((await service().newerThan('3.0.0'))!.notes, 'News');
      expect(await service().newerThan('3.1.0'), isNull);
      // A visible repository without any stable release: nothing to offer.
      expect(await service('example/norelease').newerThan('1.0.0'), isNull);
    });

    test('never reports "up to date" when the repository is not visible',
        () async {
      // Private or missing repository: GitHub answers 404 everywhere.
      await expectLater(
        service('example/none').newerThan('1.0.0'),
        throwsA(isA<UpdateException>()),
      );
    });

    test('keeps a file matching its checksum', () async {
      final release = (await service().newerThan('3.0.0'))!;
      final file = await service().download(
        release,
        release.asset('.apk')!,
        folder,
      );
      expect(file.readAsStringSync(), content);
    });

    test('deletes a file that does not match', () async {
      sums = '${hashOf('something else')}  app.apk\n';
      final release = (await service().newerThan('3.0.0'))!;
      await expectLater(
        service().download(release, release.asset('.apk')!, folder),
        throwsA(isA<UpdateException>()),
      );
      expect(folder.listSync(), isEmpty);
    });

    test('refuses plain http by default', () async {
      final strict = UpdateService(
        repository: 'example/app',
        api: Uri.parse('http://127.0.0.1:${server.port}'),
      );
      await expectLater(
        strict.newerThan('1.0.0'),
        throwsA(isA<UpdateException>()),
      );
    });
  });
}
