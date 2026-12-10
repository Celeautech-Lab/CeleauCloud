import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data/models/node.dart';
import '../services/family/quota.dart';
import '../services/parity/parity.dart';
import 'cloud_providers.dart';
import 'family_provider.dart';
import 'nodes_provider.dart';
import 'session_provider.dart';
import 'ssh_providers.dart';

/// Start of the last successful sync, read from the user's status file. Needs
/// no SSH: the administrator app writes it.
final lastParityProvider = FutureProvider<DateTime?>((ref) async {
  final backend = ref.watch(cloudBackendProvider);
  final home = ref.watch(sessionProvider.select((s) => s.session?.home));
  if (backend == null || home == null) return null;
  return (await MemberFile.read(backend, home)).lastParitySync;
});

/// Writes [start] into every status file. Does nothing for standard users.
Future<void> publishParity(Ref ref, DateTime start) async {
  final admin = ref.read(familyAdminProvider);
  final session = ref.read(sessionProvider).session;
  if (admin == null || session == null) return;
  await admin.publishParity(start, ownHome: session.home);
  ref.invalidate(lastParityProvider);
}

/// A provider handle on [publishParity] for widgets.
final parityPublisherProvider = Provider<Future<void> Function(DateTime)>(
  (ref) => (start) => publishParity(ref, start),
);

/// Administrator app, at opening: reads the Pi's sync log and publishes the
/// date of the last successful run.
final parityFromPiProvider = FutureProvider<void>((ref) async {
  if (!ref.watch(isAdminProvider)) return;
  if (ref.watch(cloudBackendProvider) == null) return;
  final pi = ref.watch(nodeConfigsProvider.select((m) => m[NodeKind.pi]));
  if (pi == null || !pi.isConfigured) return;
  final start = lastSuccessfulSyncStart(
    await ref.read(nodeActionsProvider).readSyncLog(lines: 500),
  );
  if (start == null) return;
  // Converted on the Pi, which knows its time zone. [start] only holds
  // digits, dashes, colons and one space.
  final result = await ref
      .read(sshServiceProvider)
      .run(NodeKind.pi, "date -d '$start' +%s");
  final seconds = int.tryParse(result.stdout.trim());
  if (!result.ok || seconds == null) return;
  await publishParity(
    ref,
    DateTime.fromMillisecondsSinceEpoch(seconds * 1000, isUtc: true),
  );
});
