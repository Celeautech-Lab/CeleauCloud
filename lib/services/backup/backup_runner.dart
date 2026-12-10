/// Runs one backup pass, from the app or from the Android background task.
library;

import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import '../cloud/cloud_backend.dart';
import '../cloud/safe_upload.dart';
import '../family/quota.dart';
import '../family/session.dart';
import 'backup_engine.dart';

/// Per-device preferences, kept separately for each server and account so
/// that signing in as someone else never uploads without their consent.
class BackupPrefs {
  BackupPrefs(this.prefs, CloudSession session)
    : scope = '${session.server}|${session.username}';

  final SharedPreferences prefs;
  final String scope;

  static const _lockKey = 'backup.lock';
  static const lockLife = Duration(minutes: 10);

  bool get enabled => prefs.getBool('backup.enabled.$scope') ?? false;

  /// Only media newer than this are sent; null means everything.
  DateTime? get since {
    final ms = prefs.getInt('backup.since.$scope');
    return ms == null ? null : DateTime.fromMillisecondsSinceEpoch(ms);
  }

  Future<void> setEnabled(bool value, {bool includeExisting = false}) async {
    await prefs.setBool('backup.enabled.$scope', value);
    if (!value) return;
    if (includeExisting) {
      await prefs.remove('backup.since.$scope');
    } else {
      await prefs.setInt(
        'backup.since.$scope',
        DateTime.now().millisecondsSinceEpoch,
      );
    }
  }

  String? get lastReport => prefs.getString('backup.last.$scope');
  Future<void> setLastReport(String text) =>
      prefs.setString('backup.last.$scope', text);

  Future<Map<String, String>> loadDone() async {
    try {
      final raw = prefs.getString('backup.done.$scope');
      return raw == null
          ? {}
          : (jsonDecode(raw) as Map).cast<String, String>();
    } catch (_) {
      return {};
    }
  }

  Future<void> saveDone(Map<String, String> done) =>
      prefs.setString('backup.done.$scope', jsonEncode(done));

  /// False when another pass (app or background) is running.
  Future<bool> acquireLock() async {
    await prefs.reload();
    final held = prefs.getInt(_lockKey);
    if (held != null &&
        DateTime.now().millisecondsSinceEpoch - held < lockLife.inMilliseconds) {
      return false;
    }
    await keepLock();
    return true;
  }

  Future<void> keepLock() =>
      prefs.setInt(_lockKey, DateTime.now().millisecondsSinceEpoch);
  Future<void> releaseLock() => prefs.remove(_lockKey);
}

String backupFolderOf(CloudSession session) =>
    fbPath.join(session.home, 'Phone backup');

/// Returns null when backup is off or another pass is already running.
Future<BackupReport?> runBackup({
  required BackupPrefs prefs,
  required CloudBackend backend,
  required CloudSession session,
  required Future<List<LocalMedia>> Function(DateTime? since) media,
  required CancelToken cancel,
  void Function(int done, int total, String name)? onProgress,
}) async {
  if (!prefs.enabled || !await prefs.acquireLock()) return null;
  try {
    final engine = BackupEngine(
      backend: backend,
      home: session.home,
      folder: backupFolderOf(session),
      uploader: SafeUploader(
        backend,
        atomic: session.canRename,
        checkRoom: QuotaGuard(backend, session).checkRoom,
      ),
      loadDone: prefs.loadDone,
      saveDone: prefs.saveDone,
    );
    final report = await engine.run(
      await media(prefs.since),
      cancel: cancel,
      onProgress: (done, total, name) {
        prefs.keepLock();
        onProgress?.call(done, total, name);
      },
    );
    await prefs.setLastReport(
      '${DateTime.now().toIso8601String().substring(0, 16).replaceFirst('T', ' ')}: '
      '$report${report.stopped == null ? '' : ' — ${report.stopped}'}',
    );
    return report;
  } finally {
    await prefs.releaseLock();
  }
}
