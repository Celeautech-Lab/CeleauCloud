/// Whether the app runs on a television.
library;

import 'package:flutter/services.dart';

import '../../core/utils/platform_info.dart';

/// Asks Android (see `MainActivity`); false everywhere else.
Future<bool> detectTv() async {
  if (!PlatformInfo.isAndroid) return false;
  try {
    return await const MethodChannel('celeaucloud/device')
            .invokeMethod<bool>('isTv') ??
        false;
  } on PlatformException {
    return false;
  } on MissingPluginException {
    return false;
  }
}
