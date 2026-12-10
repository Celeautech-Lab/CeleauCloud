import 'package:celeau_cloud/app.dart';
import 'package:celeau_cloud/data/models/node.dart';
import 'package:celeau_cloud/features/dashboard/node_menu.dart';
import 'package:celeau_cloud/features/shell/nav_menu.dart';
import 'package:celeau_cloud/providers/core_providers.dart';
import 'package:celeau_cloud/providers/session_provider.dart';
import 'package:celeau_cloud/services/family/session.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

Future<void> _pumpApp(WidgetTester tester, Map<String, Object> prefs) async {
  SharedPreferences.setMockInitialValues(prefs);
  FlutterSecureStorage.setMockInitialValues({});
  final instance = await SharedPreferences.getInstance();
  await tester.pumpWidget(
    ProviderScope(
      retry: (_, _) => null,
      overrides: [sharedPreferencesProvider.overrideWithValue(instance)],
      child: const CeleauCloudApp(),
    ),
  );
  await tester.pumpAndSettle();
}

class _Member extends SessionNotifier {
  @override
  SessionState build() => const SessionState(
    session: CloudSession(
      server: 'http://127.0.0.1:1',
      username: 'kid',
      role: CloudRole.standard,
      home: '/users/kid',
      shared: '/Family',
    ),
  );
}

/// Names of the menu entries, top to bottom.
List<String> _menuOrder(WidgetTester tester, List<String> labels) {
  final menu = find.byType(NavMenu);
  double top(String label) => tester
      .getTopLeft(find.descendant(of: menu, matching: find.text(label)))
      .dy;
  return [...labels]..sort((a, b) => top(a).compareTo(top(b)));
}

