import 'dart:convert';
import 'dart:typed_data';

import 'package:celeau_cloud/services/cloud/cloud_backend.dart';
import 'package:celeau_cloud/services/cloud/safe_upload.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fakes/fake_filebrowser.dart';

void main() {
  late FakeFileBrowser server;
  late CloudBackend admin;

  setUp(() async {
    server = await FakeFileBrowser.start();
    admin = server.adminClient();
  });

  tearDown(() async {
    admin.close();
    await server.close();
  });

  UploadSource source(List<int> data) =>
      UploadSource.stream(() => Stream.value(data), data.length);

  Future<String> upload(SafeUploader uploader, List<int> data, {String id = 'job'}) =>
      uploader.upload(
        folder: '/docs',
        name: 'a.bin',
        source: source(data),
        id: id,
        cancel: CancelToken(),
      );

  test('reads the account from the server', () async {
    final user = await admin.currentUser();
    expect(user.username, FakeFileBrowser.adminName);
    expect(user.isAdmin, isTrue);
  });

  test('a powered off server is unreachable, not an error of the file', () async {
    await admin.signIn();
    await server.powerOff();
    await expectLater(admin.list('/'), throwsA(isA<CloudUnreachableException>()));
    expect(await admin.isHealthy(), isFalse);
    await server.powerOn();
    expect(await admin.isHealthy(), isTrue);
  });

  test('moveTo double-encodes the destination and never overwrites', () async {
    server.putFile('/a.txt', 'one');
    server.putFile('/b.txt', 'two');
    await expectLater(
      admin.moveTo('/a.txt', '/b.txt'),
      throwsA(isA<CloudException>()),
    );
    expect(server.readText('/b.txt'), 'two');
    const target = '/x%41 +#?&/b%.txt';
    await admin.moveTo('/a.txt', target);
    expect(server.exists(target), isTrue);
  });

  test('recursive listing, also for a root folder named "recursive"', () async {
    server.putFile('/recursive/a.txt', '1');
    server.putFile('/recursive/sub/b.txt', '22');
    final all = await admin.listRecursive('/recursive');
    expect(all.map((i) => i.path), contains('/recursive/sub/b.txt'));
    expect((await admin.list('/recursive')).items.map((i) => i.name).toSet(), {
      'a.txt',
      'sub',
    });
  });

  test('server time follows the server clock', () async {
    final fixed = DateTime.utc(2030, 1, 15, 12);
    server.now = () => fixed;
    expect(
      (await admin.serverTime()).difference(fixed).inSeconds.abs(),
      lessThan(5),
    );
  });

  test('slices a stream', () async {
    final out = await sliceStream(
      Stream.fromIterable([
        [1, 2, 3],
        [4, 5],
        [6, 7, 8],
      ]),
      2,
      4,
    ).expand((c) => c).toList();
    expect(out, [3, 4, 5, 6]);
  });

  test('uploads in chunks without overwriting or leaving temporary files', () async {
    server.putFile('/docs/a.bin', 'original');
    final data = Uint8List.fromList(List.generate(1000, (i) => i % 251));
    final path = await upload(SafeUploader(admin, chunkSize: 300), data);
    expect(path, '/docs/a (1).bin');
    expect(server.nodes[path]!.bytes, data);
    expect(server.readText('/docs/a.bin'), 'original');
    expect(server.filesUnder('/docs'), ['/docs/a (1).bin', '/docs/a.bin']);
  });

  test('resumes after a dropped connection', () async {
    server.mkdirs('/docs');
    final data = Uint8List.fromList(List.generate(900, (i) => i % 251));
    final uploader = SafeUploader(admin, chunkSize: 600);
    server.dropUploadAfter = 123;
    await expectLater(
      upload(uploader, data),
      throwsA(isA<CloudUnreachableException>()),
    );
    // Nothing appears under the real name.
    expect(server.exists('/docs/a.bin'), isFalse);
    final path = await upload(uploader, data);
    expect(server.nodes[path]!.bytes, data);
    expect(server.filesUnder('/docs'), ['/docs/a.bin']);
  });

  test('starts again after a server restart forgot the upload', () async {
    server.mkdirs('/docs');
    final data = utf8.encode('x' * 500);
    server.dropUploadAfter = 100;
    final uploader = SafeUploader(admin);
    await expectLater(upload(uploader, data), throwsA(isA<CloudException>()));
    server.forgetUploads();
    final path = await upload(uploader, data);
    expect(server.nodes[path]!.bytes.length, 500);
    expect(server.filesUnder('/docs'), ['/docs/a.bin']);
  });

  test('cancelling removes only the temporary file', () async {
    server.putFile('/docs/a.bin', 'original');
    await expectLater(
      SafeUploader(admin).upload(
        folder: '/docs',
        name: 'a.bin',
        source: source([1, 2, 3]),
        id: 'job',
        cancel: CancelToken()..cancel(),
      ),
      throwsA(isA<TransferCancelled>()),
    );
    expect(server.filesUnder('/docs'), ['/docs/a.bin']);
  });

  test('a refused quota check sends nothing', () async {
    server.mkdirs('/docs');
    await expectLater(
      upload(
        SafeUploader(
          admin,
          checkRoom: (_, _) async => throw const CloudException('full'),
        ),
        [1],
      ),
      throwsA(isA<CloudException>()),
    );
    expect(server.filesUnder('/docs'), isEmpty);
  });

  test('manages accounts with the administrator password', () async {
    const user = CloudUser(
      id: 0,
      username: 'kid',
      permissions: CloudPermissions.member,
      scope: '/',
      rules: [CloudRule.deny('/'), CloudRule.allow('/Family')],
    );
    await expectLater(
      admin.createUser(user, password: 'a-long-password', actingPassword: 'no'),
      throwsA(isA<CloudException>()),
    );
    await admin.createUser(
      user,
      password: 'a-long-password',
      actingPassword: FakeFileBrowser.adminPassword,
    );
    final created = (await admin.listUsers()).last;
    expect(created.rules, user.rules);
    expect(created.isAdmin, isFalse);
    await admin.deleteUser(created, actingPassword: FakeFileBrowser.adminPassword);
    expect(await admin.listUsers(), hasLength(1));
  });
}
