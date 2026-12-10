import 'package:celeau_cloud/features/cloud/cloud_page.dart';
import 'package:celeau_cloud/features/cloud/cloud_toolbar.dart';
import 'package:celeau_cloud/providers/cloud_providers.dart';
import 'package:celeau_cloud/providers/core_providers.dart';
import 'package:celeau_cloud/providers/express_sync_provider.dart';
import 'package:celeau_cloud/providers/parity_provider.dart';
import 'package:celeau_cloud/providers/session_provider.dart';
import 'package:celeau_cloud/providers/wake_provider.dart';
import 'package:celeau_cloud/services/cloud/cloud_backend.dart';
import 'package:celeau_cloud/services/family/session.dart';
import 'package:celeau_cloud/services/wake/wake_service.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

FbItem _item(String path, {bool dir = false}) =>
    FbItem(path: path, name: fbPath.basename(path), isDir: dir, size: dir ? null : 1);

/// Only what browsing needs.
class _Backend implements CloudBackend {
  final moves = <(String, String)>[];

  @override
  Uri get baseUrl => Uri.parse('http://127.0.0.1:1');

  @override
  Future<FbListing> list(String path) async => FbListing(
    folder: _item(path, dir: true),
    items: path == '/'
        ? [_item('/album', dir: true), _item('/a.pdf'), _item('/b.pdf'), _item('/c.pdf')]
        : [_item('$path/inside.pdf')],
  );

  @override
  Future<void> move(String path, String folder) async => moves.add((path, folder));

  @override
  Future<List<CloudShare>> listShares() async => const [];

  @override
  Future<List<FbItem>> listRecursive(String path) async => const [];

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Admin extends SessionNotifier {
  @override
  SessionState build() => const SessionState(
    session: CloudSession(
      server: 'http://127.0.0.1:1',
      username: 'owner',
      role: CloudRole.admin,
      home: '/',
    ),
  );
}

/// A family member, with or without the right to share.
class _Member extends SessionNotifier {
  _Member(this.canShare);

  final bool canShare;

  @override
  SessionState build() => SessionState(session: _session(canShare));

  static CloudSession _session(bool canShare) => CloudSession(
    server: 'http://127.0.0.1:1',
    username: 'kid',
    role: CloudRole.standard,
    home: '/',
    canShare: canShare,
  );

  /// As after the server was asked again.
  void allow(bool value) => state = SessionState(session: _session(value));
}

/// The Pi, answering what the test says.
class _Pi extends WakeService {
  _Pi() : super(baseUrl: Uri.parse('http://127.0.0.1:1'), token: () async => 't');

  SyncStart answer = SyncStart.started;
  SyncState state = SyncState.idle;
  int starts = 0;

  @override
  Future<SyncStart> startSync() async {
    starts++;
    if (answer.running) state = SyncState.running;
    return answer;
  }

