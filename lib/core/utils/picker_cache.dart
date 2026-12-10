import 'package:file_picker/file_picker.dart';

/// On Android (and Apple platforms) file_picker copies every picked file into
/// the app cache. Call this once the copy has been read so that no plaintext
/// copy is left behind (an imported SSH private key in particular).
/// No-op on desktop platforms.
Future<void> clearPickerCache() async {
  try {
    await FilePicker.clearTemporaryFiles();
  } catch (_) {
    // Best effort: never fail the user action because of cache cleanup.
  }
}
