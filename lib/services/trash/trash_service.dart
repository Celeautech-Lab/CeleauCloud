/// Per-user trash: `<home>/.trash/<time>_<id>/` holds one deleted item and a
/// small description of where it came from.
library;

import 'dart:convert';

import '../../core/utils/file_names.dart';
import '../cloud/cloud_backend.dart';
import '../cloud/safe_upload.dart';
import '../family/family_layout.dart';

class TrashEntry {
  const TrashEntry({
    required this.folder,
    required this.name,
    required this.originalPath,
    required this.isDir,
    this.size,
    this.deletedAt,
  });

  /// The folder of this entry inside the trash.
  final String folder;
  final String name;
  final String originalPath;
  final bool isDir;
  final int? size;

  /// Null when the description is missing: such an entry is never purged
  /// automatically.
  final DateTime? deletedAt;

  String get storedPath => fbPath.join(folder, name);
}

class TrashService {
  TrashService(this.backend, this.home, {this.checkRestore});

  static const keepFor = Duration(days: 30);
  static const _info = '.trashinfo.json';

  final CloudBackend backend;
  final String home;

  /// Throws when the item does not fit where it is restored (quota).
  final Future<void> Function(FbItem stored, String folder)? checkRestore;

  String get root => fbPath.join(home, '.trash');

  static String _stamp(DateTime t) => t
      .toUtc()
      .toIso8601String()
      .replaceAll(RegExp(r'[-:]'), '')
      .split('.')
      .first;

  static DateTime? _fromStamp(String folderName) {
    final m = RegExp(
      r'^(\d{4})(\d\d)(\d\d)T(\d\d)(\d\d)(\d\d)_',
    ).firstMatch(folderName);
    if (m == null) return null;
    int at(int i) => int.parse(m[i]!);
    return DateTime.utc(at(1), at(2), at(3), at(4), at(5), at(6));
  }

  /// Moves [item] to the trash and returns the entry, for "Undo".
  Future<TrashEntry> moveToTrash(FbItem item) async {
    final path = normalizeFbPath(item.path);
    if (FamilyLayout.isWithinOrEqual(path, root) ||
        FamilyLayout.isWithinOrEqual(root, path) ||
        path == home) {
      throw const CloudException('This folder cannot be moved to the trash.');
    }
    final now = await backend.serverTime();
    final folder = fbPath.join(root, '${_stamp(now)}_${newUploadId()}');
    final entry = TrashEntry(
      folder: folder,
      name: fbPath.basename(path),
      originalPath: path,
      isDir: item.isDir,
      size: item.isDir ? null : item.size,
      deletedAt: now,
    );
    await backend.createFolder(folder);
    // Described first: an interrupted move stays recoverable.
    await backend.writeBytes(
      fbPath.join(folder, _info),
      utf8.encode(
        jsonEncode({
          'originalPath': entry.originalPath,
          'deletedAt': now.toUtc().toIso8601String(),
          'isDir': entry.isDir,
          'size': entry.size,
        }),
      ),
    );
    try {
      await backend.moveTo(path, entry.storedPath);
    } on CloudUnreachableException {
      // The server may still be moving: nothing is cleaned up.
      rethrow;
    } on CloudException {
      await _removeIfEmpty(folder);
      rethrow;
    }
    return entry;
  }

  /// Removes an entry folder only when it holds no data any more.
  Future<void> _removeIfEmpty(String folder) async {
    try {
      final items = (await backend.list(folder)).items;
      if (items.every((i) => i.name == _info)) await backend.delete(folder);
    } on CloudException {
      // An empty leftover folder is harmless.
    }
  }

  Future<TrashEntry?> _read(FbItem folder) async {
    final items = (await backend.list(folder.path)).items;
    final data = items.where((i) => i.name != _info).toList();
    if (data.isEmpty) return null;
    var stored = data.first;
    String? original;
    DateTime? deletedAt;
    try {
      final j =
          jsonDecode(
                utf8.decode(
                  await backend.readBytes(
                    fbPath.join(folder.path, _info),
                    maxBytes: 64 << 10,
                  ),
                ),
              )
              as Map<String, Object?>;
      final path = normalizeFbPath(j['originalPath']! as String);
      final match = data.where((i) => i.name == fbPath.basename(path));
      if (match.isNotEmpty) {
        stored = match.first;
        original = path;
        deletedAt = DateTime.tryParse(j['deletedAt'] as String? ?? '');
      }
    } on CloudUnreachableException {
      rethrow;
    } catch (_) {
      // Damaged or missing description: restorable to the home folder.
    }
    return TrashEntry(
      folder: folder.path,
      name: stored.name,
      originalPath: original ?? fbPath.join(home, stored.name),
      isDir: stored.isDir,
      size: stored.isDir ? null : stored.size,
      deletedAt: deletedAt,
    );
  }

  /// Newest first.
  Future<List<TrashEntry>> list() async {
    final List<FbItem> folders;
    try {
      folders = (await backend.list(root)).items;
    } on CloudException catch (e) {
      if (e.isNotFound) return [];
      rethrow;
    }
    final entries = <TrashEntry>[];
    for (final folder in folders.where((i) => i.isDir)) {
      final entry = await _read(folder);
      if (entry != null) entries.add(entry);
    }
    entries.sort(
      (a, b) => fbPath.basename(b.folder).compareTo(fbPath.basename(a.folder)),
    );
    return entries;
  }

  /// Puts the item back without overwriting anything. Returns where it went.
  Future<String> restore(TrashEntry entry) async {
    var target = entry.originalPath;
    if (FamilyLayout.isWithinOrEqual(root, target)) {
      target = fbPath.join(home, entry.name);
    }
    final parent = fbPath.dirname(target);
    await checkRestore?.call(
      FbItem(
        path: entry.storedPath,
        name: entry.name,
        isDir: entry.isDir,
        size: entry.size,
      ),
      parent,
    );
    if (parent != '/') await backend.createFolder(parent);
    final taken = (await backend.list(parent)).items.map((i) => i.name).toSet();
    final path = fbPath.join(
      parent,
      uniqueFileName(taken, fbPath.basename(target)),
    );
    await backend.moveTo(entry.storedPath, path);
    await _removeIfEmpty(entry.folder);
    return path;
  }

  /// Permanent: only ever removes something inside the trash.
  Future<void> deleteForever(TrashEntry entry) async {
    final folder = normalizeFbPath(entry.folder);
    if (fbPath.dirname(folder) != root) {
      throw const CloudException('Not an item of the trash.');
    }
    await backend.delete(folder);
  }

  Future<void> empty() async {
    for (final entry in await list()) {
      await deleteForever(entry);
    }
  }

  /// Deletes what has been in the trash for more than [keepFor], judged with
  /// the server clock. Both dates of an entry must agree.
  Future<int> purge() async {
    final entries = await list();
    if (entries.isEmpty) return 0;
    final limit = (await backend.serverTime()).subtract(keepFor);
    var count = 0;
    for (final entry in entries) {
      final deleted = entry.deletedAt;
      final stamp = _fromStamp(fbPath.basename(entry.folder));
      if (deleted == null || stamp == null) continue;
      if (deleted.isBefore(limit) && stamp.isBefore(limit)) {
        await deleteForever(entry);
        count++;
      }
    }
    return count;
  }
}
