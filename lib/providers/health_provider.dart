import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data/models/node.dart';
import '../services/health/health.dart';
import '../services/health/sync_alerts.dart';
import '../services/parity/synchro_log.dart';
import '../services/snapraid/snapraid_status.dart';
import '../services/storage/cloud_root.dart';
import '../services/usb/usb_backup.dart';
import '../services/ssh/ssh_errors.dart';
import 'family_provider.dart';
import 'nodes_provider.dart';
import 'session_provider.dart';
import 'settings_provider.dart';
import 'ssh_providers.dart';
import 'synchro_provider.dart';

/// NAS health alerts, and quotas that no longer fit. Null when not applicable
/// (not an administrator, or nothing to check).
final healthProvider = FutureProvider<List<HealthAlert>?>((ref) async {
  if (!ref.watch(isAdminProvider)) return null;
  final config = ref.watch(nodeConfigsProvider.select((m) => m[NodeKind.nas]));
  final warning = await quotaWarning(ref);
  final quotas = [if (warning != null) HealthAlert(warning, critical: true)];
  if (config == null || !config.isConfigured) {
    return quotas.isEmpty ? null : quotas;
  }
  final result = await ref
      .read(sshServiceProvider)
      .runAsRoot(
        NodeKind.nas,
        healthScript(
          snapraidConfig: ref.watch(
            settingsProvider.select((s) => s.snapraidConfigPath),
          ),
        ),
        timeout: const Duration(minutes: 2),
      );
  if (!result.stdout.contains('@@END')) {
    throw CommandFailedError(result.exitCode, result.output);
  }
  final limits = ref.read(settingsProvider);
  final now = DateTime.now().toUtc();
  // The night journal of the Pi: a Pi that does not answer is not an alert of
  // the NAS (the journal is read again when the Pi is back).
  final journal = await ref.read(synchroProvider.future).onError((_, _) => null);
  final summary = journal == null ? null : summarizeSynchro(journal.runs);
  // The folder saved for the USB import must be the one FileBrowser serves.
  final rootCheck = compareCloudRoot(
    limits.cloudRootOnNas,
    servedFolders(result.stdout),
  );
  return [
    ...quotas,
    ...parseHealth(result.stdout),
    if (rootCheck.differs) HealthAlert(rootCheck.message),
    if (summary != null)
      ...syncAlerts(
        summary: summary,
        clock: journal!.clock,
        now: now,
        maxAgeHours: limits.syncMaxAgeHours,
      ),
    ...usbBackupAlerts(
      lastBackup: limits.lastUsbBackupAt,
      now: now,
      maxDays: limits.usbBackupMaxAgeDays,
    ),
    ...scrubAlerts(
      status: parseScrubStatus(result.stdout),
      lastScrubOk: _latest([
        if (summary?.lastScrubOk case final ok?) journal!.clock.instant(ok.at),
        DateTime.tryParse(limits.lastScrubAt),
      ]),
      now: now,
      maxDays: limits.scrubMaxAgeDays,
    ),
  ];
});

DateTime? _latest(List<DateTime?> times) {
  DateTime? best;
  for (final t in times) {
    if (t != null && (best == null || t.isAfter(best))) best = t;
  }
  return best;
}
