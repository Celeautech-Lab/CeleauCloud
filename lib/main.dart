import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:media_kit/media_kit.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'app.dart';
import 'core/utils/native_licenses.dart';
import 'data/storage/log_file_store.dart';
import 'providers/core_providers.dart';
import 'providers/opened_file_provider.dart';
import 'services/device/device_kind.dart';

Future<void> main(List<String> arguments) async {
  WidgetsFlutterBinding.ensureInitialized();
  registerNativeLicenses();

  // libmpv (video/audio preview). On Linux it comes from the system package
  // libmpv; if it is missing the rest of the app keeps working.
  var mediaAvailable = true;
  try {
    MediaKit.ensureInitialized();
  } catch (_) {
    mediaAvailable = false;
  }

  final prefs = await SharedPreferences.getInstance();
  final isTv = await detectTv();
  final logStore = await LogFileStore.open();

  runApp(
    ProviderScope(
      // Failures (offline NAS...) are shown to the user and retried on
      // demand or by the dashboard timer, never automatically in a loop.
      retry: (_, _) => null,
      overrides: [
        sharedPreferencesProvider.overrideWithValue(prefs),
        logFileStoreProvider.overrideWithValue(logStore),
        mediaPlaybackAvailableProvider.overrideWithValue(mediaAvailable),
        isTvProvider.overrideWithValue(isTv),
        openedFileProvider.overrideWith(
          () => OpenedFile(settingsFileAmong(arguments)),
        ),
      ],
      child: const CeleauCloudApp(),
    ),
  );
}
