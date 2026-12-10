/// The phone's photo library and the Android background task. Read only: the
/// app never asks the system to change or delete anything.
library;

import 'dart:async';
import 'dart:io';
import 'dart:ui';

import 'package:flutter/widgets.dart';
import 'package:photo_manager/photo_manager.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:workmanager/workmanager.dart';

import '../../core/utils/cancel_token.dart';
import '../../data/storage/secure_store.dart';
import '../family/session.dart';
import '../filebrowser/fb_client.dart';
import 'backup_engine.dart';
import 'backup_runner.dart';

abstract final class DeviceMedia {
  static bool get supported => Platform.isAndroid || Platform.isIOS;
  static bool get runsInBackground => Platform.isAndroid;

  static Future<bool> requestAccess() async =>
      (await PhotoManager.requestPermissionExtend()).hasAccess;

  static String _safeName(String title, String id) {
    final name = title.replaceAll(RegExp(r'[\\/\x00-\x1f]'), '_').trim();
    return name.isEmpty || name == '.' || name == '..'
        ? 'media_${id.replaceAll(RegExp('[^A-Za-z0-9]'), '_')}'
        : name;
  }

  static Future<List<LocalMedia>> list(DateTime? since) async {
    final albums = await PhotoManager.getAssetPathList(
      type: RequestType.common,
      onlyAll: true,
    );
    if (albums.isEmpty) return [];
    final all = albums.first;
    final count = await all.assetCountAsync;
    final result = <LocalMedia>[];
    for (var start = 0; start < count; start += 200) {
      final page = await all.getAssetListRange(start: start, end: start + 200);
      for (final asset in page) {
        final created = asset.createDateTime;
        final modified = asset.modifiedDateTime;
        if (since != null &&
            created.isBefore(since) &&
            modified.isBefore(since)) {
          continue;
        }
        final title = asset.title;
        result.add(
          LocalMedia(
            id: asset.id,
            name: _safeName(
              title == null || title.isEmpty ? await asset.titleAsync : title,
              asset.id,
            ),
            created: created,
            modified: modified,
            file: () => asset.originFile,
          ),
        );
      }
    }
    return result;
  }

  /// Removes the temporary copies the system made for reading (iOS). It does
  /// not touch the library.
  static Future<void> clearCopies() async {
    if (Platform.isIOS) await PhotoManager.clearFileCache();
  }

  static const _task = 'celeaucloud.backup';

  static Future<void> schedule(bool enabled) async {
    if (!runsInBackground) return;
    await Workmanager().initialize(backupCallbackDispatcher);
    if (enabled) {
      await Workmanager().registerPeriodicTask(
        _task,
        _task,
        frequency: const Duration(hours: 1),
        constraints: Constraints(networkType: NetworkType.connected),
        existingWorkPolicy: ExistingPeriodicWorkPolicy.update,
      );
    } else {
      await Workmanager().cancelByUniqueName(_task);
    }
  }
}

/// Android background task: signs in with the saved account and sends the new
/// media. It stops before the 10 minute limit and continues the next time.
@pragma('vm:entry-point')
void backupCallbackDispatcher() {
  Workmanager().executeTask((task, input) async {
    FileBrowserClient? client;
    try {
      WidgetsFlutterBinding.ensureInitialized();
      DartPluginRegistrant.ensureInitialized();
      await PhotoManager.setIgnorePermissionCheck(true);
      final prefs = await SharedPreferences.getInstance();
      final store = SecureStore();
      final url = prefs.getString('filebrowser.url') ?? '';
      final account = await store.readFileBrowserCredentials();
      final user = account.username;
      final password = account.password;
      if (url.isEmpty || user == null || password == null) return true;
      client = FileBrowserClient(
        baseUrl: Uri.parse(url),
        credentials: () async => FbCredentials(user, password),
      );
      // The server may be asleep: simply try again at the next period.
      if (!await client.isHealthy()) return true;
      final session = await CloudSession.resolve(client, user);
      final cancel = CancelToken();
      final stop = Timer(const Duration(minutes: 8), cancel.cancel);
      await runBackup(
        prefs: BackupPrefs(prefs, session),
        backend: client,
        session: session,
        media: DeviceMedia.list,
        cancel: cancel,
      );
      stop.cancel();
      return true;
    } catch (_) {
      return false;
    } finally {
      client?.close();
    }
  });
}
