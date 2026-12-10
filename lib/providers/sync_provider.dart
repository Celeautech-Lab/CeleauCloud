import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data/models/node.dart';
import '../services/parity/sync_log.dart';
import '../services/snapraid/snapraid_status.dart';
import 'nodes_provider.dart';
import 'session_provider.dart';
import 'settings_provider.dart';
import 'ssh_providers.dart';

/// The night journal of the Pi (the sync log), read over SSH. Null when this
/// is not an administrator or the Pi and its journal are not set up. Errors
/// (Pi off, unreadable file) are the provider's error state.
final syncJournalProvider =
    FutureProvider.autoDispose<({List<SyncRun> runs, PiClock clock})?>((
      ref,
    ) async {
      if (!ref.watch(isAdminProvider)) return null;
      final pi = ref.watch(nodeConfigsProvider.select((m) => m[NodeKind.pi]));
      final path = ref.watch(settingsProvider.select((s) => s.syncLogPath));
      if (pi == null || !pi.isConfigured || path.trim().isEmpty) return null;
      return ref.read(nodeActionsProvider).readSyncJournal();
    });

/// The scrub lines of `snapraid status` on the NAS.
final scrubStatusProvider = FutureProvider.autoDispose<ScrubStatus?>((ref) async {
  if (!ref.watch(isAdminProvider)) return null;
  final nas = ref.watch(nodeConfigsProvider.select((m) => m[NodeKind.nas]));
  if (nas == null || !nas.isConfigured) return null;
  ref.watch(settingsProvider.select((s) => s.snapraidConfigPath));
  return ref.read(nodeActionsProvider).readScrubStatus();
});
