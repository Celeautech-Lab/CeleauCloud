/// Draws the screenshots of the documentation from the real screens of the app,
/// with the made-up data of `demo.dart`. Not part of `flutter test` (which only
/// runs `test/`) nor of CI. Run it from the repository root:
///
///     flutter test tool/screenshots/screenshots_test.dart
// This is a test, run with flutter test, outside the test/ folder.
// ignore_for_file: invalid_use_of_visible_for_testing_member
library;

import 'dart:io';
import 'dart:ui' as ui;

import 'package:celeau_cloud/core/constants.dart';
import 'package:celeau_cloud/core/theme/app_theme.dart';
import 'package:celeau_cloud/core/widgets/media_player.dart';
import 'package:celeau_cloud/core/widgets/playback.dart';
import 'package:celeau_cloud/core/widgets/tv.dart';
import 'package:celeau_cloud/data/models/app_settings.dart';
import 'package:celeau_cloud/features/root_gate.dart';
import 'package:celeau_cloud/features/shell/home_shell.dart';
import 'package:celeau_cloud/features/shell/nav_menu.dart';
import 'package:celeau_cloud/providers/alerts_provider.dart';
import 'package:celeau_cloud/providers/cloud_providers.dart';
import 'package:celeau_cloud/providers/core_providers.dart';
import 'package:celeau_cloud/providers/log_provider.dart';
import 'package:celeau_cloud/providers/settings_provider.dart';
import 'package:celeau_cloud/providers/ssh_providers.dart';
import 'package:celeau_cloud/providers/ssh_vault_provider.dart';
import 'package:celeau_cloud/providers/update_provider.dart';
import 'package:celeau_cloud/providers/wake_provider.dart';
import 'package:celeau_cloud/services/filebrowser/fb_client.dart';
import 'package:celeau_cloud/services/filebrowser/thumbnail_cache.dart';
import 'package:celeau_cloud/services/security/app_lock.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../test/fakes/fake_filebrowser.dart';
import '../../test/fakes/fake_playback.dart';
import 'demo.dart';

const _output = 'docs/screenshots';
final _boundary = GlobalKey();

/// Logical size and pixel ratio of the two kinds of devices.
class _Device {
  const _Device(this.platform, this.width, this.height, this.ratio);
  const _Device.desktop([double height = 840])
    : this(TargetPlatform.windows, 1280, height, 1);
  const _Device.phone() : this(TargetPlatform.android, 360, 780, 3);

  final TargetPlatform platform;
  final double width;
  final double height;
  final double ratio;
}

/// Without this, tests draw every letter and icon as a box.
Future<void> _loadFonts() async {
  final fonts =
      '${Platform.environment['FLUTTER_ROOT']}/bin/cache/artifacts/material_fonts';
  Future<ByteData> bytes(String path) async =>
      ByteData.sublistView(await File(path).readAsBytes());
  Future<void> load(String family, List<String> paths) async {
    final loader = FontLoader(family);
    for (final path in paths) {
      loader.addFont(bytes(path));
    }
    await loader.load();
  }

  final roboto = [
    for (final weight in ['regular', 'medium', 'bold', 'black', 'italic'])
      '$fonts/roboto-$weight.ttf',
  ];
  // The families the themes of Android and Windows ask for.
  await load('Roboto', roboto);
  await load('Segoe UI', roboto);
  await load('MaterialIcons', ['$fonts/materialicons-regular.otf']);
  final mono = [
    '/usr/share/fonts/truetype/dejavu/DejaVuSansMono.ttf',
    'C:/Windows/Fonts/DejaVuSansMono.ttf',
    'C:/Windows/Fonts/consola.ttf',
    '/System/Library/Fonts/Supplemental/Courier New.ttf',
  ].where((p) => File(p).existsSync()).firstOrNull;
  await load('monospace', [mono ?? roboto.first]);
}

/// A text style of the theme that names no family gets the one of the system on
/// a device, and boxes in a test: name it.
ThemeData _named(ThemeData theme) {
  const family = 'Roboto';
  ButtonStyle button(ButtonStyle style) => style.copyWith(
    textStyle: WidgetStatePropertyAll(
      style.textStyle?.resolve({})?.copyWith(fontFamily: family),
    ),
  );
  final chip = theme.chipTheme;
  return theme.copyWith(
    filledButtonTheme: FilledButtonThemeData(
      style: button(theme.filledButtonTheme.style!),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: button(theme.outlinedButtonTheme.style!),
    ),
    textButtonTheme: TextButtonThemeData(
      style: button(theme.textButtonTheme.style!),
    ),
    chipTheme: chip.copyWith(
      labelStyle: chip.labelStyle?.copyWith(fontFamily: family),
      secondaryLabelStyle: chip.secondaryLabelStyle?.copyWith(
        fontFamily: family,
      ),
    ),
  );
}