  @override
  Future<SyncStatus> syncStatus() async => SyncStatus(state);
}

Future<void> _pump(
  WidgetTester tester,
  _Backend backend, {
  WakeService? pi,
  SessionNotifier Function()? session,
}) async {
  SharedPreferences.setMockInitialValues({});
  FlutterSecureStorage.setMockInitialValues({});
  final prefs = await SharedPreferences.getInstance();
  await tester.pumpWidget(
    ProviderScope(
      retry: (_, _) => null,
      overrides: [
        sharedPreferencesProvider.overrideWithValue(prefs),
        sessionProvider.overrideWith(session ?? _Admin.new),
        cloudBackendProvider.overrideWithValue(backend),
        cloudSetupProvider.overrideWithValue(CloudSetupState.ready),
        thumbnailLoaderProvider.overrideWithValue(null),
        lastParityProvider.overrideWith((ref) async => null),
        if (pi != null) wakeServiceProvider.overrideWithValue(pi),
        syncPollIntervalProvider.overrideWithValue(const Duration(seconds: 1)),
      ],
      child: const MaterialApp(home: CloudPage()),
    ),
  );
  await tester.pumpAndSettle();
}

Future<void> _click(
  WidgetTester tester,
  String name,
  LogicalKeyboardKey modifier,
) async {
  await tester.sendKeyDownEvent(modifier);
  await tester.tap(find.text(name));
  await tester.sendKeyUpEvent(modifier);
  await tester.pumpAndSettle();
}

Future<void> _press(WidgetTester tester, LogicalKeyboardKey key) async {
  await tester.sendKeyEvent(key);
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('desktop: selection and keyboard shortcuts', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    tester.view.physicalSize = const Size(1400, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await _pump(tester, _Backend());

    await _click(tester, 'a.pdf', LogicalKeyboardKey.controlLeft);
    expect(find.text('1 selected'), findsOneWidget);
    await _click(tester, 'c.pdf', LogicalKeyboardKey.shiftLeft);
    expect(find.text('3 selected'), findsOneWidget);
    await _press(tester, LogicalKeyboardKey.escape);
    expect(find.textContaining('selected'), findsNothing);

    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyA);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pumpAndSettle();
    expect(find.text('4 selected'), findsOneWidget);

    await _press(tester, LogicalKeyboardKey.delete);
    expect(find.text('Move to the trash?'), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    await _press(tester, LogicalKeyboardKey.escape);

    await _click(tester, 'b.pdf', LogicalKeyboardKey.controlLeft);
    await _press(tester, LogicalKeyboardKey.f2);
    expect(find.text('New name'), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    await _press(tester, LogicalKeyboardKey.escape);

    // Enter opens the selected folder, Backspace goes back up.
    await _click(tester, 'album', LogicalKeyboardKey.controlLeft);
    await _press(tester, LogicalKeyboardKey.enter);
    expect(find.text('inside.pdf'), findsOneWidget);
    await _press(tester, LogicalKeyboardKey.backspace);
    expect(find.text('a.pdf'), findsOneWidget);
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('desktop: dragging a file onto a folder moves it', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    tester.view.physicalSize = const Size(1400, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final backend = _Backend();
    await _pump(tester, backend);

    final gesture = await tester.startGesture(
      tester.getCenter(find.text('a.pdf')),
      kind: PointerDeviceKind.mouse,
    );
    await tester.pump();
    await gesture.moveBy(const Offset(-20, 0));
    await tester.pump();
    await gesture.moveTo(tester.getCenter(find.text('album')));
    await tester.pump();
    await gesture.up();
    await tester.pumpAndSettle();
    expect(backend.moves, [('/a.pdf', '/album')]);
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('phone: long press selects, back leaves the selection', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await _pump(tester, _Backend());

    await tester.longPress(find.text('a.pdf'));
    await tester.pumpAndSettle();
    expect(find.text('1 selected'), findsOneWidget);
    await tester.tap(find.text('b.pdf'));
    await tester.pumpAndSettle();
    expect(find.text('2 selected'), findsOneWidget);
    await tester.tap(find.byTooltip('Select all'));
    await tester.pumpAndSettle();
    expect(find.text('4 selected'), findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.textContaining('selected'), findsNothing);

    // A PDF can be opened and downloaded.
    await tester.tap(find.byTooltip('Actions').last);
    await tester.pumpAndSettle();
    for (final label in ['Open', 'Download', 'Send file', 'Share by link', 'Rename', 'Details']) {
      expect(find.text(label), findsOneWidget, reason: label);
    }
    await tester.tap(find.text('Details'));
    await tester.pumpAndSettle();
    expect(find.text('Open'), findsOneWidget);
    expect(find.text('Download'), findsOneWidget);
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('toolbar: every tool, most used on the left', (tester) async {
    tester.view.physicalSize = const Size(1400, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await _pump(tester, _Backend());

    const order = [
      'Upload',
      'New folder',
      'Share',
      'Select',
      'Sort',
      'Grid view',
      'Refresh',
      'Express Sync: set up the wake service in Settings',
      'Transfers',
      'More actions',
    ];
    final grid = find.byTooltip('Grid view').evaluate().isNotEmpty;
    final names = [
      for (final name in order)
        if (name == 'Grid view' && !grid) 'List view' else name,
    ];
    final left = [
      for (final name in names)
        tester.getCenter(find.byTooltip(name).first).dx,
    ];
    expect(left, [...left]..sort());
    // Above the search field.
    expect(
      tester.getCenter(find.byTooltip('Upload')).dy,
      lessThan(tester.getCenter(find.byType(TextField)).dy),
    );
    // Without a wake service, Express Sync cannot be pressed.
    final express = find.descendant(
      of: find.byType(CloudToolbar),
      matching: find.widgetWithIcon(IconButton, Icons.bolt),
    );
    expect(tester.widget<IconButton>(express).onPressed, isNull);
    expect(find.byType(FloatingActionButton), findsNothing);

    // "Select" starts selecting before anything is chosen.
    await tester.tap(find.byTooltip('Select'));
    await tester.pumpAndSettle();
    expect(find.text('0 selected'), findsOneWidget);
    await tester.tap(find.text('a.pdf'));
    await tester.pumpAndSettle();
    expect(find.text('1 selected'), findsOneWidget);
    await tester.tap(find.byTooltip('Select'));
    await tester.pumpAndSettle();
    expect(find.textContaining('selected'), findsNothing);
  });

  testWidgets('toolbar: on a phone the least used move into ⋮', (tester) async {
    tester.view.physicalSize = const Size(360, 740);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await _pump(tester, _Backend());

    expect(find.byTooltip('Upload'), findsOneWidget);
    expect(find.byTooltip('Transfers'), findsNothing);
    await tester.tap(find.byTooltip('More actions'));
    await tester.pumpAndSettle();
    for (final label in ['Refresh', 'Transfers', 'My shared links', 'Phone backup']) {
      expect(find.text(label), findsOneWidget, reason: label);
    }
    expect(find.text('FileBrowser settings'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('sharing is only offered to an account that may share', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1400, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final member = _Member(false);
    await _pump(tester, _Backend(), session: () => member);

    Future<void> expectSharing(Matcher found) async {
      expect(find.byTooltip('Share'), found);

      await tester.tap(find.byTooltip('Actions').last);
      await tester.pumpAndSettle();
      expect(find.text('Rename'), findsOneWidget);
      expect(find.text('Share by link'), found);
      await tester.tapAt(const Offset(2, 2));
      await tester.pumpAndSettle();

      await tester.tap(find.byTooltip('More actions'));
      await tester.pumpAndSettle();
      expect(find.text('Trash'), findsOneWidget);
      expect(find.text('My shared links'), found);
      await tester.tapAt(const Offset(2, 2));
      await tester.pumpAndSettle();

      // One selected item: the menu of the selection bar.
      await tester.tap(find.byTooltip('Select'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('a.pdf'));
      await tester.pumpAndSettle();
      await tester.tap(
        find.descendant(
          of: find.byType(AppBar),
          matching: find.byTooltip('More actions'),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Details'), findsOneWidget);
      expect(find.text('Share by link'), found);
      await tester.tapAt(const Offset(2, 700));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Clear selection'));
      await tester.pumpAndSettle();
    }

    await expectSharing(findsNothing);
    // The administrator allows it while the app is open.
    member.allow(true);
    await tester.pumpAndSettle();
    await expectSharing(findsOneWidget);
  });

  test('toolbar keeps room for ⋮', () {
    expect(toolbarCapacity(9, 1000, 48), 9);
    expect(toolbarCapacity(8, 344, 48), 6);
    expect(toolbarCapacity(8, 40, 48), 0);
  });

  testWidgets('Express Sync: off server, then a sync until its end', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1400, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final pi = _Pi()..answer = SyncStart.nasOff;
    await _pump(tester, _Backend(), pi: pi);

    Future<void> press(String tooltip) async {
      await tester.tap(find.byTooltip(tooltip));
      await tester.pump(const Duration(milliseconds: 500));
      await tester.tap(find.text('Start sync'));
      await tester.pump(const Duration(milliseconds: 200));
      await tester.pump(const Duration(milliseconds: 500));
    }

    await press('Express Sync');
    expect(find.text('The server is off: wake it first.'), findsOneWidget);
    expect(find.text('Wake'), findsOneWidget);
    await tester.pumpAndSettle(const Duration(seconds: 5));

    pi.answer = SyncStart.started;
    await press('Express Sync');
    expect(find.text('Sync started on the server.'), findsOneWidget);
    expect(find.byTooltip('Express Sync: running'), findsOneWidget);
    expect(pi.starts, 2);

    pi.state = SyncState.done;
    await tester.pump(const Duration(seconds: 1));
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.byTooltip('Express Sync'), findsOneWidget);
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('Sync finished.'), findsOneWidget);
    await tester.pumpAndSettle(const Duration(seconds: 5));
  });
}
