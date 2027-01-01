/// In-memory imitation of FileBrowser v2.63.23 on loopback, reproducing the
/// behaviours the app relies on: server rules, double decoding of
/// `destination`, resumable uploads written in place, status codes.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:celeau_cloud/services/filebrowser/fb_client.dart';
import 'package:pointycastle/digests/sha256.dart';

class FakeNode {
  FakeNode.dir(this.modified) : isDir = true, bytes = Uint8List(0);
  FakeNode.file(this.bytes, this.modified) : isDir = false;
  final bool isDir;
  Uint8List bytes;
  DateTime modified;
}

class FakeUser {
  FakeUser(this.id, this.username, this.password, this.scope, this.perm,
      this.rules, this.hideDotfiles);

  static const memberPerm = {
    'admin': false, 'execute': false, 'create': true, 'rename': true,
    'modify': true, 'delete': true, 'share': false, 'download': true,
  };
  static const adminPerm = {
    'admin': true, 'execute': true, 'create': true, 'rename': true,
    'modify': true, 'delete': true, 'share': true, 'download': true,
  };

  final int id;
  final String username;
  String password;
  String scope;
  Map<String, bool> perm;
  List<Map<String, Object?>> rules;
  bool hideDotfiles;
  bool lockPassword = false;
}

class _Status implements Exception {
  const _Status(this.code);
  final int code;
}

class _Dropped implements Exception {
  const _Dropped();
}

class FakeFileBrowser {
  /// Size of the pretended disk.
  int diskTotal = 1 << 40;

  /// Public links by hash, as `GET /api/shares` returns them.
  final shares = <String, Map<String, Object?>>{};
  Map<String, Object?>? lastShareBody;
  var _nextShare = 0;

  /// Folder and names of every archive asked for.
  final archiveRequests = <(String, List<String>)>[];
  bool cutArchives = false;

  FakeFileBrowser._(this._server) : _port = _server.port;

  static const adminName = 'owner';
  static const adminPassword = 'owner-password-1';

  HttpServer _server;
  final int _port;
  final Map<String, FakeNode> nodes = {};
  final Map<int, FakeUser> users = {};
  final Map<String, int> _tokens = {};
  final Map<String, int> _uploads = {};
  var _nextUser = 1;
  var _nextToken = 0;

  DateTime Function() now = () => DateTime.now().toUtc();

  /// The next upload chunk stores this many bytes, then the connection drops.
  int? dropUploadAfter;

  /// Deleting a file or folder fails on the server.
  bool refuseDeletes = false;

