import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../data/models/log_entry.dart';
import '../../providers/core_providers.dart';
import '../../providers/log_provider.dart';
import '../../services/media/resume_store.dart';
import '../../services/ssh/ssh_errors.dart';
import '../theme/app_theme.dart';
import 'common.dart';
import 'media_kit_playback.dart';
import 'playback.dart';
import 'player_audio.dart';

/// The video engine; replaced in tests, which have no libmpv.
final playbackFactoryProvider =
    Provider<
      Playback Function({
        required bool video,
        void Function(String problem)? onProblem,
      })
    >((ref) => MediaKitPlayback.new);

/// A subtitle file found next to a video.
typedef ExternalSubtitle = ({String name, String data});

/// Video / audio player for a URL obtained asynchronously, with monochrome
/// controls matching the app theme.
///
/// Keys, on every platform (a TV remote sends the same ones): with the picture
/// focused, OK / Enter / Space plays or pauses, left and right go 10 s back or
/// forward (faster when held), down shows the controls. The media keys of a
/// remote or a keyboard work wherever the focus is in the player.
class MediaPlayerView extends ConsumerStatefulWidget {
  const MediaPlayerView({
    super.key,
    required this.title,
    required this.isVideo,
    required this.openUrl,
    this.onDispose,
    this.loadSubtitle,
    this.resumeKey,
    this.fileSize,
    this.immersive = false,
    this.actions = const [],
  });

  final String title;
  final bool isVideo;
  final Future<Uri> Function() openUrl;

  /// Called with the URL when the player goes away (to release it).
  final void Function(Uri url)? onDispose;

  /// The `.srt` of the same name, if the folder has one.
  final Future<ExternalSubtitle?> Function()? loadSubtitle;

  /// Where the position of this video is remembered (see [ResumeStore.key]);
  /// null to forget it.
  final String? resumeKey;

  /// Another size means another file under the same name.
  final int? fileSize;

  /// TV: the picture fills the screen and the controls hide over it.
  final bool immersive;

  /// Buttons of the title bar of [immersive], which replaces the app bar.
  final List<Widget> actions;

  @override
  ConsumerState<MediaPlayerView> createState() => _MediaPlayerViewState();
}

class _MediaPlayerViewState extends ConsumerState<MediaPlayerView> {
  static const _hideAfter = Duration(seconds: 5);
  static const _saveEvery = Duration(seconds: 5);

  Playback? _playback;
  late final ResumeStore _resume = ResumeStore(ref.read(sharedPreferencesProvider));
  Uri? _url;
  Object? _error;

  final _surface = FocusNode(debugLabel: 'player picture');
  final _play = FocusNode(debugLabel: 'player play button');
  bool _controls = true;
  bool _inControls = false;
  bool _menuOpen = false;
  Timer? _hide;
  Timer? _save;

