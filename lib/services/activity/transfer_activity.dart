/// The signal an app leaves on the server while it transfers files, and how an
/// administrator (or the NAS script) reads it.
///
/// The file is `<home>/.celeau/activity.json`, rewritten every 30 seconds:
///
/// ```json
/// {"user":"marie","device":"phone","kind":"upload",
///  "files_remaining":37,"bytes_remaining":1288490188,
///  "updated":"2026-12-07T10:00:00Z"}
/// ```
///
/// It never holds a file name: who transfers is told, not what. Whether it is
/// still current is judged on the date the **server** gave the file, never on
/// the clock of the device or on `updated`.
library;

import 'dart:convert';

import '../cloud/cloud_backend.dart';
import '../family/family_layout.dart';

/// What a transfer is, from the most to the least telling when several run.
enum ActivityKind {
  upload('upload', 'uploading'),
  backup('backup', 'backing up photos'),
  usb('usb', 'importing from a USB drive'),
  download('download', 'downloading');

  const ActivityKind(this.id, this.verb);

  final String id;

  /// "Marie (phone) is **uploading** 37 files".
  final String verb;

  static ActivityKind? byId(Object? id) {
    for (final k in values) {
      if (k.id == id) return k;
    }
    return null;
  }
}

/// A signal is rewritten this often.
const activityRefresh = Duration(seconds: 30);

/// A file modified more recently than this (server time) is a transfer in
/// progress.
const activityFreshness = Duration(seconds: 90);

class TransferActivity {
  const TransferActivity({
    required this.user,
    required this.device,
    required this.kind,
    this.filesRemaining,
    this.bytesRemaining,
    this.updated,
  });

  final String user;

  /// `phone`, `computer`: never a name that identifies the device.
  final String device;
  final ActivityKind kind;

  /// Null when the app cannot tell (a USB import runs on the NAS).
  final int? filesRemaining;
  final int? bytesRemaining;
  final DateTime? updated;

  Map<String, Object?> toJson({DateTime? now}) => {
    'user': user,
    'device': device,
    'kind': kind.id,
    'files_remaining': filesRemaining,
    'bytes_remaining': bytesRemaining,
    'updated': (now ?? DateTime.now()).toUtc().toIso8601String(),
  };

  List<int> encode({DateTime? now}) => utf8.encode(jsonEncode(toJson(now: now)));

  /// Null for anything that is not a signal of this format.
  static TransferActivity? tryDecode(List<int> bytes) {
    try {
      final j = jsonDecode(utf8.decode(bytes));
      if (j is! Map<String, Object?>) return null;
      final kind = ActivityKind.byId(j['kind']);
      final user = j['user'];
      if (kind == null || user is! String || user.isEmpty) return null;
      int? count(Object? v) => v is num && v >= 0 ? v.toInt() : null;
      return TransferActivity(
        user: user,
        device: j['device'] is String ? j['device']! as String : '',
        kind: kind,
        filesRemaining: count(j['files_remaining']),
        bytesRemaining: count(j['bytes_remaining']),
        updated: DateTime.tryParse('${j['updated'] ?? ''}'),
      );
    } catch (_) {
      return null;
    }
  }

  /// "Marie is uploading": short, for a status line.
  String get shortSentence => '${_capitalize(user)} is ${kind.verb}';

  /// "Marie (phone) is still uploading 37 files (1.2 GB left)."
  String describe({required String Function(num bytes) formatBytes}) {
    final who = _capitalize(user) + (device.isEmpty ? '' : ' ($device)');
    final files = filesRemaining;
    final bytes = bytesRemaining;
    final what = files == null
        ? ''
        : ' $files ${files == 1 ? 'file' : 'files'}';
    final left = bytes == null || bytes <= 0
        ? ''
        : ' (${formatBytes(bytes)} left)';
    return '$who is still ${kind.verb}$what$left.';
  }

  static String _capitalize(String s) =>
      s.isEmpty ? s : s[0].toUpperCase() + s.substring(1);
}

String activityPath(String home) =>
    fbPath.join(FamilyLayout.appData(home), 'activity.json');

/// Keeps the signal of one account up to date: written while a transfer runs,
/// removed when it ends. Call [update] with the current state whenever it
/// changes and every [activityRefresh].
class ActivitySignal {
  ActivitySignal(this._backend, this._home);

  final CloudBackend _backend;
  final String _home;
  bool _written = false;

  bool get isWritten => _written;

  /// Writes [activity], or removes the file when it is null. Failures are the
  /// caller's to ignore: a signal that cannot be written must not stop the
  /// transfer.
  Future<void> update(TransferActivity? activity) async {
    final path = activityPath(_home);
    if (activity != null) {
      await _backend.writeBytes(path, activity.encode(), overwrite: true);
      _written = true;
      return;
    }
    if (!_written) return;
    try {
      await _backend.delete(path);
    } on CloudException catch (e) {
      if (!e.isNotFound) rethrow;
    }
    _written = false;
  }
}

/// A transfer an administrator can see, with whose it is.
class ActiveTransfer {
  const ActiveTransfer(this.account, this.activity);

  /// The folder name of the account the signal was found in.
  final String account;
  final TransferActivity activity;
}

/// Reads the signals of [homes] (the folders of the accounts) and keeps those
/// whose file the server modified less than [activityFreshness] ago.
Future<List<ActiveTransfer>> readActiveTransfers(
  CloudBackend backend,
  Iterable<String> homes,
) async {
  final now = await backend.serverTime();
  final found = <ActiveTransfer>[];
  for (final home in homes.toSet()) {
    try {
      final item = await backend.stat(activityPath(home));
      final modified = item.modified;
      if (item.isDir || modified == null) continue;
      final age = now.difference(modified.toUtc());
      // A date in the future is not a transfer: clocks drift.
      if (age > activityFreshness || age < const Duration(minutes: -1)) continue;
      final activity = TransferActivity.tryDecode(
        await backend.readBytes(activityPath(home), maxBytes: 16 << 10),
      );
      if (activity != null) {
        found.add(ActiveTransfer(fbPath.basename(home), activity));
      }
    } on CloudException catch (e) {
      if (!e.isNotFound) rethrow;
    }
  }
  return found;
}

/// The folders where an administrator looks for signals: every account's
/// folder and the administrator's own.
List<String> activityHomes({
  required Iterable<CloudUser> users,
  required String ownHome,
}) => [
  ownHome,
  for (final u in users) FamilyLayout.homeOf(u.username),
];
