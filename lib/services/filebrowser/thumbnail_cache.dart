import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:path/path.dart' as p;
import 'package:pointycastle/digests/sha256.dart';

import '../cloud/cloud_backend.dart';


/// Two-level cache for server-generated previews.
///
/// * Memory: small LRU for instant scrolling.
/// * Disk: the app's private cache directory (never shared or external
///   storage, excluded from backups, private to the user on Linux). File
///   names are SHA-256 hashes, so the cache reveals no file name or path.
///   Total size is capped and the user can clear it in Settings.
class ThumbnailCache {
  ThumbnailCache({
    required this.directory,
    this.maxDiskBytes = 200 << 20,
    this.maxMemoryEntries = 400,
  });

  /// Resolves the cache folder (lazily: path_provider needs the engine).
  final Future<Directory> Function() directory;
  final int maxDiskBytes;
  final int maxMemoryEntries;

  final LinkedHashMap<String, Uint8List> _memory = LinkedHashMap();
  Directory? _dir;
  int _writesSinceTrim = 0;

  static String hashKey(String key) {
    final digest = SHA256Digest().process(Uint8List.fromList(utf8.encode(key)));
    return digest.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
  }

  Future<Directory> _folder() async {
    final existing = _dir;
    if (existing != null) return existing;
    final dir = await directory();
    await dir.create(recursive: true);
    if (Platform.isLinux || Platform.isMacOS) {
      try {
        await Process.run('chmod', ['700', dir.path]);
      } catch (_) {}
    }
    _dir = dir;
    unawaited(_trim());
    return dir;
  }

  Uint8List? peek(String key) {
    final hit = _memory.remove(key);
    if (hit != null) _memory[key] = hit;
    return hit;
  }

  Future<Uint8List?> get(String key) async {
    final hit = peek(key);
    if (hit != null) return hit;
    try {
      final file = File(p.join((await _folder()).path, hashKey(key)));
      if (!await file.exists()) return null;
      final bytes = await file.readAsBytes();
      _remember(key, bytes);
      unawaited(file.setLastModified(DateTime.now()).catchError((Object _) {}));
      return bytes;
    } catch (_) {
      return null;
    }
  }

  Future<void> put(String key, Uint8List bytes) async {
    _remember(key, bytes);
    try {
      final dir = await _folder();
      final name = hashKey(key);
      final tmp = File(p.join(dir.path, '$name.tmp'));
      await tmp.writeAsBytes(bytes, flush: true);
      await tmp.rename(p.join(dir.path, name));
      if (++_writesSinceTrim >= 50) {
        _writesSinceTrim = 0;
        unawaited(_trim());
      }
    } catch (_) {
      // Disk cache is best effort.
    }
  }

  void _remember(String key, Uint8List bytes) {
    _memory.remove(key);
    _memory[key] = bytes;
    while (_memory.length > maxMemoryEntries) {
      _memory.remove(_memory.keys.first);
    }
  }

  /// Deletes the least recently used files above the size cap.
  Future<void> _trim() async {
    try {
      final dir = _dir;
      if (dir == null || !await dir.exists()) return;
      final files = <(File, int, DateTime)>[];
      var total = 0;
      await for (final e in dir.list()) {
        if (e is File) {
          final stat = await e.stat();
          files.add((e, stat.size, stat.modified));
          total += stat.size;
        }
      }
      if (total <= maxDiskBytes) return;
      files.sort((a, b) => a.$3.compareTo(b.$3));
      final target = (maxDiskBytes * 0.8).round();
      for (final (file, size, _) in files) {
        if (total <= target) break;
        try {
          await file.delete();
          total -= size;
        } catch (_) {}
      }
    } catch (_) {}
  }

  Future<int> diskUsage() async {
    try {
      final dir = await _folder();
      var total = 0;
      await for (final e in dir.list()) {
        if (e is File) total += await e.length();
      }
      return total;
    } catch (_) {
      return 0;
    }
  }

  Future<void> clear() async {
    _memory.clear();
    try {
      final dir = await directory();
      if (await dir.exists()) await dir.delete(recursive: true);
    } catch (_) {}
    _dir = null;
  }
}

/// Fetches previews through [client], at most [maxConcurrent] at a time (so
/// a fast scroll over Tailscale does not open hundreds of requests).
///
/// * Identical in-flight requests are shared.
/// * Waiting requests are served newest first: what is on screen now loads
///   before what was scrolled past.
/// * A request whose widgets are all gone ([stillNeeded] false) is dropped
///   before it reaches the network.
class FbThumbnailLoader {
  FbThumbnailLoader({
    required this.client,
    required this.cache,
    required this.namespace,
    this.maxConcurrent = 6,
  });

  final CloudBackend client;
  final ThumbnailCache cache;

  /// Server URL: thumbnails of different servers never mix. (The cache is
  /// cleared when the account changes.)
  final String namespace;
  final int maxConcurrent;

  int _running = 0;
  final List<Completer<void>> _waiting = [];
  final Map<String, Future<Uint8List?>> _inFlight = {};
  final Map<String, List<bool Function()>> _interest = {};

  String keyFor(FbItem item, {bool big = false}) =>
      '$namespace|${big ? 'big' : 'thumb'}|${item.versionKey}';

  Uint8List? cached(FbItem item, {bool big = false}) => cache.peek(keyFor(item, big: big));

  Future<Uint8List?> load(FbItem item, {bool big = false, bool Function()? stillNeeded}) {
    if (!item.hasThumbnail) return Future.value();
    final key = keyFor(item, big: big);
    (_interest[key] ??= []).add(stillNeeded ?? () => true);
    return _inFlight[key] ??= _load(item, key, big).whenComplete(() {
      _inFlight.remove(key);
      _interest.remove(key);
    });
  }

  bool _wanted(String key) => _interest[key]?.any((f) => f()) ?? false;

  Future<Uint8List?> _load(FbItem item, String key, bool big) async {
    final hit = await cache.get(key);
    if (hit != null) return hit;
    await _acquire();
    try {
      if (!_wanted(key)) return null;
      final bytes = await client.preview(
        item.path,
        big: big,
        maxBytes: big ? 40 << 20 : 4 << 20,
      );
      if (bytes != null && bytes.isNotEmpty) await cache.put(key, bytes);
      return bytes;
    } finally {
      _release();
    }
  }

  Future<void> _acquire() async {
    if (_running < maxConcurrent) {
      _running++;
      return;
    }
    final waiter = Completer<void>();
    _waiting.add(waiter);
    await waiter.future;
  }

  void _release() {
    if (_waiting.isNotEmpty) {
      _waiting.removeLast().complete();
    } else {
      _running--;
    }
  }
}
