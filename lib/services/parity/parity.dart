/// Which files are covered by the SnapRAID parity.
library;

import '../cloud/cloud_backend.dart';
import 'synchro_log.dart';

enum Protection {
  protected('Protected by parity'),
  pending('Not protected yet (waiting for the next sync)'),
  unknown('Parity status unknown (no sync recorded yet)');

  const Protection(this.label);
  final String label;
}

/// [lastSync] is the **start** of the last successful sync. Without a date,
/// nothing is ever claimed to be protected, and a file of the last day is
/// reported as waiting for its first sync.
Protection protectionOf(FbItem item, DateTime? lastSync, {DateTime? now}) {
  final modified = item.modified;
  if (item.isDir || modified == null) return Protection.unknown;
  if (lastSync == null) {
    // `abs`: the server clock may be slightly ahead of this device.
    final age = (now ?? DateTime.now()).difference(modified).abs();
    return age < const Duration(days: 1)
        ? Protection.pending
        : Protection.unknown;
  }
  return modified.isBefore(lastSync) ? Protection.protected : Protection.pending;
}

/// Start time (Pi local time, `yyyy-MM-dd HH:mm:ss`) of the last run of
/// `synchro.log` that reports "sync OK", or null.
String? lastSuccessfulSyncStart(String log) {
  final ok = summarizeSynchro(parseSynchroLog(log)).lastSyncOk;
  if (ok == null) return null;
  final t = ok.at;
  String two(int v) => v.toString().padLeft(2, '0');
  return '${t.year.toString().padLeft(4, '0')}-${two(t.month)}-${two(t.day)} '
      '${two(t.hour)}:${two(t.minute)}:${two(t.second)}';
}
