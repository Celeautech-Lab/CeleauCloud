import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Extension of the exported settings. Not `celeau`: that is the extension of
/// the series of CeleauSlicer.
const settingsFileExtension = 'celeaucloud';

/// The settings file among the arguments of the program, if there is one.
String? settingsFileAmong(List<String> arguments) {
  if (arguments.length != 1) return null;
  final path = arguments.single;
  return path.toLowerCase().endsWith('.$settingsFileExtension') ? path : null;
}

/// The settings file the app was opened with (a double-click on Windows), until
/// its import is offered.
class OpenedFile extends Notifier<String?> {
  OpenedFile([this._path]);

  final String? _path;

  @override
  String? build() => _path;

  /// Gives it once.
  String? take() {
    final path = state;
    state = null;
    return path;
  }
}

final openedFileProvider = NotifierProvider<OpenedFile, String?>(
  OpenedFile.new,
);
