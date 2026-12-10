/// Per-user history of replaced files: `<home>/.versions/<relative path>/`
/// holds `<date>_<name>` (the old content) and `<date>_<name>.json` (what it
/// was). Only replacements made from the app are kept: a file changed by other
/// means (a sync client, a WebDAV tool...) has no history.
///
/// Private by construction: it lives in the user's own folder, which the
/// server rules and the app never show to anyone else, the administrator
/// included. It counts toward the quota, is purged with the trash, and is
/// neither shared by link nor copied by the USB backup.
library;

import 'dart:convert';

import '../cloud/cloud_backend.dart';
import '../family/family_layout.dart';

/// Defaults; the user can change both in Settings.
const defaultMaxVersions = 5;
const defaultKeepVersionsDays = 30;

class FileVersion {
  const FileVersion({
    required this.path,
    required this.name,
    required this.originalPath,
    required this.replacedAt,
    this.size,
    this.device = '',
  });

  /// Where the old content is stored.
  final String path;

  /// Stored name: `<date>_<name>`.
  final String name;
  final String originalPath;
  final DateTime? replacedAt;
  final int? size;

  /// What replaced it (the platform of the device).
  final String device;

  String get info => '$path.json';
}

class VersionService {
  VersionService(
    this.backend,
    this.home, {
    this.maxVersions = defaultMaxVersions,
    this.keepDays = defaultKeepVersionsDays,
  });

  final CloudBackend backend;
  final String home;
  final int maxVersions;
  final int keepDays;

  String get root => fbPath.join(home, '.versions');

  static final _stored = RegExp(r'^(\d{8}T\d{6})(?:-\d+)?_(.+)$');

  static String _stamp(DateTime t) => t
      .toUtc()
      .toIso8601String()
      .replaceAll(RegExp(r'[-:]'), '')
      .split('.')
      .first;

  static DateTime? _fromStamp(String stamp) {
    final m = RegExp(
      r'^(\d{4})(\d\d)(\d\d)T(\d\d)(\d\d)(\d\d)$',
    ).firstMatch(stamp);
    if (m == null) return null;
    int at(int i) => int.parse(m[i]!);
    return DateTime.utc(at(1), at(2), at(3), at(4), at(5), at(6));
  }

  /// Folder of the history of [path], which must be a file of this home.
  String folderOf(String path) {
    final p = normalizeFbPath(path);
    if (!fbPath.isWithin(home, p) || FamilyLayout.isAppPath(p)) {
      throw const CloudException('This file has no version history.');
    }
    return '$root${p.substring(home.length)}';
  }

  /// Newest first. A file without history is an empty list.
  Future<List<FileVersion>> list(String path) async {
    final folder = folderOf(path);
    final List<FbItem> items;
    try {
      items = (await backend.list(folder)).items;
    } on CloudException catch (e) {
      if (e.isNotFound) return [];
      rethrow;
    }
    final names = {for (final i in items) i.name};
    final versions = <FileVersion>[];
    for (final item in items) {
      if (item.isDir) continue;
      final m = _stored.firstMatch(item.name);
      if (m == null) continue;
      final hasInfo = names.contains('${item.name}.json');
      // A description file is not a version of its own.
      if (!hasInfo && item.name.endsWith('.json') && _isInfoOf(item.name, names)) {
        continue;
      }
      var at = _fromStamp(m[1]!);
      var device = '';
      if (hasInfo) {
        try {
          final j =
              jsonDecode(
                    utf8.decode(
                      await backend.readBytes(
                        fbPath.join(folder, '${item.name}.json'),
                        maxBytes: 64 << 10,
                      ),
                    ),
                  )
                  as Map<String, Object?>;
          at = DateTime.tryParse(j['replacedAt'] as String? ?? '') ?? at;
          device = (j['device'] as String?) ?? '';
        } on CloudUnreachableException {
          rethrow;
        } catch (_) {
          // Damaged description: the date of the name stands.
        }
      }
      versions.add(
        FileVersion(
          path: fbPath.join(folder, item.name),
          name: item.name,
          originalPath: normalizeFbPath(path),
          replacedAt: at,
          size: item.size,
          device: device,
        ),
      );
    }
    versions.sort((a, b) => b.name.compareTo(a.name));
    return versions;
  }

