import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../services/versions/version_service.dart';
import 'cloud_providers.dart';
import 'session_provider.dart';
import 'settings_provider.dart';

/// The version history of the signed-in user, in their own folder.
final versionServiceProvider = Provider<VersionService?>((ref) {
  final backend = ref.watch(cloudBackendProvider);
  final home = ref.watch(sessionProvider.select((s) => s.session?.home));
  if (backend == null || home == null) return null;
  final limits = ref.watch(
    settingsProvider.select((s) => (s.versionsMaxCount, s.versionsKeepDays)),
  );
  return VersionService(
    backend,
    home,
    maxVersions: limits.$1,
    keepDays: limits.$2,
  );
});

/// Applies the limits to the whole history, once when the app opens (with the
/// trash purge).
final versionsPurgeProvider = FutureProvider<int>(
  (ref) async => await ref.watch(versionServiceProvider)?.purgeAll() ?? 0,
);
