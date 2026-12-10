/// Looks for a newer GitHub release and downloads it, checking its SHA-256
/// against the list published by CI. Nothing is installed from here.
library;

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:pointycastle/digests/sha256.dart';

import '../../core/utils/cancel_token.dart';

const checksumFileName = 'SHA256SUMS.txt';

class UpdateException implements Exception {
  const UpdateException(this.message);
  final String message;

  @override
  String toString() => message;
}

/// Compares `v3.1.0`, `3.1.0+7` or `3.1.0-beta.2`. Positive when [a] is newer;
/// null when one of them is not a version.
int? compareVersions(String a, String b) {
  final pattern = RegExp(
    r'^v?(\d+)\.(\d+)\.(\d+)(?:-([0-9A-Za-z.-]+))?(?:\+[0-9A-Za-z.-]+)?$',
  );
  final x = pattern.firstMatch(a.trim());
  final y = pattern.firstMatch(b.trim());
  if (x == null || y == null) return null;
  for (var i = 1; i <= 3; i++) {
    final diff = int.parse(x[i]!).compareTo(int.parse(y[i]!));
    if (diff != 0) return diff;
  }
  final p = x[4], q = y[4];
  if (p == null || q == null) {
    // 1.0.0 comes after 1.0.0-beta.
    return p == q ? 0 : (p == null ? 1 : -1);
  }
  final left = p.split('.'), right = q.split('.');
  for (var i = 0; i < left.length && i < right.length; i++) {
    final m = int.tryParse(left[i]), n = int.tryParse(right[i]);
    final diff = m != null && n != null
        ? m.compareTo(n)
        : left[i].compareTo(right[i]);
    if (diff != 0) return diff.sign;
  }
  return left.length.compareTo(right.length);
}

class ReleaseAsset {
  const ReleaseAsset(this.name, this.url);
  final String name;
  final Uri url;
}

class Release {
  const Release({
    required this.tag,
    required this.notes,
    required this.page,
    required this.assets,
  });

  final String tag;
  final String notes;
  final Uri page;
  final List<ReleaseAsset> assets;

  ReleaseAsset? asset(String suffix) =>
      assets.where((a) => a.name.endsWith(suffix)).firstOrNull;

  factory Release.fromJson(Map<String, Object?> j) => Release(
    tag: j['tag_name']! as String,
    notes: j['body'] as String? ?? '',
    page: Uri.parse(j['html_url']! as String),
    assets: [
      for (final a in (j['assets'] as List? ?? const []).cast<Map<String, Object?>>())
        ReleaseAsset(
          a['name'] as String,
          Uri.parse(a['browser_download_url'] as String),
        ),
    ],
  );
}

/// The digest of [fileName] in a `sha256sum` listing.
String? checksumFor(String listing, String fileName) {
  for (final line in const LineSplitter().convert(listing)) {
    final m = RegExp(r'^([0-9a-fA-F]{64}) [ *](.+)$').firstMatch(line.trim());
    if (m != null && m[2] == fileName) return m[1]!.toLowerCase();
  }
  return null;
}

class UpdateService {
  UpdateService({
    required this.repository,
    Uri? api,
    this.requireHttps = true,
  }) : api = api ?? Uri.parse('https://api.github.com');

  /// `owner/name` on GitHub.
  final String repository;
  final Uri api;

  /// Only tests on loopback turn this off.
  final bool requireHttps;

  static const _timeout = Duration(seconds: 20);

  Future<HttpClientResponse> _get(HttpClient client, Uri url) async {
    if (requireHttps && url.scheme != 'https') {
      throw const UpdateException('Refusing an unencrypted download.');
    }
    final request = await client.getUrl(url).timeout(_timeout);
    request.headers.set(HttpHeaders.userAgentHeader, 'CeleauCloud');
    final response = await request.close().timeout(_timeout);
    if (requireHttps &&
        response.redirects.any((r) => r.location.scheme == 'http')) {
      throw const UpdateException('Refusing an unencrypted download.');
    }
    return response;
  }

  /// The latest stable release if it is newer than [current], else null.
  Future<Release?> newerThan(String current) async {
    final client = HttpClient()..connectionTimeout = _timeout;
    try {
      final response = await _get(
        client,
        api.replace(path: '/repos/$repository/releases/latest'),
      );
      if (response.statusCode == 404) {
        await response.drain<void>();
        // GitHub also answers 404 for a private repository: only call it
        // "no stable release yet" when the repository itself is visible.
        final repo = await _get(
          client,
          api.replace(path: '/repos/$repository'),
        );
        await repo.drain<void>();
        if (repo.statusCode == 200) return null;
        throw const UpdateException(
          'Unable to check for updates: the release page is private or '
          'unavailable.',
        );
      }
      if (response.statusCode != 200) {
        throw UpdateException(
          'Unable to check for updates (GitHub answered '
          '${response.statusCode}).',
        );
      }
      final body = await utf8.decoder.bind(response).join().timeout(_timeout);
      final release = Release.fromJson(
        jsonDecode(body) as Map<String, Object?>,
      );
      return (compareVersions(release.tag, current) ?? 0) > 0 ? release : null;
    } on UpdateException {
      rethrow;
    } catch (_) {
      throw const UpdateException('Could not check for updates.');
    } finally {
      client.close(force: true);
    }
  }

  /// Downloads [asset] into [folder]. The file is kept only when its SHA-256
  /// is the one published with the release.
  Future<File> download(
    Release release,
    ReleaseAsset asset,
    Directory folder, {
    void Function(int received, int total)? onProgress,
    CancelToken? cancel,
  }) async {
    if (asset.name.contains(RegExp(r'[\\/]')) || asset.name.startsWith('.')) {
      throw const UpdateException('Unexpected file name in the release.');
    }
    final sums = release.assets
        .where((a) => a.name == checksumFileName)
        .firstOrNull;
    if (sums == null) {
      throw const UpdateException(
        'This release publishes no checksum: it cannot be verified.',
      );
    }
    final client = HttpClient()..connectionTimeout = _timeout;
    final file = File('${folder.path}${Platform.pathSeparator}${asset.name}');
    try {
      final list = await _get(client, sums.url);
      if (list.statusCode != 200) {
        throw const UpdateException('The checksum list cannot be downloaded.');
      }
      final expected = checksumFor(
        await utf8.decoder.bind(list).join().timeout(_timeout),
        asset.name,
      );
      if (expected == null) {
        throw const UpdateException('No checksum for this file.');
      }
      final response = await _get(client, asset.url);
      if (response.statusCode != 200) {
        throw UpdateException('Download failed (${response.statusCode}).');
      }
      await folder.create(recursive: true);
      final digest = SHA256Digest();
      final sink = file.openWrite();
      var received = 0;
      try {
        await for (final chunk in response.timeout(_timeout)) {
          cancel?.throwIfCancelled();
          final bytes = chunk is Uint8List ? chunk : Uint8List.fromList(chunk);
          digest.update(bytes, 0, bytes.length);
          sink.add(bytes);
          received += bytes.length;
          onProgress?.call(received, response.contentLength);
        }
      } finally {
        await sink.close();
      }
      final out = Uint8List(digest.digestSize);
      digest.doFinal(out, 0);
      final actual = out.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
      if (actual != expected) {
        throw const UpdateException(
          'The downloaded file does not match its checksum. It was deleted.',
        );
      }
      return file;
    } catch (e) {
      if (await file.exists()) await file.delete();
      if (e is UpdateException || e is TransferCancelled) rethrow;
      throw const UpdateException('The download failed.');
    } finally {
      client.close(force: true);
    }
  }
}
