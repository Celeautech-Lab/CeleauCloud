import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../models/log_entry.dart';

/// Persists the activity log as JSON lines in the app support directory.
class LogFileStore {
  LogFileStore._(this._file, this.initialEntries);

  /// In-memory only store (tests, or when the file system is unavailable).
  LogFileStore.memory() : _file = null, initialEntries = const [];

  final File? _file;

  /// Entries read at startup, oldest first.
  final List<LogEntry> initialEntries;

  Future<void> _pending = Future.value();

  static Future<LogFileStore> open() async {
    try {
      final dir = await getApplicationSupportDirectory();
      final file = File(p.join(dir.path, 'logs', 'activity.jsonl'));
      await file.parent.create(recursive: true);
      if (Platform.isLinux) {
        // This folder also holds shared_preferences.json on Linux. The default
        // umask leaves it readable by other local users: make it private.
        // (Android, macOS and Windows already use per-user app containers.)
        try {
          await Process.run('chmod', ['700', dir.path, file.parent.path]);
        } catch (_) {}
      }
      final entries = <LogEntry>[];
      if (await file.exists()) {
        final lines = await file
            .openRead()
            .transform(const Utf8Decoder(allowMalformed: true))
            .transform(const LineSplitter())
            .toList();
        for (final line in lines) {
          if (line.trim().isEmpty) continue;
          try {
            final entry = LogEntry.tryFromJson(
              jsonDecode(line) as Map<String, Object?>,
            );
            if (entry != null) entries.add(entry);
          } catch (_) {
            // Skip a corrupted line rather than losing the whole log.
          }
        }
      }
      return LogFileStore._(file, entries);
    } catch (_) {
      return LogFileStore.memory();
    }
  }

  /// Appends one entry. Writes are serialized so lines never interleave.
  Future<void> append(LogEntry entry) => _enqueue(() async {
    await _file?.writeAsString(
      '${jsonEncode(entry.toJson())}\n',
      mode: FileMode.append,
      flush: true,
    );
  });

  /// Replaces the file content (after pruning or clearing).
  Future<void> rewrite(List<LogEntry> entries) => _enqueue(() async {
    final buffer = StringBuffer();
    for (final e in entries) {
      buffer.writeln(jsonEncode(e.toJson()));
    }
    await _file?.writeAsString(buffer.toString(), flush: true);
  });

  Future<void> _enqueue(Future<void> Function() job) {
    final next = _pending.then((_) => job()).catchError((Object _) {});
    _pending = next;
    return next;
  }
}
