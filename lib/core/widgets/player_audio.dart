/// Why a playback may be silent. Pure logic, tested on its own.
library;

/// The audio tracks of a file, without mpv's two pseudo choices.
List<T> realTracks<T>(Iterable<T> tracks, String Function(T) id) => [
  for (final t in tracks)
    if (id(t) != 'auto' && id(t) != 'no') t,
];

/// An mpv log line about audio decoding or output, ready to show and to log, or
/// null for any other line. media_kit reports no error when the audio output
/// cannot start: the video then plays in silence.
String? audioProblem({
  required String prefix,
  required String level,
  required String text,
}) {
  if (level != 'error' && level != 'fatal') return null;
  final about = prefix == 'ad' || prefix == 'ao' || prefix.startsWith('ao/');
  if (!about || text.trim().isEmpty) return null;
  // The address of the local relay carries a session token.
  return '$prefix: ${text.trim().replaceAll(RegExp(r'https?://\S+'), '<url>')}';
}

/// What to tell the user, or null when nothing is wrong as far as can be known.
/// [loaded] once the tracks of the file are known.
String? soundNote({
  required bool loaded,
  required int audioTracks,
  String? problem,
}) {
  if (loaded && audioTracks == 0) return 'This file has no sound track.';
  if (problem != null) return 'Sound problem: $problem';
  return null;
}
