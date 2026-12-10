import 'dart:io';

import 'package:celeau_cloud/services/backup/backup_engine.dart';
import 'package:celeau_cloud/services/backup/backup_runner.dart';
import 'package:celeau_cloud/services/cloud/cloud_backend.dart';
import 'package:celeau_cloud/services/family/session.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'fakes/fake_filebrowser.dart';

void main() {
  late FakeFileBrowser server;
  late CloudBackend backend;
  late Directory phone;
  late SharedPreferences prefs;
  const session = CloudSession(
    server: 'http://127.0.0.1:1',
    username: 'me',
    role: CloudRole.standard,
    home: '/users/me',
  );

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    prefs = await SharedPreferences.getInstance();
    server = await FakeFileBrowser.start();
    server.mkdirs('/users/me');
    backend = server.adminClient();
    phone = Directory.systemTemp.createTempSync('phone');
  });

  tearDown(() async {
    backend.close();
    await server.close();
    phone.deleteSync(recursive: true);
  });

  LocalMedia photo(String id, String content, {String? name}) {
    final file = File('${phone.path}/$id')..writeAsStringSync(content);
    return LocalMedia(
      id: id,
      name: name ?? '$id.jpg',
      created: DateTime(2030, 3, 5),
      modified: DateTime(2030, 3, 5),
      file: () async => file,
    );
  }

  Future<BackupReport?> run(List<LocalMedia> media) => runBackup(
    prefs: BackupPrefs(prefs, session),
    backend: backend,
    session: session,
    media: (_) async => media,
    cancel: CancelToken(),
  );

  Future<void> enable() =>
      BackupPrefs(prefs, session).setEnabled(true, includeExisting: true);

  const folder = '/users/me/Phone backup/2030/03';

  test('off by default', () async {
    expect(BackupPrefs(prefs, session).enabled, isFalse);
    expect(await run([photo('a', 'x')]), isNull);
    expect(server.filesUnder('/users/me'), isEmpty);
  });

  test('uploads once, whatever the name, and keeps originals', () async {
    await enable();
    final a = photo('a', 'same content');
    expect((await run([a]))!.uploaded, 1);
    expect(server.readText('$folder/a.jpg'), 'same content');

    final copy = photo('b', 'same content', name: 'renamed.jpg');
    final report = (await run([a, copy]))!;
    expect(report.uploaded, 0);
    expect(report.alreadyThere, 2);
    expect(server.exists('$folder/renamed.jpg'), isFalse);
    expect(File('${phone.path}/a').existsSync(), isTrue);
  });

  test('a new phone does not send the same file again', () async {
    await enable();
    await run([photo('a', 'content')]);
    await prefs.clear();
    await enable();
    expect((await run([photo('other-id', 'content')]))!.uploaded, 0);
  });

  test('recognises a file already there when the index is lost', () async {
    await enable();
    server.putFile('$folder/a.jpg', 'content');
    final report = (await run([photo('a', 'content')]))!;
    expect(report.uploaded, 0);
    expect(server.filesUnder(folder), ['$folder/a.jpg']);
  });

  test('never overwrites a different file with the same name', () async {
    await enable();
    server.putFile('$folder/a.jpg', 'another');
    expect((await run([photo('a', 'content')]))!.uploaded, 1);
    expect(server.readText('$folder/a.jpg'), 'another');
    expect(server.filesUnder(folder), hasLength(2));
  });

  test('resumes after an interruption without duplicate', () async {
    await enable();
    server.dropUploadAfter = 3;
    final a = photo('a', 'long content');
    final first = (await run([a]))!;
    expect(first.uploaded, 0);
    expect(first.stopped, isNotNull);
    expect((await run([a]))!.uploaded, 1);
    expect(server.filesUnder(folder), ['$folder/a.jpg']);
    expect(server.readText('$folder/a.jpg'), 'long content');
  });

  test('respects the quota', () async {
    await enable();
    server.putFile('/users/me/.celeau/member.json', '{"quotaBytes":10}');
    final report = (await run([photo('a', 'far too long for it')]))!;
    expect(report.uploaded, 0);
    expect(report.stopped, contains('quota'));
    expect(server.filesUnder(folder), isEmpty);
  });

  test('only one pass at a time', () async {
    await enable();
    expect(await BackupPrefs(prefs, session).acquireLock(), isTrue);
    expect(await run([photo('a', 'x')]), isNull);
  });

  test('another account on the same phone starts disabled', () async {
    await enable();
    const other = CloudSession(
      server: 'http://127.0.0.1:1',
      username: 'someone',
      role: CloudRole.standard,
      home: '/users/someone',
    );
    expect(BackupPrefs(prefs, other).enabled, isFalse);
  });
}
