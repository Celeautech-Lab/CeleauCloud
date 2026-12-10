import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';
import 'package:url_launcher/url_launcher.dart';

/// What the app asks the operating system to do with downloaded files.
class DeviceFiles {
  const DeviceFiles();

  static const _channel = MethodChannel('celeaucloud/files');

  bool get _android => defaultTargetPlatform == TargetPlatform.android;
  bool get _ios => defaultTargetPlatform == TargetPlatform.iOS;

  /// App-private folder for files that only live until the next start.
  Future<Directory> temporary(String kind) async {
    final base = await getTemporaryDirectory();
    final dir = Directory(p.join(base.path, kind));
    await dir.create(recursive: true);
    return dir;
  }

  /// Removes what [temporary] left behind. Best effort.
  Future<void> clearTemporary() async {
    try {
      final base = await getTemporaryDirectory();
      for (final kind in const ['open', 'share']) {
        final dir = Directory(p.join(base.path, kind));
        if (await dir.exists()) await dir.delete(recursive: true);
      }
    } catch (_) {
      // A file may still be open in another application.
    }
  }

  /// Opens [path] with the application of the system. False when none can.
  Future<bool> open(String path) async {
    if (_android) {
      return await _channel.invokeMethod<bool>('open', {'path': path}) ?? false;
    }
    // iOS has no "open with": the share sheet offers the applications.
    if (_ios) {
      await share([path]);
      return true;
    }
    return launchUrl(Uri.file(path));
  }

  /// Android 10+: copies [path] into the public Downloads folder and returns
  /// where it went. Null when this device cannot do it.
  Future<String?> saveToDownloads(String path, String name) async {
    if (!_android) return null;
    return _channel.invokeMethod<String>('saveToDownloads', {
      'path': path,
      'name': name,
    });
  }

  /// The share sheet of the system.
  Future<void> share(List<String> paths) async {
    await SharePlus.instance.share(
      ShareParams(
        files: [for (final path in paths) XFile(path)],
        // Required to place the sheet on tablets.
        sharePositionOrigin: const Rect.fromLTWH(0, 0, 1, 1),
      ),
    );
  }
}
