import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'cloud_providers.dart';
import 'core_providers.dart';
import 'lock_provider.dart';
import 'log_provider.dart';
import 'settings_provider.dart';
import 'ssh_providers.dart';
import 'ssh_vault_provider.dart';
import 'transfers_provider.dart';
import 'wake_provider.dart';

/// Wipes every setting, secret (keys, passwords, FileBrowser credentials,
/// App Lock), cached preview and log entry.
Future<void> resetApp(WidgetRef ref) async {
  ref.read(sshServiceProvider).disconnectAll();
  ref.read(transfersProvider.notifier).cancelAll();
  await ref.read(thumbnailCacheProvider).clear();
  await ref.read(secureStoreProvider).wipe();
  await ref.read(activityLogProvider.notifier).clear();
  await ref.read(sharedPreferencesProvider).clear();
  await ref.read(settingsProvider.notifier).resetToDefaults();
  ref.invalidate(fileBrowserUrlProvider);
  ref.invalidate(wakeUrlProvider);
  ref.read(fileBrowserCredentialsRevisionProvider.notifier).bump();
  ref.read(appLockProvider.notifier).resetState();
  ref.invalidate(sshProfileProvider);
}
