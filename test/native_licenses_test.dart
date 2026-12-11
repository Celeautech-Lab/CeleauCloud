import 'dart:io';

import 'package:celeau_cloud/core/utils/native_licenses.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

/// Reads the assets straight from the repository.
class _FileBundle extends CachingAssetBundle {
  @override
  Future<ByteData> load(String key) async =>
      ByteData.sublistView(File(key).readAsBytesSync());
}

void main() {
  test('every native license asset exists and is declared', () {
    final pubspec = File('pubspec.yaml').readAsStringSync();
    expect(pubspec, contains('- assets/licenses/'));
    for (final asset in nativeLicenseAssets) {
      expect(File(asset).existsSync(), isTrue, reason: asset);
    }
  });

  test('the notice names the licenses and the sources', () {
    final notice =
        File('assets/licenses/NATIVE_LIBRARIES.txt').readAsStringSync();
    expect(notice, contains('LGPL-3.0-or-later'));
    expect(notice, contains('LGPL-2.1-or-later'));
    expect(notice, contains('github.com/media-kit/libmpv-android-video-build'));
    expect(notice, contains('github.com/media-kit/libmpv-win32-video-cmake'));
    expect(notice, contains('github.com/media-kit/libmpv-darwin-build'));
  });

  test('the license page lists libmpv and FFmpeg', () async {
    registerNativeLicenses(bundle: _FileBundle());
    final entries = await LicenseRegistry.licenses
        .where((e) => e.packages.contains('libmpv'))
        .toList();
    expect(entries, hasLength(nativeLicenseAssets.length));
    expect(entries.first.packages, containsAll(['libmpv', 'FFmpeg']));
    final text = entries
        .expand((e) => e.paragraphs)
        .map((p) => p.text)
        .join('\n');
    expect(text, contains('GNU LESSER GENERAL PUBLIC LICENSE'));
    expect(text, contains('Version 3, 29 June 2007'));
  });
}
