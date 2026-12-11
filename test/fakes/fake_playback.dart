import 'package:celeau_cloud/core/widgets/playback.dart';
import 'package:flutter/widgets.dart';

/// A video engine that only keeps what it is asked, since tests have no libmpv.
class FakePlayback extends Playback {
  FakePlayback({
    this.length = const Duration(hours: 2),
    this.audio = const [],
    this.subtitles = const [],
    this.picture,
  });

  final Duration length;
  final List<TrackChoice> audio;
  final List<TrackChoice> subtitles;
  final Widget? picture;

  /// Everything asked, in order.
  final calls = <String>[];
  Duration? openedAt;
  String? added;
  bool disposed = false;

  bool _playing = false;
  Duration _position = Duration.zero;
  double _volume = 100;
  String _subtitle = TrackIds.auto;
  String? _audio;

  @override
  bool get playing => _playing;
  @override
  Duration get position => _position;
  @override
  Duration get duration => length;
  @override
  bool get buffering => false;
  @override
  double get volume => _volume;
  @override
  List<TrackChoice> get audioTracks => audio;
  @override
  String? get audioTrack => _audio ?? audio.firstOrNull?.id;
  @override
  List<TrackChoice> get subtitleTracks => [
    ...subtitles,
    if (added != null) TrackChoice(TrackIds.external, added!),
  ];
  @override
  String get subtitleTrack => _subtitle;
  @override
  bool get tracksKnown => audio.isNotEmpty;
  @override
  String? get audioProblem => null;
  @override
  String? get error => null;
  @override
  Widget? videoView() => picture ?? const SizedBox.expand();

  /// As if it had played until [position].
  void playedTo(Duration position) {
    _position = position;
    notifyListeners();
  }

  void _do(String call, [void Function()? change]) {
    calls.add(call);
    change?.call();
    notifyListeners();
  }

  @override
  Future<void> open(Uri url, {Duration? start}) async {
    openedAt = start;
    _do('open', () {
      _playing = true;
      _position = start ?? Duration.zero;
    });
  }

  @override
  Future<void> play() async => _do('play', () => _playing = true);
  @override
  Future<void> pause() async => _do('pause', () => _playing = false);
  @override
  Future<void> playOrPause() => _playing ? pause() : play();
  @override
  Future<void> seek(Duration position) async =>
      _do('seek ${position.inSeconds}', () => _position = position);
  @override
  Future<void> setVolume(double volume) async =>
      _do('volume', () => _volume = volume);
  @override
  Future<void> setAudioTrack(String id) async =>
      _do('audio $id', () => _audio = id);
  @override
  Future<void> setSubtitleTrack(String id) async =>
      _do('subtitle $id', () => _subtitle = id);
  @override
  Future<void> addSubtitle(String name, String data) async {
    added = name;
    await setSubtitleTrack(TrackIds.external);
  }

  @override
  void dispose() {
    disposed = true;
    super.dispose();
  }
}
