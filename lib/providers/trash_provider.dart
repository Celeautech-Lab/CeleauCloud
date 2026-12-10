import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../services/trash/trash_service.dart';
import 'cloud_providers.dart';
import 'session_provider.dart';

final trashServiceProvider = Provider<TrashService?>((ref) {
  final backend = ref.watch(cloudBackendProvider);
  final home = ref.watch(sessionProvider.select((s) => s.session?.home));
  if (backend == null || home == null) return null;
  final guard = ref.watch(quotaGuardProvider);
  return TrashService(
    backend,
    home,
    checkRestore: guard == null
        ? null
        : (item, folder) => guard.checkTransfer([item], folder, move: true),
  );
});

/// Removes entries older than 30 days, once when the app opens.
final trashPurgeProvider = FutureProvider<int>(
  (ref) async => await ref.watch(trashServiceProvider)?.purge() ?? 0,
);