/// `CeleauCloudApp`, with the theme above.
class _App extends ConsumerWidget {
  const _App();

  @override
  Widget build(BuildContext context, WidgetRef ref) => MaterialApp(
    title: AppInfo.name,
    debugShowCheckedModeBanner: false,
    theme: _named(AppTheme.light()),
    darkTheme: _named(AppTheme.dark()),
    themeMode:
        ref.watch(settingsProvider.select((s) => s.themeMode)) ==
            AppThemeMode.dark
        ? ThemeMode.dark
        : ThemeMode.light,
    home: const RootGate(),
  );
}

/// Lets the loopback server answer and the screen follow.
Future<void> _settle(WidgetTester tester, [int rounds = 60]) async {
  for (var i = 0; i < rounds; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 4)),
    );
    await tester.pump(const Duration(milliseconds: 20));
  }
}

Future<void> _capture(WidgetTester tester, String name, double ratio) async {
  await _settle(tester);
  // Image codecs only run outside the fake clock of the test.
  for (final element in find.byType(Image).evaluate().toList()) {
    final image = element.widget as Image;
    await tester.runAsync(() => precacheImage(image.image, element));
  }
  await _settle(tester, 20);
  expect(tester.takeException(), isNull, reason: name);
  final boundary =
      _boundary.currentContext!.findRenderObject()! as RenderRepaintBoundary;
  await tester.runAsync(() async {
    final image = await boundary.toImage(pixelRatio: ratio);
    final data = await image.toByteData(format: ui.ImageByteFormat.png);
    image.dispose();
    await File('$_output/$name.png').writeAsBytes(data!.buffer.asUint8List());
  });
}

/// Starts the app signed in on [device], runs [scenario], and cleans up.
void _shot(
  String description,
  _Device device,
  Future<void> Function(WidgetTester tester) scenario, {
  bool dark = false,
  bool member = false,
  bool nasUp = true,
}) {
  testWidgets(description, (tester) async {
    HttpOverrides.global = null;
    debugDisableShadows = false;
    debugDefaultTargetPlatformOverride = device.platform;
    tester.view.devicePixelRatio = device.ratio;
    tester.view.physicalSize = Size(
      device.width * device.ratio,
      device.height * device.ratio,
    );

    late final FakeFileBrowser server;
    late final Map<String, Uint8List> pictures;
    late final Directory cache;
    await tester.runAsync(() async {
      await _loadFonts();
      server = await startDemoServer();
      pictures = await drawPictures();
      cache = await Directory.systemTemp.createTemp('celeau-shots');
    });

    final username = member ? memberName : adminName;
    final client = FileBrowserClient(
      baseUrl: server.url,
      credentials: () async => FbCredentials(
        username,
        member ? memberPassword : adminPassword,
      ),
    );
    final account = AppLockService.accountId(
      client.baseUrl.toString(),
      username,
    );
    SharedPreferences.setMockInitialValues({
      // What the Settings page shows; the requests go to the fake server.
      'filebrowser.url': 'https://nas.example.ts.net',
      'wake.url': 'http://$piHost:8787',
      'applock.$account.declined': true,
      'settings.v1':
          '{"onboardingDone":true,"themeMode":"${dark ? 'dark' : 'light'}",'
          '"cloudRootOnNas":"$cloudFolder",'
          '"syncScriptPath":"$syncScript","syncLogPath":"$syncLog",'
          '"snapraidConfigPath":"/etc/snapraid.conf",'
          '"lastUsbBackupAt":"${DateTime.now().toUtc().subtract(const Duration(days: 4)).toIso8601String()}"}',
      'node.nas.config': '{"host":"$nasHost","username":"nas-user"}',
      'node.pi.config': '{"host":"$piHost","username":"pi-user"}',
    });
    FlutterSecureStorage.setMockInitialValues({
      'celeaucloud.filebrowser.username': username,
      'celeaucloud.filebrowser.password': member
          ? memberPassword
          : adminPassword,
      'celeaucloud.wake.token': 'demo-token',
    });
    final prefs = await SharedPreferences.getInstance();
    final loader = FbThumbnailLoader(
      client: DemoPreviews(pictures),
      cache: ThumbnailCache(directory: () async => cache),
      namespace: 'demo',
    );

    await tester.pumpWidget(
      RepaintBoundary(
        key: _boundary,
        child: ProviderScope(
          retry: (_, _) => null,
          overrides: [
            sharedPreferencesProvider.overrideWithValue(prefs),
            cloudBackendProvider.overrideWithValue(client),
            thumbnailCacheProvider.overrideWithValue(loader.cache),
            thumbnailLoaderProvider.overrideWithValue(loader),
            wakeServiceProvider.overrideWithValue(DemoWake(up: nasUp)),
            updateCheckProvider.overrideWith((ref) async => null),
            sshServiceProvider.overrideWith(
              (ref) => DemoSsh(
                hostKeys: ref.read(hostKeyStoreProvider),
                log: (_, _, _) {},
              ),
            ),
          ],
          child: const _App(),
        ),
      ),
    );
    await _settle(tester, 150);

    try {
      await scenario(tester);
    } finally {
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(minutes: 10));
      client.close();
      await tester.runAsync(() async {
        await server.close();
        try {
          await cache.delete(recursive: true);
        } on FileSystemException {
          // A file still open: the system temporary folder is cleaned later.
        }
      });
      debugDefaultTargetPlatformOverride = null;
      debugDisableShadows = true;
      tester.view.reset();
    }
  });
}