  /// Where the running series of seeks is heading: the position lags behind.
  Duration? _target;
  Timer? _targetDone;
  int _repeats = 0;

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
      final log = ref.read(activitySinkProvider);
      final playback = ref.read(playbackFactoryProvider)(
        video: widget.isVideo,
        onProblem: (problem) =>
            log(LogLevel.error, LogCategory.files, 'Player $problem'),
      );
      _playback = playback..addListener(_onPlayback);
      final url = await widget.openUrl();
      _url = url;
      if (!mounted) return;
      final start = await _startPosition();
      if (!mounted) return;
      await playback.open(url, start: start);
      if (!mounted) return;
      _save = Timer.periodic(_saveEvery, (_) {
        if (playback.playing) _remember();
      });
      _restartHideTimer();
      unawaited(_addSubtitle(playback));
      setState(() {});
    } catch (e) {
      if (mounted) setState(() => _error = e);
    }
  }

  /// Offers to go on where this video was left.
  Future<Duration?> _startPosition() async {
    final key = widget.resumeKey;
    if (key == null || !widget.isVideo) return null;
    final saved = _resume.position(key, size: widget.fileSize);
    if (saved == null) return null;
    await WidgetsBinding.instance.endOfFrame;
    if (!mounted) return null;
    final resume = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Resume playback?'),
        content: Text('You stopped at ${_clock(saved)}.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Start over'),
          ),
          FilledButton(
            autofocus: true,
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Resume'),
          ),
        ],
      ),
    );
    // Closed with Back: keep the place.
    return resume == false ? null : saved;
  }

  Future<void> _addSubtitle(Playback playback) async {
    final load = widget.loadSubtitle;
    if (load == null || !widget.isVideo) return;
    final log = ref.read(activitySinkProvider);
    try {
      final subtitle = await load();
      if (subtitle == null || !mounted) return;
      await playback.addSubtitle(subtitle.name, subtitle.data);
    } catch (e) {
      // The video plays without it.
      log(LogLevel.info, LogCategory.files, 'Subtitle file: ${describeError(e)}');
    }
  }

  void _remember() {
    final playback = _playback;
    final key = widget.resumeKey;
    // Nothing is known before the file is read.
    if (playback == null ||
        key == null ||
        !widget.isVideo ||
        playback.position <= Duration.zero) {
      return;
    }
    unawaited(
      _resume.save(
        key,
        position: playback.position,
        duration: playback.duration,
        size: widget.fileSize,
      ),
    );
  }

  void _onPlayback() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    _hide?.cancel();
    _save?.cancel();
    _targetDone?.cancel();
    _remember();
    _playback?.removeListener(_onPlayback);
    _playback?.dispose();
    final url = _url;
    if (url != null) widget.onDispose?.call(url);
    _surface.dispose();
    _play.dispose();
    super.dispose();
  }

  // --- Controls over the picture (TV) ------------------------------------------

  void _restartHideTimer() {
    _hide?.cancel();
    if (!widget.immersive) return;
    _hide = Timer(_hideAfter, () {
      if (!mounted || _menuOpen) return;
      // Paused: the controls stay.
      if (!(_playback?.playing ?? false)) return _restartHideTimer();
      _hideControls();
    });
  }

  void _showControls({bool focus = false}) {
    if (!_controls) setState(() => _controls = true);
    _restartHideTimer();
    if (focus) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _play.requestFocus();
      });
      WidgetsBinding.instance.scheduleFrame();
    }
  }

  void _hideControls() {
    _surface.requestFocus();
    setState(() {
      _controls = false;
      _inControls = false;
    });
  }

  // --- Playing -----------------------------------------------------------------

  void _toggle() {
    unawaited(_playback?.playOrPause());
    if (widget.immersive) _showControls();
  }

  void _jump(Duration delta) {
    final playback = _playback;
    if (playback == null) return;
    var target = (_target ?? playback.position) + delta;
    final duration = playback.duration;
    if (target < Duration.zero) target = Duration.zero;
    if (duration > Duration.zero && target > duration) target = duration;
    _target = target;
    _targetDone?.cancel();
    _targetDone = Timer(const Duration(milliseconds: 800), () => _target = null);
    unawaited(playback.seek(target));
    if (widget.immersive) _showControls();
  }

  /// One press is 10 s. A held key repeats many times a second: every third
  /// repeat seeks, by 30 s then 60 s as it goes on.
  void _seekKey(int direction, KeyEvent event) {
    if (event is KeyDownEvent) {
      _repeats = 0;
    } else if (++_repeats % 3 != 0) {
      return;
    }
    final step = _repeats ~/ 3;
    final seconds = step < 5 ? 10 : (step < 15 ? 30 : 60);
    _jump(Duration(seconds: direction * seconds));
  }

  static bool _isOk(LogicalKeyboardKey key) =>
      key == LogicalKeyboardKey.select ||
      key == LogicalKeyboardKey.enter ||
      key == LogicalKeyboardKey.numpadEnter ||
      key == LogicalKeyboardKey.space ||
      key == LogicalKeyboardKey.gameButtonA;

  /// Keys of the picture, when nothing else of the player is focused.
  KeyEventResult _onPictureKey(FocusNode node, KeyEvent event) {
    if (!node.hasPrimaryFocus || event is KeyUpEvent) {
      return KeyEventResult.ignored;
    }
    final key = event.logicalKey;
    if (_isOk(key)) {
      if (event is KeyDownEvent) _toggle();
    } else if (key == LogicalKeyboardKey.arrowLeft) {
      _seekKey(-1, event);
    } else if (key == LogicalKeyboardKey.arrowRight) {
      _seekKey(1, event);
    } else if (key == LogicalKeyboardKey.arrowDown ||
        (widget.immersive && key == LogicalKeyboardKey.arrowUp)) {
      _showControls(focus: true);
    } else {
      return KeyEventResult.ignored;
    }
    return KeyEventResult.handled;
  }

  /// Media keys of a remote or keyboard, wherever the focus is in the player.
  KeyEventResult _onMediaKey(FocusNode node, KeyEvent event) {
    final playback = _playback;
    if (playback == null || event is KeyUpEvent) return KeyEventResult.ignored;
    if (widget.immersive && _controls) _restartHideTimer();
    final key = event.logicalKey;
    final down = event is KeyDownEvent;
    if (key == LogicalKeyboardKey.mediaPlayPause) {
      if (down) _toggle();
    } else if (key == LogicalKeyboardKey.mediaPlay) {
      if (down) unawaited(playback.play());
    } else if (key == LogicalKeyboardKey.mediaPause ||
        key == LogicalKeyboardKey.mediaStop) {
      if (down) unawaited(playback.pause());
    } else if (key == LogicalKeyboardKey.mediaFastForward ||
        key == LogicalKeyboardKey.mediaTrackNext) {
      _seekKey(1, event);
    } else if (key == LogicalKeyboardKey.mediaRewind ||
        key == LogicalKeyboardKey.mediaTrackPrevious) {
      _seekKey(-1, event);
    } else if (key == LogicalKeyboardKey.contextMenu ||
        key == LogicalKeyboardKey.info) {
      _showControls(focus: true);
    } else {
      return KeyEventResult.ignored;
    }
    return KeyEventResult.handled;
  }

  // --- Layout ------------------------------------------------------------------

  @override
  Widget build(BuildContext context) {
    final playback = _playback;
    final error = _error ?? playback?.error;
    if (error != null) {
      return EmptyState(
        icon: Icons.error_outline,
        title: 'Cannot play this file',
        message: describeError(error is String ? UnsupportedError(error) : error),
      );
    }
    if (playback == null) return const Center(child: CircularProgressIndicator());
    final note = soundNote(
      loaded: playback.tracksKnown,
      audioTracks: playback.audioTracks.length,
      problem: playback.audioProblem,
    );
    return PopScope(
      // TV: Back closes the controls before leaving the video.
      canPop: !(widget.immersive && _inControls),
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _hideControls();
      },
      child: Focus(
        canRequestFocus: false,
        skipTraversal: true,
        onKeyEvent: _onMediaKey,
        child: widget.immersive
            ? _immersive(context, playback, note)
            : _column(context, playback, note),
      ),
    );
  }

  Widget _picture(BuildContext context, Playback playback) {
    final video = widget.isVideo ? playback.videoView() : null;
    return Focus(
      focusNode: _surface,
      autofocus: true,
      onKeyEvent: _onPictureKey,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () {
          _surface.requestFocus();
          if (widget.immersive) {
            _controls ? _hideControls() : _showControls();
          }
        },
        child: video != null
            ? ColoredBox(color: AppTheme.ink, child: video)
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
    );
  }

  Widget? _banner(String? note) => note == null
      ? null
      : Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
          child: InfoBanner(text: note, icon: Icons.volume_off_outlined),
        );

  Widget _column(BuildContext context, Playback playback, String? note) => Column(
    children: [
      Expanded(child: _picture(context, playback)),
      ?_banner(note),
      _bar(playback),
    ],
  );

  Widget _immersive(BuildContext context, Playback playback, String? note) {
    final scheme = Theme.of(context).colorScheme;
    final panel = scheme.surface.withValues(alpha: 0.92);
    return Stack(
      fit: StackFit.expand,
      children: [
        _picture(context, playback),
        if (playback.buffering && !_controls)
          const Center(child: CircularProgressIndicator()),
        if (_controls)
          Positioned(
            top: 0,
            left: 0,
            right: 0,
            child: Material(
              color: panel,
              child: SafeArea(
                bottom: false,
                minimum: const EdgeInsets.fromLTRB(32, 16, 32, 8),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        widget.title,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(context).textTheme.titleLarge,
                      ),
                    ),
                    ...widget.actions,
                  ],
                ),
              ),
            ),
          ),
        if (_controls)
          Positioned(
            left: 0,
            right: 0,
            bottom: 0,
            child: Material(
              color: panel,
              child: SafeArea(
                top: false,
                minimum: const EdgeInsets.fromLTRB(32, 0, 32, 16),
                child: Focus(
                  canRequestFocus: false,
                  skipTraversal: true,
                  onFocusChange: (inside) {
                    if (inside != _inControls) setState(() => _inControls = inside);
                  },
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [?_banner(note), _bar(playback)],
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }

  Widget _bar(Playback playback) => _PlayerControls(
    playback: playback,
    playFocus: _play,
    tv: widget.immersive,
    video: widget.isVideo,
    onToggle: _toggle,
    onJump: _jump,
    onSeek: (position) {
      _target = null;
      unawaited(playback.seek(position));
    },
    onMenu: (open) {
      _menuOpen = open;
      if (!open) _restartHideTimer();
    },
  );
}

String _clock(Duration d) {
  final h = d.inHours;
  final m = (d.inMinutes % 60).toString().padLeft(2, '0');
  final s = (d.inSeconds % 60).toString().padLeft(2, '0');
  return h > 0 ? '$h:$m:$s' : '$m:$s';
}

class _PlayerControls extends StatelessWidget {
  const _PlayerControls({
    required this.playback,
    required this.playFocus,
    required this.tv,
    required this.video,
    required this.onToggle,
    required this.onJump,
    required this.onSeek,
    required this.onMenu,
  });

  final Playback playback;
  final FocusNode playFocus;

  /// The TV sets its own volume, and left and right already seek: no volume
  /// control, and the progress bar only shows.
  final bool tv;
  final bool video;
  final VoidCallback onToggle;
  final ValueChanged<Duration> onJump;
  final ValueChanged<Duration> onSeek;

  /// True while a track menu is open.
  final ValueChanged<bool> onMenu;

  Widget _tracks({
    required String tooltip,
    required IconData icon,
    required String? selected,
    required List<TrackChoice> choices,
    required ValueChanged<String> onSelected,
  }) => PopupMenuButton<String>(
    tooltip: tooltip,
    icon: Icon(icon),
    initialValue: selected,
    onOpened: () => onMenu(true),
    onCanceled: () => onMenu(false),
    onSelected: (id) {
      onMenu(false);
      onSelected(id);
    },
    itemBuilder: (context) => [
      for (final choice in choices)
        checkedMenuItem(
          value: choice.id,
          checked: choice.id == selected,
          label: choice.label,
        ),
    ],
  );

  @override
  Widget build(BuildContext context) {
    final position = playback.position;
    final duration = playback.duration;
    final max = duration.inMilliseconds.toDouble();
    final audio = playback.audioTracks;
    final subtitles = playback.subtitleTracks;
    final slider = Slider(
      value: position.inMilliseconds.clamp(0, max <= 0 ? 0 : max).toDouble(),
      max: max <= 0 ? 1 : max,
      onChanged: max <= 0 ? null : (v) => onSeek(Duration(milliseconds: v.round())),
    );
    return SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            tv ? ExcludeFocus(child: slider) : slider,
            Row(
              children: [
                Text(_clock(position)),
                const Spacer(),
                IconButton(
                  tooltip: 'Back 10 s',
                  icon: const Icon(Icons.replay_10),
                  onPressed: () => onJump(const Duration(seconds: -10)),
                ),
                IconButton.filled(
                  focusNode: playFocus,
                  iconSize: 32,
                  // The theme colours every icon button like the text, which
                  // would hide the icon on this filled one.
                  style: IconButton.styleFrom(
                    foregroundColor: Theme.of(context).colorScheme.onPrimary,
                  ),
                  tooltip: playback.playing ? 'Pause' : 'Play',
                  icon: Icon(playback.playing ? Icons.pause : Icons.play_arrow),
                  onPressed: onToggle,
                ),
                IconButton(
                  tooltip: 'Forward 30 s',
                  icon: const Icon(Icons.forward_30),
                  onPressed: () => onJump(const Duration(seconds: 30)),
                ),
                const Spacer(),
                Text(_clock(duration)),
              ],
            ),
            Row(
              children: [
                if (!tv) _VolumeControl(playback: playback),
                const Spacer(),
                if (video && subtitles.isNotEmpty)
                  _tracks(
                    tooltip: 'Subtitles',
                    icon: Icons.subtitles_outlined,
                    selected: playback.subtitleTrack,
                    choices: [
                      const TrackChoice(TrackIds.off, 'Off'),
                      const TrackChoice(TrackIds.auto, 'Automatic'),
                      ...subtitles,
                    ],
                    onSelected: (id) => unawaited(playback.setSubtitleTrack(id)),
                  ),
                if (audio.length > 1)
                  _tracks(
                    tooltip: 'Audio track',
                    icon: Icons.multitrack_audio,
                    selected: playback.audioTrack,
                    choices: audio,
                    onSelected: (id) => unawaited(playback.setAudioTrack(id)),
                  ),
              ],
            ),
            SizedBox(
              height: 16,
              child: playback.buffering
                  ? const Text('Buffering…', style: TextStyle(fontSize: 12))
                  : null,
            ),
          ],
        ),
      ),
    );
  }
}

/// Mute button and volume slider. Muting keeps the level to come back to.
class _VolumeControl extends StatefulWidget {
  const _VolumeControl({required this.playback});

  final Playback playback;

  @override
  State<_VolumeControl> createState() => _VolumeControlState();
}

class _VolumeControlState extends State<_VolumeControl> {
  double _before = 100;

  @override
  Widget build(BuildContext context) {
    final playback = widget.playback;
    final volume = playback.volume.clamp(0, 100).toDouble();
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
            unawaited(playback.setVolume(muted ? _before : 0));
          },
        ),
        SizedBox(
          width: 140,
          child: Slider(
            value: volume,
            max: 100,
            label: '${volume.round()} %',
            semanticFormatterCallback: (v) => 'Volume ${v.round()} %',
            onChanged: playback.setVolume,
          ),
        ),
      ],
    );
  }
}
