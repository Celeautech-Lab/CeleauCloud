import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../services/storage/cloud_root.dart';
import 'session_provider.dart';
import 'usb_provider.dart';

/// The cloud folder saved in the app against what the FileBrowser container
/// really has. Read over SSH when a screen asks (administrators only); a
/// NAS that cannot be asked says "unknown", never "different".
final cloudRootCheckProvider = FutureProvider.autoDispose<CloudRootCheck>((
  ref,
) async {
  if (!ref.watch(isAdminProvider)) {
    return const CloudRootCheck(CloudRootState.unknown);
  }
  return ref.watch(usbServiceProvider).checkSavedRoot();
});
