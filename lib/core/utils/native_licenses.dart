import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Packages shown on the "Third-party licenses" page for the native media
/// libraries (libmpv, FFmpeg) bundled by media_kit. Flutter only lists the
/// LICENSE files of Dart packages, so these entries are added by hand.
const nativeLicensePackages = ['libmpv', 'FFmpeg'];

/// Assets read by [registerNativeLicenses], in display order.
const nativeLicenseAssets = [
  'assets/licenses/NATIVE_LIBRARIES.txt',
  'assets/licenses/LGPL-2.1.txt',
  'assets/licenses/LGPL-3.0.txt',
  'assets/licenses/GPL-3.0.txt',
];

/// Adds the notice and the license texts of the native media libraries to the
/// [LicenseRegistry]. The assets are only read when the page is opened.
void registerNativeLicenses({AssetBundle? bundle}) {
  final source = bundle ?? rootBundle;
  LicenseRegistry.addLicense(() async* {
    for (final asset in nativeLicenseAssets) {
      final text = await source.loadString(asset);
      yield LicenseEntryWithLineBreaks(nativeLicensePackages, text);
    }
  });
}
