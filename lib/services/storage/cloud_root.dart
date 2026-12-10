/// The folder of the NAS that FileBrowser serves, as the app saved it and as
/// the container really has it.
library;

import 'storage_layout.dart';

/// Where the Docker bind mounts of the FileBrowser containers come from, one
/// per line, from the output of the detection script. Read only.
List<String> parseServedFolders(String output) {
  final folders = <String>[];
  for (final line in output.split('\n')) {
    final path = trimPath(line.replaceAll('\r', ''));
    if (path.startsWith('/') && path != '/' && !folders.contains(path)) {
      folders.add(path);
    }
  }
  return folders;
}

enum CloudRootState {
  /// Nothing saved yet.
  notSet,

  /// The saved folder is one a FileBrowser container serves.
  matches,

  /// The container serves another folder: the saved one is out of date (the
  /// container was recreated, or the pool moved).
  differs,

  /// The NAS could not say (no Docker, no container, no rights): nothing is
  /// claimed.
  unknown,
}

class CloudRootCheck {
  const CloudRootCheck(this.state, {this.saved = '', this.served = const []});

  final CloudRootState state;
  final String saved;

  /// What the containers serve.
  final List<String> served;

  bool get differs => state == CloudRootState.differs;

  /// The folder to switch to: the first one served.
  String? get suggestion => differs ? served.first : null;

  String get message =>
      'The cloud folder saved in the app ($saved) is not the one FileBrowser '
      'serves (${served.join(', ')}). USB imports would go to the wrong place. '
      'Use the folder FileBrowser serves.';
}

/// Compares the folder saved in the settings with what FileBrowser serves.
CloudRootCheck compareCloudRoot(String saved, List<String> served) {
  final mine = trimPath(saved);
  if (mine.isEmpty) return const CloudRootCheck(CloudRootState.notSet);
  if (served.isEmpty) {
    return CloudRootCheck(CloudRootState.unknown, saved: mine);
  }
  final wanted = [for (final s in served) trimPath(s)];
  return CloudRootCheck(
    wanted.contains(mine) ? CloudRootState.matches : CloudRootState.differs,
    saved: mine,
    served: wanted,
  );
}
