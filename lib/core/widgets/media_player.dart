import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';

import '../../data/models/log_entry.dart';
import '../../providers/core_providers.dart';
import '../../providers/log_provider.dart';
import '../../services/ssh/ssh_errors.dart';
import '../theme/app_theme.dart';
import 'common.dart';
import 'player_audio.dart';

/// Video / audio player (libmpv through media_kit) for a URL obtained
/// asynchronously, with monochrome controls matching the app theme.
class MediaPlayerView extends ConsumerStatefulWidget {
  const MediaPlayerView({
    super.key,
    required this.title,
    required this.isVideo,
    required this.openUrl,
    this.onDispose,
  });

  final String title;
  final bool isVideo;
  final Future<Uri> Function() openUrl;

  /// Called with the URL when the player goes away (to release it).
  final void Function(Uri url)? onDispose;

  @override
  ConsumerState<MediaPlayerView> createState() => _MediaPlayerViewState();
}

class _MediaPlayerViewState extends ConsumerState<MediaPlayerView> {
  Player? _player;
  VideoController? _video;
  Uri? _url;
  Object? _error;
  final List<StreamSubscription<Object?>> _subscriptions = [];
  Tracks? _tracks;
  String? _audioProblem;

  @override
  void initState() {
    super.initState();
    unawaited(_start());
  }

  Future<void> _start() async {
    if (!ref.read(mediaPlaybackAvailableProvider)) {
      setState(
        () => _error = UnsupportedError(
          'Media playback is unavailable: libmpv could not be loaded. On '
          'Linux install it with "sudo apt install libmpv2" (or libmpv1).',
        ),
      );
      return;
    }
    try {
      final player = Player(
        configuration: const PlayerConfiguration(logLevel: MPVLogLevel.error),
      );
      _player = player;
      final log = ref.read(activitySinkProvider);
      _subscriptions
        ..add(
          player.stream.tracks.listen((tracks) {
            // Empty lists are sent before the file is read.
            final read =
                realTracks(tracks.audio, (t) => t.id).isNotEmpty ||
                realTracks(tracks.video, (t) => t.id).isNotEmpty;
            if (mounted && read) setState(() => _tracks = tracks);
          }),
        )
        ..add(
          player.stream.log.listen((line) {
            final problem = audioProblem(
              prefix: line.prefix,
              level: line.level,
              text: line.text,
            );
            // The first one explains the others.
            if (problem == null || _audioProblem != null) return;
            log(LogLevel.error, LogCategory.files, 'Player $problem');
            if (mounted) setState(() => _audioProblem = problem);
          }),
        );
      if (widget.isVideo) _video = VideoController(player);
      _subscriptions.add(
        player.stream.error.listen((message) {
          if (mounted && message.isNotEmpty) {
            setState(() => _error = UnsupportedError(message));
          }
        }),
      );
      final url = await widget.openUrl();
      _url = url;
      if (!mounted) return;
      // Never rely on defaults: full volume, and the track of the file.
      await player.setVolume(100);
      await player.open(Media(url.toString()));
      if (!mounted) return;
      await player.setAudioTrack(AudioTrack.auto());
      if (mounted) setState(() {});
    } catch (e) {
      if (mounted) setState(() => _error = e);
    }
  }

  @override
  void dispose() {
    for (final s in _subscriptions) {
      unawaited(s.cancel());
    }
    final url = _url;
    if (url != null) widget.onDispose?.call(url);
    unawaited(_player?.dispose());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final player = _player;
    if (_error != null) {
      return EmptyState(
        icon: Icons.error_outline,
        title: 'Cannot play this file',
        message: describeError(_error!),
      );
    }
    if (player == null) return const Center(child: CircularProgressIndicator());
    final tracks = _tracks;
    final audio = tracks == null
        ? const <AudioTrack>[]
        : realTracks(tracks.audio, (t) => t.id);
    final note = soundNote(
      loaded: tracks != null,
      audioTracks: audio.length,
      problem: _audioProblem,
    );
    return Column(
      children: [
        Expanded(
          child: widget.isVideo && _video != null
              ? ColoredBox(
                  color: AppTheme.ink,
                  // Our own monochrome controls below (media_kit's built-in
                  // ones are not themed by material_ui).
                  child: Video(controller: _video!, controls: null),
                )
              : Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(Icons.audiotrack, size: 96),
                      const SizedBox(height: 16),
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 24),
                        child: Text(
                          widget.title,
                          textAlign: TextAlign.center,
                          style: Theme.of(context).textTheme.titleMedium,
                        ),
                      ),
                    ],
                  ),
                ),
        ),
        if (note != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
            child: InfoBanner(text: note, icon: Icons.volume_off_outlined),
          ),
        _PlayerControls(player: player, audioTracks: audio),
      ],
    );
  }
}