  static Future<FakeFileBrowser> start() async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final fake = FakeFileBrowser._(server);
    fake.nodes['/'] = FakeNode.dir(fake.now());
    fake.addUser(adminName, adminPassword, perm: FakeUser.adminPerm);
    fake._listen();
    return fake;
  }

  Uri get url => Uri.parse('http://127.0.0.1:$_port');

  FileBrowserClient client(String username, String password) => FileBrowserClient(
    baseUrl: url,
    credentials: () async => FbCredentials(username, password),
    stallTimeout: const Duration(seconds: 2),
  );

  FileBrowserClient adminClient() => client(adminName, adminPassword);

  FakeUser addUser(
    String name,
    String password, {
    String scope = '/',
    Map<String, bool> perm = FakeUser.memberPerm,
    List<Map<String, Object?>> rules = const [],
    bool hideDotfiles = false,
  }) {
    final user = FakeUser(_nextUser++, name, password, scope, {...perm},
        [...rules], hideDotfiles);
    return users[user.id] = user;
  }

  FakeUser? userNamed(String name) =>
      users.values.where((u) => u.username == name).firstOrNull;

  void mkdirs(String path) {
    var current = '';
    for (final part in path.split('/').where((p) => p.isNotEmpty)) {
      current = '$current/$part';
      nodes.putIfAbsent(current, () => FakeNode.dir(now()));
    }
  }

  void putFile(String path, Object content, {DateTime? modified}) {
    mkdirs(_parent(path));
    final bytes = content is String ? utf8.encode(content) : content as List<int>;
    nodes[path] = FakeNode.file(Uint8List.fromList(bytes), modified ?? now());
  }

  bool exists(String path) => nodes.containsKey(path);
  String readText(String path) => utf8.decode(nodes[path]!.bytes);
  List<String> filesUnder(String path) => [
    for (final e in nodes.entries)
      if (!e.value.isDir && _isUnder(path, e.key)) e.key,
  ]..sort();

  /// A restart forgets unfinished uploads; the partial files stay.
  void forgetUploads() => _uploads.clear();
  void forgetSessions() => _tokens.clear();

  Future<void> powerOff() => _server.close(force: true);
  Future<void> powerOn() async {
    _server = await HttpServer.bind(InternetAddress.loopbackIPv4, _port);
    _uploads.clear();
    _listen();
  }

  Future<void> close() => _server.close(force: true);

  void _listen() =>
      _server.listen((r) => unawaited(_serve(r)), onError: (_) {});

  static String _parent(String p) {
    final i = p.lastIndexOf('/');
    return i <= 0 ? '/' : p.substring(0, i);
  }

  static String _base(String p) => p.substring(p.lastIndexOf('/') + 1);
  static bool _isUnder(String dir, String p) =>
      dir == '/' ? p != '/' : p.startsWith('$dir/');
  static String _join(String dir, String name) =>
      dir == '/' ? '/$name' : '$dir/$name';

  static String _clean(String path) {
    final parts = <String>[];
    for (final p in path.split('/')) {
      if (p.isEmpty || p == '.') continue;
      if (p == '..') {
        if (parts.isNotEmpty) parts.removeLast();
        continue;
      }
      parts.add(p);
    }
    return '/${parts.join('/')}';
  }

  static bool allowed(FakeUser user, String path) {
    if (user.hideDotfiles && _base(path).startsWith('.')) return false;
    var result = true;
    for (final rule in user.rules) {
      final p = rule['path']! as String;
      if (p == '/' || path == p || path.startsWith('$p/')) {
        result = rule['allow'] == true;
      }
    }
    return result;
  }

  String _global(FakeUser u, String path) {
    final scope = _clean(u.scope);
    if (scope == '/') return path;
    return path == '/' ? scope : '$scope$path';
  }

  void _check(FakeUser u, String path) {
    if (!allowed(u, path)) throw const _Status(403);
  }

  void _perm(FakeUser u, String perm) {
    if (u.perm[perm] != true) throw const _Status(403);
  }

  FakeUser _auth(HttpRequest r) {
    final user = users[_tokens[r.headers.value('X-Auth')]];
    if (user == null) throw const _Status(401);
    return user;
  }

  String _token(FakeUser user) {
    String b64(Object o) =>
        base64Url.encode(utf8.encode(jsonEncode(o))).replaceAll('=', '');
    final payload = {
      'user': {'id': user.id},
      'exp': now().add(const Duration(hours: 2)).millisecondsSinceEpoch ~/ 1000,
      'n': _nextToken++,
    };
    final token = '${b64({'alg': 'none'})}.${b64(payload)}.sig';
    _tokens[token] = user.id;
    return token;
  }

  static Future<Uint8List> _body(HttpRequest r) async {
    final b = BytesBuilder(copy: false);
    await for (final chunk in r) {
      b.add(chunk);
    }
    return b.takeBytes();
  }

  Future<void> _serve(HttpRequest request) async {
    final response = request.response;
    response.headers.date = now();
    final raw = request.uri.path;
    try {
      if (raw == '/health') {
        response.write('{"status":"OK"}');
      } else if (raw == '/api/login') {
        final json = jsonDecode(utf8.decode(await _body(request))) as Map;
        final user = userNamed(json['username'] as String);
        if (user == null || user.password != json['password']) {
          throw const _Status(403);
        }
        response.write(_token(user));
      } else if (raw == '/api/renew') {
        response.write(_token(_auth(request)));
      } else if (raw == '/api/users' || raw.startsWith('/api/users/')) {
        await _users(request, _auth(request));
      } else if (raw == '/api/shares' || raw.startsWith('/api/share/')) {
        await _share(request, _auth(request), raw);
      } else {
        final user = _auth(request);
        if (raw.startsWith('/api/usage')) {
          _json(request, {'total': diskTotal, 'used': 0});
          await response.close();
          return;
        }
        final match = RegExp(
          r'^/api/(resources/recursive|resources|raw|tus)(/.*)?$',
        ).firstMatch(raw);
        if (match == null) throw const _Status(404);
        final decoded = (match.group(2) ?? '/')
            .split('/')
            .map(Uri.decodeComponent)
            .join('/');
        final path = _clean(decoded);
        switch (match.group(1)) {
          case 'resources/recursive':
            _recursive(request, user, path);
          case 'resources':
            await _resources(request, user, path, decoded.endsWith('/'));
          case 'raw':
            _raw(request, user, path);
          default:
            await _tus(request, user, path);
        }
      }
    } on _Status catch (e) {
      try {
        await request.drain<void>();
      } catch (_) {}
      response.statusCode = e.code;
      response.write('${e.code}');
    } on _Dropped {
      return;
    } catch (_) {
      response.statusCode = 500;
    }
    try {
      await response.close();
    } catch (_) {}
  }

  Future<void> _share(HttpRequest request, FakeUser user, String raw) async {
    _perm(user, 'share');
    _perm(user, 'download');
    final admin = user.perm['admin'] == true;
    if (raw == '/api/shares') {
      _json(request, [
        for (final s in shares.values)
          if (admin || s['userID'] == user.id) s,
      ]);
      return;
    }
    final rest = _clean(
      raw.substring('/api/share'.length).split('/').map(Uri.decodeComponent).join('/'),
    );
    if (request.method == 'DELETE') {
      final share = shares[rest.substring(1)];
      if (share == null) throw const _Status(404);
      if (share['userID'] != user.id && !admin) throw const _Status(403);
      shares.remove(rest.substring(1));
      return;
    }
    final body = jsonDecode(utf8.decode(await _body(request))) as Map<String, Object?>;
    lastShareBody = body;
    if (!nodes.containsKey(_global(user, rest))) throw const _Status(404);
    final expires = int.tryParse('${body['expires']}') ?? 0;
    final unit = body['unit'] == 'days' ? 86400 : 3600;
    final hash = 'hash${_nextShare++}';
    _json(request, shares[hash] = {
      'hash': hash,
      'path': rest,
      'userID': user.id,
      'expire': expires == 0
          ? 0
          : now().millisecondsSinceEpoch ~/ 1000 + expires * unit,
      'hasPassword': '${body['password']}'.isNotEmpty,
    });
  }

  void _json(HttpRequest r, Object? body) {
    r.response
      ..headers.contentType = ContentType.json
      ..write(jsonEncode(body));
  }

  Map<String, Object?> _userJson(FakeUser u, bool withScope) => {
    'id': u.id,
    'username': u.username,
    'scope': withScope ? u.scope : '',
    'perm': u.perm,
    'rules': u.rules,
    'hideDotfiles': u.hideDotfiles,
  };

  Future<void> _users(HttpRequest request, FakeUser me) async {
    final admin = me.perm['admin'] == true;
    final id = request.uri.pathSegments.length > 2
        ? int.tryParse(request.uri.pathSegments[2])
        : null;
    if (id == null) {
      if (!admin) throw const _Status(403);
      if (request.method == 'GET') {
        _json(request, [for (final u in users.values) _userJson(u, true)]);
        return;
      }
      final body = jsonDecode(utf8.decode(await _body(request))) as Map;
      if (body['current_password'] != me.password) throw const _Status(400);
      final data = body['data'] as Map<String, Object?>;
      final password = data['password']! as String;
      if (password.length < 12) throw const _Status(400);
      if (userNamed(data['username']! as String) != null) {
        throw const _Status(500);
      }
      addUser(
        data['username']! as String,
        password,
        scope: data['scope']! as String,
        perm: (data['perm']! as Map).cast<String, bool>(),
        rules: (data['rules']! as List).cast<Map<String, Object?>>(),
        hideDotfiles: data['hideDotfiles']! as bool,
      );
      request.response.statusCode = 201;
      return;
    }
    if (id != me.id && !admin) throw const _Status(403);
    final target = users[id];
    if (target == null) throw const _Status(404);
    if (request.method == 'GET') {
      _json(request, _userJson(target, admin));
      return;
    }
    final body = jsonDecode(utf8.decode(await _body(request))) as Map;
    if (request.method == 'DELETE') {
      if (body['current_password'] != me.password) throw const _Status(400);
      users.remove(id);
      _tokens.removeWhere((_, user) => user == id);
      return;
    }
    final which = (body['which'] as List).cast<String>();
    final data = body['data'] as Map<String, Object?>;
    if (which.any(const {'password', 'scope', 'perm', 'lockPassword'}.contains) &&
        body['current_password'] != me.password) {
      throw const _Status(400);
    }
    if (!admin && which.any((f) => f != 'password' && f != 'hideDotfiles')) {
      throw const _Status(403);
    }
    if (!admin && which.contains('password') && me.lockPassword) {
      throw const _Status(403);
    }
    for (final field in which) {
      switch (field) {
        case 'password':
          final p = data['password']! as String;
          if (p.length < 12) throw const _Status(400);
          target.password = p;
        case 'lockPassword':
          target.lockPassword = data['lockPassword']! as bool;
        case 'scope':
          target.scope = data['scope']! as String;
        case 'perm':
          target.perm = (data['perm']! as Map).cast<String, bool>();
        case 'rules':
          target.rules = (data['rules']! as List).cast<Map<String, Object?>>();
        case 'hideDotfiles':
          target.hideDotfiles = data['hideDotfiles']! as bool;
      }
    }
  }

  Map<String, Object?> _info(String path, FakeNode node) => {
    'path': path,
    'name': _base(path),
    'size': node.isDir ? 4096 : node.bytes.length,
    'modified': node.modified.toIso8601String(),
    'isDir': node.isDir,
  };

  void _recursive(HttpRequest request, FakeUser user, String path) {
    _check(user, path);
    final root = _global(user, path);
    final node = nodes[root];
    if (node == null) throw const _Status(404);
    if (!node.isDir) throw const _Status(400);
    final result = <Map<String, Object?>>[];
    final keys = nodes.keys.where((k) => _isUnder(root, k)).toList()..sort();
    for (final key in keys) {
      final suffix = root == '/' ? key : key.substring(root.length);
      final relative = path == '/' ? suffix : '$path$suffix';
      var visible = true;
      for (var w = relative; w != path && w != '/'; w = _parent(w)) {
        if (!allowed(user, w)) visible = false;
      }
      if (visible) result.add(_info(relative, nodes[key]!));
    }
    _json(request, result);
  }

  Future<void> _resources(
    HttpRequest request,
    FakeUser user,
    String path,
    bool isDirRequest,
  ) async {
    final global = _global(user, path);
    final query = request.uri.queryParameters;
    switch (request.method) {
      case 'GET':
        _check(user, path);
        final node = nodes[global];
        if (node == null) throw const _Status(404);
        final info = _info(path, node);
        if (node.isDir) {
          info['items'] = [
            for (final child in nodes.keys.where(
              (k) => k != '/' && _parent(k) == global,
            ))
              if (allowed(user, _join(path, _base(child))))
                _info(_join(path, _base(child)), nodes[child]!),
          ];
        }
        if (query['checksum'] == 'sha256' && !node.isDir) {
          info['checksums'] = {
            'sha256': SHA256Digest()
                .process(node.bytes)
                .map((b) => b.toRadixString(16).padLeft(2, '0'))
                .join(),
          };
        }
        _json(request, info);
      case 'POST':
        _perm(user, 'create');
        _check(user, path);
        final bytes = await _body(request);
        if (isDirRequest) {
          if (nodes[global]?.isDir == false) throw const _Status(409);
          mkdirs(global);
        } else {
          if (nodes.containsKey(global)) {
            if (query['override'] != 'true') throw const _Status(409);
            _perm(user, 'modify');
          }
          putFile(global, bytes);
        }
      case 'PATCH':
        await _body(request);
        final action = query['action'];
        _perm(user, action == 'copy' ? 'create' : 'rename');
        // Decoded a second time, like the real server.
        final destination = _clean(Uri.decodeComponent(query['destination']!));
        _check(user, path);
        _check(user, destination);
        if (path == '/' || destination == '/') throw const _Status(403);
        var to = _global(user, destination);
        if (!nodes.containsKey(global)) throw const _Status(404);
        if (to == global || _isUnder(global, to)) throw const _Status(400);
        if (nodes.containsKey(to)) {
          if (query['rename'] != 'true') throw const _Status(409);
          final dot = to.lastIndexOf('.');
          to = dot > to.lastIndexOf('/')
              ? '${to.substring(0, dot)}(1)${to.substring(dot)}'
              : '$to(1)';
        }
        final moved = nodes.keys
            .where((k) => k == global || _isUnder(global, k))
            .toList();
        for (final key in moved) {
          _check(user, '$destination${key.substring(global.length)}');
        }
        mkdirs(_parent(to));
        for (final key in moved) {
          final node = nodes[key]!;
          final target = '$to${key.substring(global.length)}';
          if (action == 'copy') {
            nodes[target] = node.isDir
                ? FakeNode.dir(now())
                : FakeNode.file(Uint8List.fromList(node.bytes), now());
          } else {
            nodes[target] = node;
            nodes.remove(key);
          }
        }
      case 'DELETE':
        _perm(user, 'delete');
        _check(user, path);
        if (path == '/' || refuseDeletes) throw const _Status(403);
        if (!nodes.containsKey(global)) throw const _Status(404);
        nodes.removeWhere((k, _) => k == global || _isUnder(global, k));
        request.response.statusCode = 204;
      default:
        throw const _Status(405);
    }
  }

  void _raw(HttpRequest request, FakeUser user, String path) {
    _check(user, path);
    final node = nodes[_global(user, path)];
    if (node == null) throw const _Status(404);
    if (node.isDir) {
      // Like the server: the query is decoded, split on commas, then every
      // name is decoded again.
      final files = (request.uri.queryParameters['files'] ?? '')
          .split(',')
          .map((n) => Uri.decodeQueryComponent(n.replaceAll('+', '%2B')))
          .toList();
      archiveRequests.add((path, files));
      // An empty archive: only the end record.
      final zip = [0x50, 0x4b, 0x05, 0x06, ...List.filled(18, 0)];
      request.response.add(cutArchives ? zip.sublist(0, 10) : zip);
      return;
    }
    request.response
      ..contentLength = node.bytes.length
      ..add(node.bytes);
  }

  Future<void> _tus(HttpRequest request, FakeUser user, String path) async {
    final global = _global(user, path);
    _check(user, path);
    final key = '${user.id}:$global';
    switch (request.method) {
      case 'POST':
        await _body(request);
        _perm(user, 'create');
        if (nodes.containsKey(global)) {
          if (request.uri.queryParameters['override'] != 'true') {
            throw const _Status(409);
          }
          _perm(user, 'modify');
        }
        putFile(global, const <int>[]);
        _uploads[key] = int.parse(request.headers.value('Upload-Length')!);
        request.response.statusCode = 201;
      case 'HEAD':
        final length = _uploads[key];
        final node = nodes[global];
        if (length == null || node == null) throw const _Status(404);
        request.response.headers.set('Upload-Offset', '${node.bytes.length}');
      case 'PATCH':
        final length = _uploads[key];
        final node = nodes[global];
        if (length == null || node == null) throw const _Status(404);
        if (request.headers.value('Content-Type') !=
            'application/offset+octet-stream') {
          throw const _Status(415);
        }
        if (int.parse(request.headers.value('Upload-Offset')!) !=
            node.bytes.length) {
          throw const _Status(409);
        }
        final bytes = await _body(request);
        final drop = dropUploadAfter;
        if (drop != null) {
          dropUploadAfter = null;
          node.bytes = Uint8List.fromList([...node.bytes, ...bytes.take(drop)]);
          (await request.response.detachSocket(writeHeaders: false)).destroy();
          throw const _Dropped();
        }
        if (node.bytes.length + bytes.length > length) {
          throw const _Status(413);
        }
        node
          ..bytes = Uint8List.fromList([...node.bytes, ...bytes])
          ..modified = now();
        if (node.bytes.length == length) _uploads.remove(key);
        request.response
          ..statusCode = 204
          ..headers.set('Upload-Offset', '${node.bytes.length}');
      default:
        throw const _Status(405);
    }
  }
}
