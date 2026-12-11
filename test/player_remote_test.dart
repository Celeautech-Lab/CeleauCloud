import 'package:celeau_cloud/core/widgets/media_player.dart';
import 'package:celeau_cloud/core/widgets/playback.dart';
import 'package:celeau_cloud/core/widgets/tv.dart';
import 'package:celeau_cloud/providers/core_providers.dart';
import 'package:celeau_cloud/providers/log_provider.dart';
import 'package:celeau_cloud/services/media/resume_store.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'fakes/fake_playback.dart';

const _ok = LogicalKeyboardKey.select;
const _left = LogicalKeyboardKey.arrowLeft;
const _right = LogicalKeyboardKey.arrowRight;
const _up = LogicalKeyboardKey.arrowUp;
const _down = LogicalKeyboardKey.arrowDown;

class _Page extends StatelessWidget {
  const _Page({required this.tv, required this.player});

  final bool tv;
  final Widget player;

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: tv ? null : AppBar(title: const Text('Film')),
    body: player,
  );
}

void main() {
  late FakePlayback fake;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    fake = FakePlayback(
      audio: const [
        TrackChoice('1', 'Track 1 · eng'),
        TrackChoice('2', 'Track 2 · fre'),
      ],
      subtitles: const [TrackChoice('3', 'Track 1 · eng')],
    );
  });

  /// Opens the player as the Cloud does, on a TV (960 x 540) or a desktop.
  Future<void> open(
    WidgetTester tester, {
    bool tv = true,
    String? resumeKey,
    Future<ExternalSubtitle?> Function()? subtitle,
  }) async {
    tester.view.physicalSize = const Size(960, 540);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final prefs = await SharedPreferences.getInstance();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          sharedPreferencesProvider.overrideWithValue(prefs),
          activitySinkProvider.overrideWithValue((level, category, message) {}),
          playbackFactoryProvider.overrideWithValue(
            ({required video, onProblem}) => fake,
          ),
        ],
        child: MaterialApp(
          builder: tv ? (context, child) => TvShell(child: child!) : null,
          home: Builder(
            builder: (context) => TextButton(
              autofocus: true,
              onPressed: () => Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) => _Page(
                    tv: tv,
                    player: MediaPlayerView(
                      title: 'Film.mkv',
                      isVideo: true,
                      openUrl: () async => Uri.parse('http://127.0.0.1:1/film'),
                      resumeKey: resumeKey,
                      loadSubtitle: subtitle,
                      immersive: tv,
                    ),
                  ),
                ),
              ),
              child: const Text('Library'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Library'));
    await tester.pumpAndSettle();
  }

  Future<void> press(WidgetTester tester, LogicalKeyboardKey key) async {
    await tester.sendKeyEvent(key);
    await tester.pumpAndSettle();
  }

  /// Time for a series of seeks to be over.
  Future<void> rest(WidgetTester tester) =>
      tester.pump(const Duration(seconds: 1));

  String? focused() {
    final context = FocusManager.instance.primaryFocus?.context;
    return context?.findAncestorWidgetOfExactType<IconButton>()?.tooltip;
  }

  Finder control(String tooltip) => find.byTooltip(tooltip);

  testWidgets('OK plays and pauses, left and right move by 10 s', (
    tester,
  ) async {
    await open(tester);
    expect(fake.playing, isTrue);
    await press(tester, _ok);
    expect(fake.playing, isFalse);
    await press(tester, _ok);
    expect(fake.playing, isTrue);

    fake.playedTo(const Duration(minutes: 10));
    await tester.pump();
    await press(tester, _right);
    expect(fake.position, const Duration(minutes: 10, seconds: 10));
    // Pressed again before the position caught up: still adds up.
    await press(tester, _right);
    expect(fake.position, const Duration(minutes: 10, seconds: 20));
    await rest(tester);
    await press(tester, _left);
    expect(fake.position, const Duration(minutes: 10, seconds: 10));
  });

  testWidgets('a held arrow goes faster, and stops at the ends', (
    tester,
  ) async {
    await open(tester);
    await tester.sendKeyDownEvent(_right);
    expect(fake.position.inSeconds, 10);
    for (var i = 0; i < 14; i++) {
      await tester.sendKeyRepeatEvent(_right);
    }
    // 10 s, then four more steps of 10 s (one repeat in three).
    expect(fake.position.inSeconds, 50);
    for (var i = 0; i < 3; i++) {
      await tester.sendKeyRepeatEvent(_right);
    }
    expect(
      fake.position.inSeconds,
      80,
      reason: '30 s steps once held for long',
    );
    for (var i = 0; i < 600; i++) {
      await tester.sendKeyRepeatEvent(_right);
    }
    await tester.sendKeyUpEvent(_right);
    expect(fake.position, fake.length);
    await rest(tester);
    await tester.sendKeyDownEvent(_left);
    for (var i = 0; i < 900; i++) {
      await tester.sendKeyRepeatEvent(_left);
    }
    await tester.sendKeyUpEvent(_left);
    expect(fake.position, Duration.zero);
    await rest(tester);
  });

  testWidgets('the media keys of the remote work from anywhere', (
    tester,
  ) async {
    await open(tester);
    fake.playedTo(const Duration(minutes: 5));
    await tester.pump();
    await press(tester, LogicalKeyboardKey.mediaPause);
    expect(fake.playing, isFalse);
    await press(tester, LogicalKeyboardKey.mediaPlay);
    expect(fake.playing, isTrue);
    // From a button of the controls too.
    await press(tester, _down);
    expect(focused(), 'Pause');
    await press(tester, LogicalKeyboardKey.mediaPlayPause);
    expect(fake.playing, isFalse);
    await press(tester, LogicalKeyboardKey.mediaFastForward);
    expect(fake.position, const Duration(minutes: 5, seconds: 10));
    await rest(tester);
    await press(tester, LogicalKeyboardKey.mediaRewind);
    expect(fake.position, const Duration(minutes: 5));
    await rest(tester);
  });

  testWidgets(
    'TV: the controls hide, up and down bring them, Back closes them first',
    (tester) async {
      await open(tester);
      expect(control('Pause'), findsOneWidget);
      await tester.pump(const Duration(seconds: 6));
      await tester.pumpAndSettle();
      expect(control('Pause'), findsNothing);

      await press(tester, _up);
      expect(focused(), 'Pause');
      await press(tester, _right);
      expect(focused(), 'Forward 30 s');
      await press(tester, _ok);
      expect(fake.position.inSeconds, 30);
      await rest(tester);
      await press(tester, _left);
      await press(tester, _left);
      expect(focused(), 'Back 10 s');

      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(control('Pause'), findsNothing, reason: 'Back hid the controls');
      expect(find.byType(MediaPlayerView), findsOneWidget);
      // The picture has the focus again.
      await press(tester, _ok);
      expect(fake.playing, isFalse);

      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.byType(MediaPlayerView), findsNothing);
      expect(fake.disposed, isTrue);
    },
  );

  testWidgets('TV: the controls stay while paused', (tester) async {
    await open(tester);
    await press(tester, _ok);
    await tester.pump(const Duration(seconds: 20));
    await tester.pumpAndSettle();
    expect(control('Play'), findsOneWidget);
    expect(
      find.byType(Slider),
      findsOneWidget,
      reason: 'the TV has its own volume',
    );
  });

  testWidgets('subtitles and audio tracks are chosen with the remote', (
    tester,
  ) async {
    await open(tester, subtitle: () async => (name: 'Film.srt', data: '1'));
    // The file next to the video is shown at once.
    expect(fake.added, 'Film.srt');
    expect(fake.subtitleTrack, TrackIds.external);

    Future<void> choose(String button, String choice) async {
      await press(tester, _down);
      for (var i = 0; i < 6 && focused() != button; i++) {
        await press(tester, i == 0 ? _down : _right);
      }
      expect(focused(), button);
      await press(tester, _ok);
      final item = find.widgetWithText(PopupMenuItem<String>, choice);
      expect(item, findsOneWidget);
      bool onItem() {
        final context = FocusManager.instance.primaryFocus!.context!;
        return find
            .descendant(of: item, matching: find.byWidget(context.widget))
            .evaluate()
            .isNotEmpty;
      }

      for (var i = 0; i < 8 && !onItem(); i++) {
        await press(tester, i < 4 ? _up : _down);
      }
      expect(onItem(), isTrue, reason: 'cannot reach $choice');
      await press(tester, _ok);
      expect(item, findsNothing);
    }

    await choose('Subtitles', 'Off');
    expect(fake.subtitleTrack, TrackIds.off);
    await choose('Audio track', 'Track 2 · fre');
    expect(fake.audioTrack, '2');
  });

  testWidgets('offers to resume, and remembers where it stops', (tester) async {
    final key = ResumeStore.key(server: 's', username: 'u', path: '/Film.mkv');
    final store = ResumeStore(await SharedPreferences.getInstance());
    await store.save(
      key,
      position: const Duration(minutes: 42),
      duration: const Duration(hours: 2),
    );
    await open(tester, resumeKey: key);
    expect(find.text('You stopped at 42:00.'), findsOneWidget);
    expect(fake.calls, isEmpty, reason: 'nothing plays before the answer');
    // "Resume" has the focus.
    await press(tester, _ok);
    expect(fake.openedAt, const Duration(minutes: 42));

    fake.playedTo(const Duration(minutes: 55));
    await tester.pump(const Duration(seconds: 6));
    expect(store.position(key), const Duration(minutes: 55));

    fake.playedTo(const Duration(minutes: 57));
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(store.position(key), const Duration(minutes: 57));
  });

  testWidgets('"Start over" is one step left of "Resume"', (tester) async {
    final store = ResumeStore(await SharedPreferences.getInstance());
    await store.save(
      'k',
      position: const Duration(minutes: 42),
      duration: const Duration(hours: 2),
    );
    await open(tester, resumeKey: 'k');
    await press(tester, _left);
    await press(tester, _ok);
    expect(fake.openedAt, isNull);
    expect(fake.position, Duration.zero);
  });

  testWidgets('the icon of the play button shows on its filled background', (
    tester,
  ) async {
    await open(tester);
    final icon = find.descendant(
      of: control('Pause'),
      matching: find.byIcon(Icons.pause),
    );
    final context = tester.element(icon);
    expect(
      IconTheme.of(context).color,
      Theme.of(context).colorScheme.onPrimary,
    );
  });

  testWidgets('on a desktop: space and arrows, the controls stay below', (
    tester,
  ) async {
    await open(tester, tv: false);
    await press(tester, LogicalKeyboardKey.space);
    expect(fake.playing, isFalse);
    await press(tester, LogicalKeyboardKey.arrowRight);
    expect(fake.position.inSeconds, 10);
    await rest(tester);
    await tester.pump(const Duration(seconds: 20));
    expect(control('Play'), findsOneWidget);
    expect(control('Mute'), findsOneWidget);
    await press(tester, _down);
    expect(focused(), 'Play');
    await press(tester, _ok);
    expect(fake.playing, isTrue);
    // The mouse still works.
    await tester.tap(control('Mute'));
    await tester.pump();
    expect(fake.volume, 0);
    await tester.tap(control('Unmute'));
    await tester.pump();
    expect(fake.volume, 100);
  });
}