class _PlayerControls extends StatelessWidget {
  const _PlayerControls({required this.player, required this.audioTracks});

  final Player player;
  final List<AudioTrack> audioTracks;

  static String _fmt(Duration d) {
    final h = d.inHours;
    final m = (d.inMinutes % 60).toString().padLeft(2, '0');
    final s = (d.inSeconds % 60).toString().padLeft(2, '0');
    return h > 0 ? '$h:$m:$s' : '$m:$s';
  }

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
        child: StreamBuilder<Duration>(
          stream: player.stream.position,
          initialData: player.state.position,
          builder: (context, positionSnap) {
            final position = positionSnap.data ?? Duration.zero;
            final duration = player.state.duration;
            final max = duration.inMilliseconds.toDouble();
            return Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Slider(
                  value: position.inMilliseconds.clamp(0, max <= 0 ? 0 : max).toDouble(),
                  max: max <= 0 ? 1 : max,
                  onChanged: max <= 0
                      ? null
                      : (v) => player.seek(Duration(milliseconds: v.round())),
                ),
                Row(
                  children: [
                    Text(_fmt(position)),
                    const Spacer(),
                    IconButton(
                      tooltip: 'Back 10 s',
                      icon: const Icon(Icons.replay_10),
                      onPressed: () => player.seek(position - const Duration(seconds: 10)),
                    ),
                    StreamBuilder<bool>(
                      stream: player.stream.playing,
                      initialData: player.state.playing,
                      builder: (context, snap) => IconButton.filled(
                        iconSize: 32,
                        tooltip: snap.data == true ? 'Pause' : 'Play',
                        icon: Icon(snap.data == true ? Icons.pause : Icons.play_arrow),
                        onPressed: player.playOrPause,
                      ),
                    ),
                    IconButton(
                      tooltip: 'Forward 30 s',
                      icon: const Icon(Icons.forward_30),
                      onPressed: () => player.seek(position + const Duration(seconds: 30)),
                    ),
                    const Spacer(),
                    Text(_fmt(duration)),
                  ],
                ),
                Row(
                  children: [
                    _VolumeControl(player: player),
                    const Spacer(),
                    if (audioTracks.length > 1)
                      PopupMenuButton<AudioTrack>(
                        tooltip: 'Audio track',
                        icon: const Icon(Icons.multitrack_audio),
                        onSelected: player.setAudioTrack,
                        itemBuilder: (context) => [
                          for (final (i, track) in audioTracks.indexed)
                            PopupMenuItem(
                              value: track,
                              child: Text(
                                [
                                  'Track ${i + 1}',
                                  ?track.language,
                                  ?track.title,
                                ].join(' · '),
                              ),
                            ),
                        ],
                      ),
                  ],
                ),
                StreamBuilder<bool>(
                  stream: player.stream.buffering,
                  initialData: player.state.buffering,
                  builder: (context, snap) => SizedBox(
                    height: 16,
                    child: snap.data == true
                        ? const Text('Buffering…', style: TextStyle(fontSize: 12))
                        : null,
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}

/// Mute button and volume slider. Muting keeps the level to come back to.
class _VolumeControl extends StatefulWidget {
  const _VolumeControl({required this.player});

  final Player player;

  @override
  State<_VolumeControl> createState() => _VolumeControlState();
}

class _VolumeControlState extends State<_VolumeControl> {
  double _before = 100;

  @override
  Widget build(BuildContext context) {
    final player = widget.player;
    return StreamBuilder<double>(
      stream: player.stream.volume,
      initialData: player.state.volume,
      builder: (context, snap) {
        final volume = (snap.data ?? 100).clamp(0, 100).toDouble();
        final muted = volume == 0;
        return Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            IconButton(
              tooltip: muted ? 'Unmute' : 'Mute',
              icon: Icon(
                muted
                    ? Icons.volume_off
                    : volume < 50
                    ? Icons.volume_down
                    : Icons.volume_up,
              ),
              onPressed: () {
                if (!muted) _before = volume;
                unawaited(player.setVolume(muted ? _before : 0));
              },
            ),
            SizedBox(
              width: 140,
              child: Slider(
                value: volume,
                max: 100,
                label: '${volume.round()} %',
                semanticFormatterCallback: (v) => 'Volume ${v.round()} %',
                onChanged: player.setVolume,
              ),
            ),
          ],
        );
      },
    );
  }
}
