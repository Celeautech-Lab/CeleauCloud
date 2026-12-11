/// What the player screen needs from a video engine, so that its controls can be
/// tested without one. The real engine is in `media_kit_playback.dart`.
library;

import 'package:flutter/widgets.dart';

/// An audio or subtitle track to choose.
class TrackChoice {
  const TrackChoice(this.id, this.label);

  final String id;
  final String label;
}

/// Choices that are not a track of the file.
abstract final class TrackIds {
  /// The engine picks the subtitles flagged as default, if any.
  static const auto = 'auto';
  static const off = 'no';

  /// The `.srt` file next to the video.
  static const external = 'external';
}

/// A playback. Listeners are told of every change, the position included.
abstract class Playback extends ChangeNotifier {
  bool get playing;
  Duration get position;
  Duration get duration;
  bool get buffering;

  /// 0 to 100.
  double get volume;

  /// Empty until the file has been read, see [tracksKnown].
  List<TrackChoice> get audioTracks;
  String? get audioTrack;

  /// The subtitle tracks of the file, then the external one if any.
  List<TrackChoice> get subtitleTracks;

  /// One of [subtitleTracks], [TrackIds.auto] or [TrackIds.off].
  String get subtitleTrack;

  bool get tracksKnown;

  /// An audio error of the engine, ready to show.
  String? get audioProblem;

  /// The file cannot be played.
  String? get error;

  /// The picture, or null for audio.
  Widget? videoView();

  /// Opens [url] and plays it from [start].
  Future<void> open(Uri url, {Duration? start});

  Future<void> play();
  Future<void> pause();
  Future<void> playOrPause();
  Future<void> seek(Duration position);
  Future<void> setVolume(double volume);
  Future<void> setAudioTrack(String id);
  Future<void> setSubtitleTrack(String id);

  /// Adds the subtitle file [name] with its text, and shows it.
  Future<void> addSubtitle(String name, String data);
}