/// An entry of the menu: through the drawer on a phone.
Future<void> _go(WidgetTester tester, String label) async {
  if (find.byType(NavMenu).evaluate().isEmpty) {
    await tester.tap(find.byTooltip('Menu'));
    await _settle(tester, 30);
  }
  await tester.tap(
    find.descendant(of: find.byType(NavMenu), matching: find.text(label)),
  );
  await _settle(tester, 120);
}

/// The right-click menu of a file or folder of the Cloud.
Future<void> _contextMenu(WidgetTester tester, String name) async {
  await tester.tap(find.text(name), buttons: kSecondaryButton);
  await _settle(tester, 30);
}

void main() {
  const desktop = _Device.desktop();
  const tall = _Device.desktop(1180);
  const snapraid = _Device.desktop(1560);
  const settings = _Device.desktop(1132);
  const phone = _Device.phone();

  setUpAll(() => Directory(_output).createSync(recursive: true));

  _shot('Cloud, desktop', desktop, (tester) async {
    await _capture(tester, 'cloud-desktop', desktop.ratio);
  });

  _shot('Cloud, desktop, dark', desktop, dark: true, (tester) async {
    await _capture(tester, 'cloud-desktop-dark', desktop.ratio);
  });

  _shot('Cloud of a member, phone', phone, member: true, (tester) async {
    await _capture(tester, 'cloud-phone', phone.ratio);
  });

  _shot('Menu, phone', phone, (tester) async {
    await tester.tap(find.byTooltip('Menu'));
    await _settle(tester, 30);
    await _capture(tester, 'menu-phone', phone.ratio);
  });

  _shot('Wake, phone', phone, member: true, nasUp: false, (tester) async {
    await tester.tap(find.byTooltip('Menu'));
    await _settle(tester, 30);
    await tester.tap(
      find.descendant(of: find.byType(NavMenu), matching: find.text('Wake')),
    );
    await _settle(tester, 60);
    await _capture(tester, 'wake-phone', phone.ratio);
  });

  _shot('Dashboard', tall, (tester) async {
    await _go(tester, 'Dashboard');
    await _capture(tester, 'dashboard', tall.ratio);
  });

  _shot('Dashboard, dark', tall, dark: true, (tester) async {
    await _go(tester, 'Dashboard');
    await _capture(tester, 'dashboard-dark', tall.ratio);
  });

  _shot('Alerts', desktop, (tester) async {
    await _go(tester, 'Alerts');
    // Some read, some not: what happened on earlier nights.
    final container = ProviderScope.containerOf(
      tester.element(find.byType(HomeShell)),
    );
    for (final entry in container.read(alertsProvider).entries) {
      if (DateTime.now().difference(entry.at) > const Duration(days: 1)) {
        container.read(alertsProvider.notifier).markRead(entry.key);
      }
    }
    await _capture(tester, 'alerts', desktop.ratio);
  });

  _shot('SnapRAID', snapraid, (tester) async {
    await _go(tester, 'SnapRAID');
    await _capture(tester, 'snapraid', snapraid.ratio);
  });

  _shot('Family & quotas', desktop, (tester) async {
    await _go(tester, 'Family & quotas');
    await _capture(tester, 'family', desktop.ratio);
  });

  _shot('Versions', desktop, (tester) async {
    await _contextMenu(tester, 'Budget.xlsx');
    await tester.tap(find.text('Versions'));
    await _capture(tester, 'versions', desktop.ratio);
  });

  _shot('Share by link', desktop, (tester) async {
    await _contextMenu(tester, 'Holidays');
    await tester.tap(find.text('Share by link'));
    await _capture(tester, 'share', desktop.ratio);
  });

  _shot('Settings', settings, (tester) async {
    await _go(tester, 'Settings');
    await _capture(tester, 'settings', settings.ratio);
  });

  // The CeleauTech logo is black on a transparent background: the light copy
  // is what GitHub shows in its dark theme.
  testWidgets('light logo for dark backgrounds', (tester) async {
    await tester.runAsync(() async {
      final bytes = await File('assets/images/logo_wide.png').readAsBytes();
      final codec = await ui.instantiateImageCodec(bytes);
      final source = (await codec.getNextFrame()).image;
      final recorder = ui.PictureRecorder();
      Canvas(recorder).drawImage(
        source,
        Offset.zero,
        Paint()
          ..colorFilter = const ColorFilter.mode(
            Color(0xFFFAFAFA),
            BlendMode.srcIn,
          ),
      );
      final light = await recorder.endRecording().toImage(
        source.width,
        source.height,
      );
      final data = await light.toByteData(format: ui.ImageByteFormat.png);
      await Directory('docs/images').create(recursive: true);
      await File(
        'docs/images/logo_wide_light.png',
      ).writeAsBytes(data!.buffer.asUint8List());
      source.dispose();
      light.dispose();
    });
  });

  // The player of an Android TV, the remote on the play button. A drawn picture
  // stands for the film: tests have no video engine.
  testWidgets('Android TV player', (tester) async {
    debugDisableShadows = false;
    tester.view.devicePixelRatio = 1.5;
    tester.view.physicalSize = const Size(1440, 810);
    addTearDown(tester.view.reset);
    late final Map<String, Uint8List> pictures;
    await tester.runAsync(() async {
      await _loadFonts();
      pictures = await drawPictures();
    });
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final playback = FakePlayback(
      length: const Duration(hours: 1, minutes: 42),
      audio: const [
        TrackChoice('1', 'Track 1 · eng'),
        TrackChoice('2', 'Track 2 · fre'),
      ],
      subtitles: const [TrackChoice('3', 'Track 1 · eng')],
      picture: SizedBox.expand(
        child: Image.memory(pictures['Mountains.jpg']!, fit: BoxFit.cover),
      ),
    );

    await tester.pumpWidget(
      RepaintBoundary(
        key: _boundary,
        child: ProviderScope(
          overrides: [
            sharedPreferencesProvider.overrideWithValue(prefs),
            activitySinkProvider.overrideWithValue((level, category, message) {}),
            playbackFactoryProvider.overrideWithValue(
              ({required video, onProblem}) => playback,
            ),
          ],
          child: MaterialApp(
            debugShowCheckedModeBanner: false,
            theme: _named(AppTheme.dark()),
            builder: (context, child) => TvShell(child: child!),
            home: Scaffold(
              body: MediaPlayerView(
                title: 'Holiday in the mountains.mkv',
                isVideo: true,
                openUrl: () async => Uri.parse('http://127.0.0.1:1/film'),
                immersive: true,
              ),
            ),
          ),
        ),
      ),
    );
    await _settle(tester);
    playback.playedTo(const Duration(minutes: 38, seconds: 12));
    // Down shows the controls and goes to the play button.
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await _capture(tester, 'tv-player', 1);
    await tester.pumpWidget(const SizedBox());
    debugDisableShadows = true;
  });

  // The banner of the Android TV home screen (320 x 180, monochrome): the
  // CeleauTech logo and the name of the app, as the TV shows no other label.
  testWidgets('Android TV banner', (tester) async {
    await tester.runAsync(() async {
      await _loadFonts();
      final bytes = await File('assets/images/logo_wide.png').readAsBytes();
      final codec = await ui.instantiateImageCodec(bytes);
      final logo = (await codec.getNextFrame()).image;
      const size = Size(320, 180);
      final recorder = ui.PictureRecorder();
      final canvas = Canvas(recorder)..drawColor(AppTheme.paper, BlendMode.src);
      final width = size.width * 0.78;
      final height = width * logo.height / logo.width;
      canvas.drawImageRect(
        logo,
        Offset.zero & Size(logo.width.toDouble(), logo.height.toDouble()),
        Rect.fromLTWH((size.width - width) / 2, 46, width, height),
        Paint()
          ..filterQuality = FilterQuality.high
          ..colorFilter = const ColorFilter.mode(AppTheme.ink, BlendMode.srcIn),
      );
      final name = TextPainter(
        text: const TextSpan(
          text: AppInfo.name,
          style: TextStyle(
            fontFamily: 'Roboto',
            fontSize: 30,
            fontWeight: FontWeight.w700,
            color: AppTheme.ink,
          ),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      name.paint(canvas, Offset((size.width - name.width) / 2, 112));
      final banner = await recorder.endRecording().toImage(320, 180);
      final data = await banner.toByteData(format: ui.ImageByteFormat.png);
      final out = File('android/app/src/main/res/drawable-xhdpi/tv_banner.png');
      await out.parent.create(recursive: true);
      await out.writeAsBytes(data!.buffer.asUint8List());
      logo.dispose();
      banner.dispose();
    });
  });
}
