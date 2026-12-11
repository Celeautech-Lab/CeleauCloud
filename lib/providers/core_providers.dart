import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../data/storage/log_file_store.dart';
import '../data/storage/secure_store.dart';

/// Overridden in main() with the instance loaded before runApp.
final sharedPreferencesProvider = Provider<SharedPreferences>(
  (ref) => throw UnimplementedError('sharedPreferencesProvider not overridden'),
);

/// Overridden in main() with the store opened before runApp.
final logFileStoreProvider = Provider<LogFileStore>(
  (ref) => LogFileStore.memory(),
);

/// False when libmpv could not be loaded (media preview then falls back to
/// "download").
final mediaPlaybackAvailableProvider = Provider<bool>((ref) => true);

/// True on an Android TV (overridden in main()): remote control, no touch.
final isTvProvider = Provider<bool>((ref) => false);

final secureStoreProvider = Provider<SecureStore>((ref) => SecureStore());
