import 'package:celeau_cloud/app.dart';
import 'package:celeau_cloud/features/lock/lock_screen.dart';
import 'package:celeau_cloud/core/widgets/media_player.dart';
import 'package:celeau_cloud/core/widgets/tv.dart';
import 'package:celeau_cloud/providers/cloud_providers.dart';
import 'package:celeau_cloud/providers/core_providers.dart';
import 'package:celeau_cloud/providers/log_provider.dart';
import 'package:celeau_cloud/providers/parity_provider.dart';
import 'package:celeau_cloud/providers/session_provider.dart';
import 'package:celeau_cloud/services/cloud/cloud_backend.dart';
import 'package:celeau_cloud/services/family/session.dart';
import 'package:celeau_cloud/services/filebrowser/fb_media_proxy.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'fakes/fake_playback.dart';

const _ok = LogicalKeyboardKey.select;
const _arrows = [
  LogicalKeyboardKey.arrowUp,
  LogicalKeyboardKey.arrowDown,
  LogicalKeyboardKey.arrowLeft,
  LogicalKeyboardKey.arrowRight,
];

FbItem _item(String path, {bool dir = false}) => FbItem(
  path: path,
  name: fbPath.basename(path),
  isDir: dir,
  size: dir ? null : 1,
);

/// A stand-in for the local relay, which would open a real socket.
class _Proxy implements FbMediaProxy {
  @override
  Future<Uri> urlFor(FbItem item) async => Uri.parse('http://127.0.0.1:1/film');

  @override
  void release(Uri url) {}

  @override
  Future<void> stop() async {}
}

/// Only what browsing needs.
class _Backend implements CloudBackend {
  _Backend({this.films = false});

  /// The root holds a film and its subtitles.
  final bool films;

  @override
  Future<Uint8List> readBytes(String path, {int maxBytes = 0}) async =>
      Uint8List.fromList('1\n00:00:01,000 --> 00:00:02,000\nHello\n'.codeUnits);

  @override
  Uri get baseUrl => Uri.parse('http://127.0.0.1:1');

  @override
  Future<FbListing> list(String path) async => FbListing(
    folder: _item(path, dir: true),
    items: films
        ? [_item('/Holiday.mkv'), _item('/Holiday.srt')]
        : path == '/'
        ? [
            _item('/films', dir: true),
            for (var i = 1; i <= 9; i++) _item('/file $i.bin'),
          ]
        : [_item('$path/inside.bin')],
  );

  @override
  Future<List<CloudShare>> listShares() async => const [];