Future<void> _pumpAs(
  WidgetTester tester,
  SessionNotifier Function() session, {
  Size? size,
}) async {
  if (size != null) {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
  }
  SharedPreferences.setMockInitialValues({
    'settings.v1': '{"onboardingDone":true,"autoRefreshSeconds":0}',
  });
  FlutterSecureStorage.setMockInitialValues({});
  final instance = await SharedPreferences.getInstance();
  await tester.pumpWidget(
    ProviderScope(
      retry: (_, _) => null,
      overrides: [
        sharedPreferencesProvider.overrideWithValue(instance),
        sessionProvider.overrideWith(session),
      ],
      child: const CeleauCloudApp(),
    ),
  );
  await tester.pump(const Duration(seconds: 1));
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

void main() {
  testWidgets('a standard account gets no administration and no SSH access', (tester) async {
    SharedPreferences.setMockInitialValues({
      'node.nas.config': '{"host":"100.64.0.1","username":"example"}',
    });
    FlutterSecureStorage.setMockInitialValues({
      'celeaucloud.node.nas.privateKey': 'example-key',
      'celeaucloud.node.nas.sudoPassword': 'example',
    });
    final instance = await SharedPreferences.getInstance();
    await tester.pumpWidget(
      ProviderScope(
        retry: (_, _) => null,
        overrides: [
          sharedPreferencesProvider.overrideWithValue(instance),
          sessionProvider.overrideWith(_Member.new),
        ],
        child: const CeleauCloudApp(),
      ),
    );
    await tester.pumpAndSettle();
    for (final label in ['Dashboard', 'Power', 'Consoles', 'NAS health']) {
      expect(find.text(label), findsNothing, reason: label);
    }
    // A standard account erases nothing: the settings wait, unused, for an
    // administrator.
    expect(instance.getString('node.nas.config'), isNotNull);
    expect(
      await const FlutterSecureStorage().readAll(),
      containsPair('celeaucloud.node.nas.privateKey', 'example-key'),
    );

    // The common interface: the Cloud and the personal settings.
    await tester.tap(find.text('Settings').last);
    await tester.pumpAndSettle();
    for (final label in ['Appearance', 'Change password', 'Sign out']) {
      expect(find.text(label), findsOneWidget, reason: label);
    }
    for (final label in ['Family & quotas', 'NAS Server', 'Logging']) {
      expect(find.text(label), findsNothing, reason: label);
    }
  });

  testWidgets('an administrator has the same interface and more entries', (tester) async {
    SharedPreferences.setMockInitialValues({
      'settings.v1': '{"onboardingDone":true,"autoRefreshSeconds":0}',
      'node.nas.config': '{"host":"100.64.0.1","username":"example"}',
    });
    FlutterSecureStorage.setMockInitialValues({});
    final instance = await SharedPreferences.getInstance();
    await tester.pumpWidget(
      ProviderScope(
        retry: (_, _) => null,
        overrides: [
          sharedPreferencesProvider.overrideWithValue(instance),
          sessionProvider.overrideWith(_Admin.new),
        ],
        child: const CeleauCloudApp(),
      ),
    );
    await tester.pump(const Duration(seconds: 1));
    const order = [
      'Cloud',
      'Dashboard',
      'Power',
      'Family & quotas',
      'SnapRAID',
      'Logs',
      'Consoles',
      'Settings',
    ];
    expect(_menuOrder(tester, [...order].reversed.toList()), order);
    // The settings of earlier versions now belong to this account.
    expect(instance.getString('node.nas.config'), isNull);
    expect(
      (await const FlutterSecureStorage().readAll()).keys,
      contains(startsWith('celeaucloud.ssh.')),
    );
  });

  testWidgets('server storage is in Settings, for administrators only', (
    tester,
  ) async {
    Future<void> openSettings(SessionNotifier Function() session) async {
      await _pumpAs(tester, session, size: const Size(1000, 1400));
      await tester.tap(find.text('Settings').last);
      await tester.pumpAndSettle();
    }

    await openSettings(_Admin.new);
    expect(find.text('Server storage'), findsOneWidget);
    expect(find.text('Cloud folder on the NAS'), findsOneWidget);
    await tester.tap(find.text('Backup to a USB drive'));
    await tester.pumpAndSettle();
    expect(find.widgetWithText(AppBar, 'Backup to a USB drive'), findsOneWidget);

    // A new app, not the one above updated.
    await tester.pumpWidget(const SizedBox());
    await openSettings(_Member.new);
    expect(find.text('Appearance'), findsOneWidget);
    for (final label in [
      'Server storage',
      'Cloud folder on the NAS',
      'Backup to a USB drive',
    ]) {
      expect(find.text(label), findsNothing, reason: label);
    }
  });

  test('the NAS menu names its folders along with its commands', () {
    expect(NodeEntry.commands.labelFor(NodeKind.nas), 'Commands & folders');
    expect(NodeEntry.commands.labelFor(NodeKind.pi), 'Commands');
    expect(NodeEntry.update.labelFor(NodeKind.nas), 'System update');
  });

  testWidgets('a member menu: Cloud, Wake, Settings', (tester) async {
    await _pumpAs(tester, _Member.new);
    const order = ['Cloud', 'Wake', 'Settings'];
    expect(_menuOrder(tester, ['Settings', 'Wake', 'Cloud']), order);
    await tester.tap(find.text('Wake'));
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('Wake NAS'), findsOneWidget);
    expect(find.text('Shut down NAS'), findsNothing);
    expect(find.text('Auto shutdown'), findsNothing);
  });

  testWidgets('on a phone the menu is a drawer behind ☰', (tester) async {
    await _pumpAs(tester, _Admin.new, size: const Size(390, 800));
    expect(find.byType(NavigationBar), findsNothing);
    expect(find.byType(NavMenu), findsNothing);
    await tester.tap(find.byTooltip('Menu'));
    await tester.pumpAndSettle();
    expect(find.byType(NavMenu), findsOneWidget);
    // Half the screen, but never too narrow for the labels.
    expect(tester.getSize(find.byType(Drawer)).width, 220);
    await tester.tap(find.text('Settings'));
    await tester.pump(const Duration(seconds: 1));
    await tester.pump(const Duration(seconds: 1));
    expect(find.byType(NavMenu), findsNothing);
    expect(find.text('Appearance'), findsOneWidget);
    // "Back" returns to the Cloud instead of leaving the app.
    await tester.binding.handlePopRoute();
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('Appearance'), findsNothing);
  });

  for (final size in const [Size(360, 640), Size(900, 500), Size(1400, 900)]) {
    testWidgets('every destination lays out at ${size.width.round()} px', (
      tester,
    ) async {
      await _pumpAs(tester, _Admin.new, size: size);
      final narrow = size.width < 800;
      for (final tab in HomeTab.values.reversed) {
        if (narrow) {
          await tester.tap(find.byTooltip('Menu'));
          await tester.pump(const Duration(seconds: 1));
        }
        final entry = find.descendant(
          of: find.byType(NavMenu),
          matching: find.text(tab.label),
        );
        await tester.ensureVisible(entry);
        await tester.pump(const Duration(milliseconds: 300));
        await tester.tap(entry);
        await tester.pump(const Duration(seconds: 1));
        await tester.pump(const Duration(seconds: 1));
        expect(tester.takeException(), isNull, reason: tab.label);
      }
    });
  }

  test('menus list the most used first', () {
    expect(HomeTab.of(admin: false), [HomeTab.cloud, HomeTab.settings]);
    expect(NodeEntry.of(NodeKind.nas).first, NodeEntry.shutdown);
    expect(NodeEntry.of(NodeKind.pi).last, NodeEntry.shutdown);
    expect(NodeEntry.of(NodeKind.nas), isNot(contains(NodeEntry.syncScript)));
  });

  testWidgets('first launch asks to sign in, with no admin screen', (tester) async {
    await _pumpApp(tester, {});
    expect(find.text('Welcome to CeleauCloud'), findsOneWidget);
    expect(find.text('Dashboard'), findsNothing);
  });

  testWidgets('App Lock shows the lock screen before anything else', (tester) async {
    await _pumpApp(tester, {'applock.enabled': true, 'applock.type': 'pin'});
    expect(find.text('Enter your PIN to unlock'), findsOneWidget);
    expect(find.text('Dashboard'), findsNothing);
  });
}
