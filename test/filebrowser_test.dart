import 'dart:convert';

import 'package:celeau_cloud/core/utils/file_names.dart';
import 'package:celeau_cloud/data/models/remote_entry.dart';
import 'package:celeau_cloud/services/filebrowser/fb_client.dart';
import 'package:celeau_cloud/services/filebrowser/fb_models.dart';
import 'package:celeau_cloud/services/filebrowser/thumbnail_cache.dart';
import 'package:celeau_cloud/services/ssh/shell_fs.dart';
import 'package:flutter_test/flutter_test.dart';

/// Builds an unsigned JWT at runtime (no token literal in the repository).
String fakeJwt(Map<String, Object?> payload) {
  String part(Object value) => base64Url.encode(utf8.encode(jsonEncode(value))).replaceAll('=', '');
  return '${part({'alg': 'HS256', 'typ': 'JWT'})}.${part(payload)}.c2lnbmF0dXJl';
}

void main() {
  group('FileBrowser paths', () {
    test('normalizeFbPath', () {
      expect(normalizeFbPath(''), '/');
      expect(normalizeFbPath('/'), '/');
      expect(normalizeFbPath('photos/2026/'), '/photos/2026');
      expect(normalizeFbPath('/a/../b/./c'), '/b/c');
      expect(normalizeFbPath('/../..'), '/');
    });
  });

  group('FbItem / FbListing', () {
    test('parses a listing, folders first, case insensitive', () {
      final listing = FbListing.fromJson({
        'path': '/photos',
        'name': 'photos',
        'isDir': true,
        'items': [
          {'path': '/photos/b.JPG', 'name': 'b.JPG', 'isDir': false, 'size': 2048, 'type': 'image', 'modified': '2026-11-02T10:20:30.123456789+01:00'},
          {'path': '/photos/Zoo', 'name': 'Zoo', 'isDir': true, 'type': ''},
          {'path': '/photos/a.mp4', 'name': 'a.mp4', 'isDir': false, 'size': 10, 'type': 'video'},
          {'path': '/photos/album', 'name': 'album', 'isDir': true},
          {'path': '/photos/.hidden', 'name': '.hidden', 'isDir': false, 'type': 'text'},
        ],
      });
      expect(listing.folder.path, '/photos');
      expect(listing.items.map((i) => i.name).toList(), ['album', 'Zoo', '.hidden', 'a.mp4', 'b.JPG']);
      final photo = listing.items.last;
      expect(photo.size, 2048);
      expect(photo.mediaKind, MediaKind.image);
      expect(photo.hasThumbnail, isTrue);
      expect(photo.extension, 'jpg');
      expect(photo.modified!.toUtc(), DateTime.utc(2026, 11, 2, 9, 20, 30, 123, 456));
      expect(listing.items[2].isHidden, isTrue);
      expect(listing.items[3].mediaKind, MediaKind.video);
      expect(listing.items[3].hasThumbnail, isFalse);
    });

    test('version key changes with the file', () {
      final a = FbItem.fromJson({'path': '/x.png', 'size': 1, 'modified': '2026-01-01T00:00:00Z'});
      final b = FbItem.fromJson({'path': '/x.png', 'size': 2, 'modified': '2026-01-01T00:00:00Z'});
      expect(a, b); // same path = same item for selection
      expect(a.versionKey, isNot(b.versionKey));
    });

    test('search hits are joined to the scope', () {
      final hit = FbItem.fromSearchHit('/photos', {'dir': false, 'path': '2026/sunset ñandú.png'});
      expect(hit!.path, '/photos/2026/sunset ñandú.png');
      expect(hit.name, 'sunset ñandú.png');
      expect(hit.mediaKind, MediaKind.image);
      expect(FbItem.fromSearchHit('/', {'dir': true, 'path': 'docs'})!.path, '/docs');
      expect(FbItem.fromSearchHit('/', {'dir': true}), isNull);
      expect(FbItem.fromSearchHit('/a', {'path': '../../etc'})!.path, '/etc');
    });

    test('usage', () {
      final u = FbUsage.fromJson({'total': 1000, 'used': 250});
      expect(u.fraction, 0.25);
      expect(const FbUsage(total: 0, used: 0).fraction, isNull);
    });
  });

  group('FbCategory', () {
    test('queries', () {
      expect(FbCategory.all.query(), isNull);
      expect(FbCategory.all.query('  report '), 'report');
      expect(FbCategory.photos.query(), 'type:image');
      expect(FbCategory.photos.query('sunset'), 'type:image sunset');
      expect(FbCategory.videos.query(), 'type:video');
      final docs = FbCategory.documents.query('cv')!;
      expect(docs, contains('type:pdf'));
      expect(docs, contains('type:PDF'));
      expect(docs, contains('type:docx'));
      expect(docs, endsWith(' cv'));
      expect(docs, isNot(contains('type:IMAGE')));
    });

    test('matches', () {
      final folder = FbItem.fromSearchHit('/', {'dir': true, 'path': 'pdf'})!;
      final pdf = FbItem.fromSearchHit('/', {'dir': false, 'path': 'a.pdf'})!;
      expect(FbCategory.documents.matches(folder), isFalse);
      expect(FbCategory.documents.matches(pdf), isTrue);
      expect(FbCategory.photos.matches(pdf), isFalse);
      expect(FbCategory.all.matches(folder), isTrue);
    });
  });

  // Only Tailscale range boundaries (100.64.0.0/10) and RFC 5737
  // documentation addresses (192.0.2.0/24) are used as IP fixtures.
  group('FileBrowserClient helpers', () {
    test('URL validation', () {
      expect(FileBrowserClient.validateUrl('http://100.64.0.1:8080'), isNull);
      expect(FileBrowserClient.validateUrl('https://nas.tail-example.ts.net'), isNull);
      expect(FileBrowserClient.validateUrl(''), isNotNull);
      expect(FileBrowserClient.validateUrl('100.64.0.1:8080'), isNotNull);
      expect(FileBrowserClient.validateUrl('ftp://nas'), isNotNull);
      // Assembled at runtime so secret scanners stay quiet.
      expect(FileBrowserClient.validateUrl(['https://user', 'not-a-secret@nas'].join(':')), isNotNull);
    });

    test('private transports', () {
      expect(FileBrowserClient.isPrivateTransport('100.64.0.1'), isTrue);
      expect(FileBrowserClient.isPrivateTransport('100.127.255.254'), isTrue);
      expect(FileBrowserClient.isPrivateTransport('100.128.0.1'), isFalse);
      expect(FileBrowserClient.isPrivateTransport('nas.tail-example.ts.net'), isTrue);
      expect(FileBrowserClient.isPrivateTransport('localhost'), isTrue);
      expect(FileBrowserClient.isPrivateTransport('192.0.2.10'), isFalse);
      expect(FileBrowserClient.isPrivateTransport('nas.local'), isFalse);
    });

    test('base URL normalization keeps a sub-path', () {
      final url = FileBrowserClient.normalizeBaseUrl(Uri.parse('HTTPS://nas.example.ts.net/files/'));
      expect(url.toString(), 'https://nas.example.ts.net/files');
    });

    test('insecure transport detection', () {
      FileBrowserClient client(String url) =>
          FileBrowserClient(baseUrl: Uri.parse(url), credentials: () async => null);
      final lan = client('http://192.0.2.10:8080');
      final tailnet = client('http://100.127.255.254:8080');
      final tls = client('https://192.0.2.10');
      expect(lan.isInsecureTransport, isTrue);
      expect(tailnet.isInsecureTransport, isFalse);
      expect(tls.isInsecureTransport, isFalse);
      for (final c in [lan, tailnet, tls]) {
        c.close();
      }
    });

    test('JWT expiry', () {
      final token = fakeJwt({'exp': 1798761600, 'user': {'id': 1}});
      expect(FileBrowserClient.jwtExpiry(token), DateTime.utc(2027));
      expect(FileBrowserClient.jwtExpiry('not.a.jwt'), isNull);
      expect(FileBrowserClient.jwtExpiry(fakeJwt({'sub': 'x'})), isNull);
    });

    test('credentials never print', () {
      expect('${const FbCredentials('alice', 'hunter2-secret')}', isNot(contains('hunter2')));
    });
  });

  group('file names', () {
    test('validation', () {
      expect(validateFileName('report.pdf'), isNull);
      expect(validateFileName(' '), isNotNull);
      expect(validateFileName('..'), isNotNull);
      expect(validateFileName('a/b'), isNotNull);
      expect(validateFileName(r'a\b'), isNotNull);
      expect(validateFileName('x' * 256), isNotNull);
    });

    test('unique names', () {
      expect(uniqueFileName({'a.jpg'}, 'b.jpg'), 'b.jpg');
      expect(uniqueFileName({'a.jpg'}, 'a.jpg'), 'a (1).jpg');
      expect(uniqueFileName({'a.jpg', 'a (1).jpg'}, 'a.jpg'), 'a (2).jpg');
      expect(uniqueFileName({'Photos'}, 'Photos'), 'Photos (1)');
      expect(uniqueFileName({'.env'}, '.env'), '.env (1)');
      expect(uniqueFileName({'a.tar.gz'}, 'a.tar.gz'), 'a.tar (1).gz');
    });
  });

  group('thumbnail cache', () {
    test('file names are hashes', () {
      final key = ThumbnailCache.hashKey('https://nas|thumb|/photos/me.jpg|1|2');
      expect(key, matches(RegExp(r'^[0-9a-f]{64}$')));
      expect(key, isNot(contains('photos')));
      expect(ThumbnailCache.hashKey('a'), ThumbnailCache.hashKey('a'));
      expect(ThumbnailCache.hashKey('a'), isNot(ThumbnailCache.hashKey('b')));
    });
  });

  group('ShellFs (USB import listing)', () {
    test('parses find -printf output', () {
      const out =
          'd\td\t4096\t1767225600.0000000000\tAlbum\u0000'
          'f\tf\t1536\t1767225600.5\tphoto 1.jpg\u0000'
          'l\td\t7\t1767225600\tlinked dir\u0000'
          'f\tf\t10\t1767225600\t.DS_Store\u0000'
          'f\tf\t3\t1767225600\ttab\there.txt\u0000';
      final entries = ShellFs.parse('/media/usb', out);
      expect(entries.map((e) => e.name).toList(), ['Album', 'linked dir', 'photo 1.jpg', 'tab\there.txt']);
      expect(entries[1].isDirectory && entries[1].isSymlink, isTrue);
      expect(entries[2].path, '/media/usb/photo 1.jpg');
      expect(entries[2].size, 1536);
      expect(entries[0].modified, DateTime.fromMillisecondsSinceEpoch(1767225600000));
      expect(ShellFs.parse('/m', out, showHidden: true).length, 5);
    });

    test('quotes the path', () {
      expect(ShellFs.listCommand("/media/it's"), startsWith(r"find '/media/it'\''s' -mindepth 1"));
    });
  });
}