  @override
  Future<List<FbItem>> listRecursive(String path) async => const [];

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Member extends SessionNotifier {
  @override
  SessionState build() => const SessionState(
    session: CloudSession(
      server: 'http://127.0.0.1:1',
      username: 'kid',
      role: CloudRole.standard,
      home: '/',
    ),
  );
}

class _SignedOut extends SessionNotifier {
  @override
  SessionState build() => const SessionState();
}

Future<void> _tv(
  WidgetTester tester,
  SessionNotifier Function() session, {
  CloudBackend? backend,
  List<Override> more = const [],
}) async {
  // A 1080p television.
  tester.view.physicalSize = const Size(1920, 1080);
  tester.view.devicePixelRatio = 2;
  addTearDown(tester.view.reset);
  SharedPreferences.setMockInitialValues({
    'settings.v1': '{"autoRefreshSeconds":0}',
  });
  FlutterSecureStorage.setMockInitialValues({});
  final prefs = await SharedPreferences.getInstance();
  await tester.pumpWidget(
    ProviderScope(
      retry: (_, _) => null,
      overrides: [
        sharedPreferencesProvider.overrideWithValue(prefs),
        activitySinkProvider.overrideWithValue((level, category, message) {}),
        isTvProvider.overrideWithValue(true),
        sessionProvider.overrideWith(session),
        cloudBackendProvider.overrideWithValue(backend ?? _Backend()),
        ...more,
        cloudSetupProvider.overrideWithValue(CloudSetupState.ready),
        thumbnailLoaderProvider.overrideWithValue(null),
        lastParityProvider.overrideWith((ref) async => null),
      ],
      child: const CeleauCloudApp(),
    ),
  );
  await tester.pump(const Duration(seconds: 1));
  await tester.pump(const Duration(seconds: 1));
}

/// Frames until the screen is still; spinners never are.
Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 8; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

Future<void> _press(WidgetTester tester, LogicalKeyboardKey key) async {
  await tester.sendKeyEvent(key);
  await _settle(tester);
}

FocusNode get _focused => FocusManager.instance.primaryFocus!;

/// What the focused element says: its text or the tooltip of its button.
String _name(FocusNode node) {
  final names = <String>[];
  void visit(Element element) {
    final widget = element.widget;
    if (widget is Text && widget.data != null) names.add(widget.data!);
    if (widget is Tooltip && widget.message != null) names.add(widget.message!);
    element.visitChildren(visit);
  }

  final context = node.context as Element?;
  if (context == null) return '?';
  visit(context);
  context.visitAncestorElements((ancestor) {
    final widget = ancestor.widget;
    if (widget is IconButton && widget.tooltip != null) {
      names.add(widget.tooltip!);
    }
    if (widget is TextField) {
      names.add(
        widget.decoration?.labelText ?? widget.decoration?.hintText ?? 'field',
      );
    }
    return widget is! IconButton && widget is! TextField;
  });
  return names.join(' ');
}

/// Presses arrows until the element named [name] has the focus.
Future<void> _reach(WidgetTester tester, String name) async {
  final nodes = await _explore(tester);
  final target = nodes.where((n) => _name(n).contains(name)).firstOrNull;
  expect(
    target,
    isNotNull,
    reason: 'no "$name" among ${nodes.map(_name).toList()}',
  );
  target!.requestFocus();
  await _settle(tester);
}

/// Everything the arrows lead to from the focused element, checking on the way
/// that one can always come back (no trap).
Future<Set<FocusNode>> _explore(WidgetTester tester) async {
  if (_focused is FocusScopeNode) {
    await _press(tester, LogicalKeyboardKey.arrowDown);
  }
  final start = _focused;
  final edges = <FocusNode, Set<FocusNode>>{};
  final queue = [start];
  while (queue.isNotEmpty) {
    final from = queue.removeLast();
    if (edges.containsKey(from) || from.context == null) continue;
    final next = edges[from] = <FocusNode>{};
    for (final key in _arrows) {
      from.requestFocus();
      await _settle(tester);
      await tester.sendKeyEvent(key);
      await _settle(tester);
      next.add(_focused);
      queue.add(_focused);
    }
  }
  final back = {start};
  var grew = true;
  while (grew) {
    grew = false;
    for (final entry in edges.entries) {
      if (!back.contains(entry.key) && entry.value.any(back.contains)) {
        grew = back.add(entry.key);
      }
    }
  }
  expect(
    [
      for (final n in edges.keys)
        if (!back.contains(n)) _name(n),
    ],
    isEmpty,
    reason: 'the arrows cannot leave these',
  );
  start.requestFocus();
  await _settle(tester);
  return edges.keys.toSet();
}

void main() {
  testWidgets('Cloud: the remote reaches every button, tab, field and tile', (
    tester,
  ) async {
    await _tv(tester, _Member.new);
    // The remote starts on the first item.
    expect(_name(_focused), contains('films'));

    final names = (await _explore(tester)).map(_name).join(' | ');
    for (final expected in [
      'All files', 'Photos', 'Videos', 'Documents', // tabs
      'Upload', 'New folder', 'Refresh', // toolbar
      'Search files and folders', 'films', 'file 9.bin', // field and tiles
      'Cloud', 'Wake', 'Settings', // menu
    ]) {
      expect(names, contains(expected));
    }
  });

  testWidgets('Cloud: OK opens, Back goes up, holding OK opens the menu', (
    tester,
  ) async {
    await _tv(tester, _Member.new);
    await _press(tester, _ok);
    expect(find.text('inside.bin'), findsOneWidget);
    expect(
      _name(_focused),
      contains('inside.bin'),
      reason: 'the first item again',
    );

    await tester.binding.handlePopRoute();
    await _settle(tester);
    expect(find.text('file 1.bin'), findsOneWidget);

    await _press(tester, LogicalKeyboardKey.arrowRight);
    expect(_name(_focused), contains('file 1.bin'));
    await tester.sendKeyDownEvent(_ok);
    await tester.sendKeyRepeatEvent(_ok);
    await _settle(tester);
    expect(find.text('Rename'), findsNothing, reason: 'on release only');
    await tester.sendKeyUpEvent(_ok);
    await _settle(tester);
    expect(find.text('Rename'), findsOneWidget);

    // Its entries are reachable, and Back closes it.
    await _press(tester, LogicalKeyboardKey.arrowDown);
    final entries = (await _explore(tester)).map(_name).join(' | ');
    expect(
      entries,
      allOf(contains('Open'), contains('Delete'), contains('Details')),
    );
    await tester.binding.handlePopRoute();
    await _settle(tester);
    expect(find.text('Rename'), findsNothing);

    // The Menu key of a remote does the same.
    await _press(tester, LogicalKeyboardKey.contextMenu);
    expect(find.text('Rename'), findsOneWidget);
  });

  testWidgets(
    'Cloud: passing over the search field does not open the keyboard',
    (tester) async {
      await _tv(tester, _Member.new);
      await _reach(tester, 'Search files and folders');
      // Arrive on it with an arrow.
      await _press(tester, LogicalKeyboardKey.arrowUp);
      final nodes = await _explore(tester);
      final field = nodes.firstWhere((n) => _name(n).contains('Search files'));
      final above = _focused;
      expect(above, isNot(field));
      await _press(tester, LogicalKeyboardKey.arrowDown);
      expect(_focused, field);
      expect(tester.testTextInput.isVisible, isFalse);

      await _press(tester, _ok);
      expect(tester.testTextInput.isVisible, isTrue);

      await _press(tester, LogicalKeyboardKey.arrowDown);
      expect(_focused, isNot(field), reason: 'the arrows leave the field');
    },
  );

  testWidgets('a dialog with a text field: its buttons stay reachable', (
    tester,
  ) async {
    await _tv(tester, _Member.new);
    await _press(tester, LogicalKeyboardKey.arrowRight);
    await _press(tester, LogicalKeyboardKey.contextMenu);
    await _reach(tester, 'Rename');
    await _press(tester, _ok);
    expect(find.byType(AlertDialog), findsOneWidget);
    final names = (await _explore(tester)).map(_name).join(' | ');
    expect(names, allOf(contains('Cancel'), contains('Rename')));
    await _reach(tester, 'Cancel');
    await _press(tester, _ok);
    expect(find.byType(AlertDialog), findsNothing);
  });

  testWidgets('a film opens full screen, with the subtitles of the same name', (
    tester,
  ) async {
    final playback = FakePlayback();
    await _tv(
      tester,
      _Member.new,
      backend: _Backend(films: true),
      more: [
        fileBrowserMediaProxyProvider.overrideWithValue(_Proxy()),
        playbackFactoryProvider.overrideWithValue(
          ({required video, onProblem}) => playback,
        ),
      ],
    );
    // The remote starts on the film.
    expect(_name(_focused), contains('Holiday.mkv'));
    await _press(tester, _ok);
    expect(playback.playing, isTrue);
    expect(playback.added, 'Holiday.srt');
    expect(find.byType(AppBar), findsNothing);
    await _press(tester, _ok);
    expect(playback.playing, isFalse);
    await tester.binding.handlePopRoute();
    await _settle(tester);
    expect(playback.disposed, isTrue);
    expect(
      _name(_focused),
      contains('Holiday.mkv'),
      reason: 'where it was left',
    );
  });

  testWidgets('a focused element is outlined', (tester) async {
    await _tv(tester, _Member.new);
    await _settle(tester);
    final tile = tester.getRect(
      find
          .ancestor(of: find.text('films'), matching: find.byType(InkWell))
          .first,
    );
    final outline = find.byWidgetPredicate(
      (w) =>
          w is DecoratedBox &&
          w.decoration is BoxDecoration &&
          (w.decoration as BoxDecoration).border?.top.width == 3,
    );
    expect(outline, findsOneWidget);
    expect(tester.getRect(outline), tile.inflate(5));
    await _press(tester, LogicalKeyboardKey.arrowRight);
    expect(tester.getRect(outline).left, greaterThan(tile.right));
  });

  testWidgets('Settings: reachable from the menu, and so is everything in it', (
    tester,
  ) async {
    await _tv(tester, _Member.new);
    await _reach(tester, 'Settings');
    await _press(tester, _ok);
    final names = (await _explore(tester)).map(_name).join(' | ');
    for (final expected in ['Cloud', 'Change password', 'Sign out']) {
      expect(names, contains(expected));
    }
    // Back returns to the Cloud.
    await tester.binding.handlePopRoute();
    await _settle(tester);
    expect(find.text('file 1.bin'), findsOneWidget);
  });

  testWidgets('sign-in: the three fields and the buttons, without a trap', (
    tester,
  ) async {
    await _tv(tester, _SignedOut.new);
    await _press(tester, LogicalKeyboardKey.arrowDown);
    final nodes = await _explore(tester);
    final fields = nodes.where(
      (n) => n.context!.findAncestorStateOfType<EditableTextState>() != null,
    );
    expect(fields.length, greaterThanOrEqualTo(3));
    final names = nodes.map(_name).join(' | ');
    expect(names, contains('Test connection'));
    expect(names, contains('Import a settings file'));
  });

  testWidgets('lock screen: type, then reach Unlock', (tester) async {
    tester.view.physicalSize = const Size(960, 540);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          sharedPreferencesProvider.overrideWithValue(prefs),
          activitySinkProvider.overrideWithValue((level, category, message) {}),
        ],
        child: MaterialApp(
          builder: (context, child) => TvShell(child: child!),
          home: const LockScreen(),
        ),
      ),
    );
    await _settle(tester);
    // The field has the focus and the keyboard at once.
    expect(tester.testTextInput.isVisible, isTrue);
    final nodes = await _explore(tester);
    final names = nodes.map(_name).join(' | ');
    expect(names, contains('Unlock'));
    expect(names, contains('Forgot your PIN?'));
  });
}