  bool _isInfoOf(String name, Set<String> names) =>
      name.length > 5 && names.contains(name.substring(0, name.length - 5));

  /// Moves the current content of [file] into its history and returns it. The
  /// file no longer exists at its path afterwards: the caller puts the new
  /// content there.
  Future<FileVersion> keep(FbItem file, {String device = ''}) async {
    if (file.isDir) throw const CloudException('Only files have versions.');
    final folder = folderOf(file.path);
    final now = await backend.serverTime();
    await backend.createFolder(folder);
    final taken = (await backend.list(folder)).items.map((i) => i.name).toSet();
    var stamp = _stamp(now);
    var n = 1;
    while (taken.contains('${stamp}_${file.name}')) {
      stamp = '${_stamp(now)}-${++n}';
    }
    final stored = '${stamp}_${file.name}';
    final path = fbPath.join(folder, stored);
    // Described first: an interrupted move stays understandable.
    await backend.writeBytes(
      '$path.json',
      utf8.encode(
        jsonEncode({
          'originalPath': normalizeFbPath(file.path),
          'replacedAt': now.toUtc().toIso8601String(),
          'size': file.size,
          'device': device,
        }),
      ),
    );
    try {
      await backend.moveTo(file.path, path);
    } on CloudUnreachableException {
      rethrow;
    } on CloudException {
      try {
        await backend.delete('$path.json');
      } catch (_) {}
      rethrow;
    }
    return FileVersion(
      path: path,
      name: stored,
      originalPath: normalizeFbPath(file.path),
      replacedAt: now,
      size: file.size,
      device: device,
    );
  }

  /// Puts the file at [uploaded] in place of [target], keeping the old content
  /// as a version. If the new content cannot be put in place, the old one is
  /// put back.
  Future<void> replace(
    String target,
    String uploaded, {
    String device = '',
  }) async {
    final current = await backend.stat(target);
    final kept = await keep(current, device: device);
    try {
      await backend.moveTo(uploaded, target);
    } catch (_) {
      try {
        await backend.moveTo(kept.path, target);
        await backend.delete(kept.info);
      } catch (_) {
        // Still under .versions: nothing is lost, and "Versions" shows it.
      }
      rethrow;
    }
    await prune(target);
  }

  /// Makes [version] the current content; what is there now becomes a version
  /// itself.
  Future<void> restore(FileVersion version, {String device = ''}) async {
    final target = version.originalPath;
    try {
      final current = await backend.stat(target);
      await keep(current, device: device);
    } on CloudException catch (e) {
      if (!e.isNotFound) rethrow;
      await backend.createFolder(fbPath.dirname(target));
    }
    await backend.moveTo(version.path, target);
    try {
      await backend.delete(version.info);
    } on CloudException catch (e) {
      if (!e.isNotFound) rethrow;
    }
  }

  /// Removes versions of [path] beyond [maxVersions], and older than
  /// [keepDays]. Permanent, and only inside the history.
  Future<int> prune(String path) async {
    final versions = await list(path);
    final limit = (await backend.serverTime()).subtract(Duration(days: keepDays));
    var removed = 0;
    for (final (i, v) in versions.indexed) {
      final old = v.replacedAt != null && v.replacedAt!.isBefore(limit);
      if (i >= maxVersions || old) {
        await _remove(v);
        removed++;
      }
    }
    return removed;
  }

  Future<void> _remove(FileVersion v) async {
    if (!fbPath.isWithin(root, v.path)) {
      throw const CloudException('Not a version.');
    }
    await backend.delete(v.path);
    try {
      await backend.delete(v.info);
    } on CloudException catch (e) {
      if (!e.isNotFound) rethrow;
    }
  }

  /// Applies the limits to the whole history (at opening, with the trash
  /// purge). Returns how many versions were removed.
  Future<int> purgeAll() async {
    final List<FbItem> all;
    try {
      all = await backend.listRecursive(root);
    } on CloudException catch (e) {
      if (e.isNotFound) return 0;
      rethrow;
    }
    // Folders of history that hold at least one stored file.
    final folders = {
      for (final i in all)
        if (!i.isDir && _stored.hasMatch(i.name)) fbPath.dirname(i.path),
    };
    var removed = 0;
    for (final folder in folders) {
      final relative = folder.substring(root.length);
      removed += await prune('$home$relative');
    }
    return removed;
  }
}
