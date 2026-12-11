import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';

import '../theme/app_theme.dart';
import 'playback.dart';
import 'player_audio.dart';

// The class has a getter of the same name.
const _problemOf = audioProblem;

/// [Playback] with libmpv, through media_kit.
class MediaKitPlayback extends Playback {
  MediaKitPlayback({required bool video, this.onProblem}) {
    _player = Player(
      configuration: const PlayerConfiguration(
        logLevel: MPVLogLevel.error,
        // Films streamed through Tailscale: read further ahead than the 32 MiB
        // of the default, without taking the memory of a TV box.
        bufferSize: 64 * 1024 * 1024,
      ),
    );
    // Hardware decoding is the default of the controller.
    if (video) _video = VideoController(_player);
    void changed(Object? _) => _notify();
    _subscriptions.addAll([
      _player.stream.playing.listen(changed),
      _player.stream.position.listen(changed),
      _player.stream.duration.listen(changed),
      _player.stream.buffering.listen(changed),
      _player.stream.volume.listen(changed),
      _player.stream.track.listen(changed),
      _player.stream.tracks.listen((tracks) {
        // Empty lists are sent before the file is read.
        if (realTracks(tracks.audio, (t) => t.id).isEmpty &&
            realTracks(tracks.video, (t) => t.id).isEmpty) {
          return;
        }
        _tracks = tracks;
        _notify();
      }),
      _player.stream.log.listen((line) {
        final problem = _problemOf(
          prefix: line.prefix,
          level: line.level,
          text: line.text,
        );
        // The first one explains the others.
        if (problem == null || _audioProblem != null) return;
        _audioProblem = problem;
        onProblem?.call(problem);
        _notify();
      }),
      _player.stream.error.listen((message) {
        if (message.isEmpty) return;
        _error = message;
        _notify();
      }),
    ]);
  }

  /// Told of the first audio error, for the log.
  final void Function(String problem)? onProblem;

  late final Player _player;
  VideoController? _video;
  final List<StreamSubscription<Object?>> _subscriptions = [];
  Tracks? _tracks;
  String? _audioProblem;
  String? _error;
  String _subtitle = TrackIds.auto;
  SubtitleTrack? _external;
  bool _disposed = false;

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  bool get playing => _player.state.playing;
  @override
  Duration get position => _player.state.position;
  @override
  Duration get duration => _player.state.duration;
  @override
  bool get buffering => _player.state.buffering;
  @override
  double get volume => _player.state.volume;
  @override
  bool get tracksKnown => _tracks != null;
  @override
  String? get audioProblem => _audioProblem;
  @override
  String? get error => _error;
  @override
  String? get audioTrack => _player.state.track.audio.id;
  @override
  String get subtitleTrack => _subtitle;

  static String _label(int number, String? language, String? title) =>
      ['Track $number', ?language, ?title].join(' · ');

  @override
  List<TrackChoice> get audioTracks => [
    for (final (i, t) in realTracks(
      _tracks?.audio ?? const <AudioTrack>[],
      (t) => t.id,
    ).indexed)
      TrackChoice(t.id, _label(i + 1, t.language, t.title)),
  ];

  @override
  List<TrackChoice> get subtitleTracks {
    // mpv lists the added file among the tracks too: show it once.
    final external = _external;
    final embedded = [
      for (final t in realTracks(
        _tracks?.subtitle ?? const <SubtitleTrack>[],
        (t) => t.id,
      ))
        if (external == null || t.title != external.title) t,
    ];
    return [
      for (final (i, t) in embedded.indexed)
        TrackChoice(t.id, _label(i + 1, t.language, t.title)),
      if (external != null)
        TrackChoice(TrackIds.external, external.title ?? 'External file'),
    ];
  }

  @override
  Widget? videoView() {
    final video = _video;
    if (video == null) return null;
    return Video(
      controller: video,
      // Our own monochrome controls (media_kit's are not themed by
      // material_ui). The screen stays awake while it plays (default).
      controls: null,
      fill: AppTheme.ink,
      subtitleViewConfiguration: const SubtitleViewConfiguration(
        style: TextStyle(
          height: 1.4,
          fontSize: 32,
          color: AppTheme.paper,
          backgroundColor: Color(0xAA222222),
        ),
      ),
    );
  }

  @override
  Future<void> open(Uri url, {Duration? start}) async {
    // Never rely on defaults: full volume, and the track of the file.
    await _player.setVolume(100);
    await _player.open(Media(url.toString(), start: start));
    if (_disposed) return;
    await _player.setAudioTrack(AudioTrack.auto());
    _notify();
  }

  @override
  Future<void> play() => _player.play();
  @override
  Future<void> pause() => _player.pause();
  @override
  Future<void> playOrPause() => _player.playOrPause();

  @override
  Future<void> seek(Duration position) => _player.seek(position);

  @override
  Future<void> setVolume(double volume) => _player.setVolume(volume);

  @override
  Future<void> setAudioTrack(String id) async {
    final track = _tracks?.audio.where((t) => t.id == id).firstOrNull;
    if (track != null) await _player.setAudioTrack(track);
    _notify();
  }

  @override
  Future<void> setSubtitleTrack(String id) async {
    final track = switch (id) {
      TrackIds.auto => SubtitleTrack.auto(),
      TrackIds.off => SubtitleTrack.no(),
      TrackIds.external => _external,
      _ => _tracks?.subtitle.where((t) => t.id == id).firstOrNull,
    };
    if (track == null) return;
    _subtitle = id;
    await _player.setSubtitleTrack(track);
    _notify();
  }

  @override
  Future<void> addSubtitle(String name, String data) async {
    // A subtitle file can only be added to a file that is being read.
    if (_player.state.duration <= Duration.zero) {
      await _player.stream.duration
          .firstWhere((d) => d > Duration.zero)
          .timeout(const Duration(minutes: 1));
    }
    if (_disposed) return;
    _external = SubtitleTrack.data(data, title: name);
    await setSubtitleTrack(TrackIds.external);
  }

  @override
  void dispose() {
    _disposed = true;
    for (final s in _subscriptions) {
      unawaited(s.cancel());
    }
    unawaited(_player.dispose());
    super.dispose();
  }
}
