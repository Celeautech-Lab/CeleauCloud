import 'package:celeau_cloud/features/cloud/share_dialog.dart';
import 'package:celeau_cloud/features/cloud/shares_page.dart';
import 'package:celeau_cloud/providers/cloud_providers.dart';
import 'package:celeau_cloud/providers/core_providers.dart';
import 'package:celeau_cloud/providers/session_provider.dart';
import 'package:celeau_cloud/services/cloud/cloud_backend.dart';
import 'package:celeau_cloud/services/family/session.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Links in memory, for the screens.
class _Backend implements CloudBackend {
  final links = <CloudShare>[
    const CloudShare(hash: 'mine', path: '/Family/trip', userId: 1),
    CloudShare(
      hash: 'theirs',
      path: '/users/kid/diary.txt',
      userId: 2,
      expires: DateTime(2030),
      hasPassword: true,
    ),
  ];
  final deleted = <String>[];
  (String, Duration?, String)? created;
  CloudException? refuse;

  @override
  Future<List<CloudShare>> listShares() async => links;

  @override
  Future<CloudShare> createShare(
    String path, {
    Duration? lifetime,
    String password = '',
  }) async {
    if (refuse != null) throw refuse!;
    created = (path, lifetime, password);
    return CloudShare(hash: 'new', path: path, userId: 1);
  }

  @override
  Future<void> deleteShare(String hash) async {
    deleted.add(hash);
    links.removeWhere((s) => s.hash == hash);
  }

  @override
  Uri shareUrl(CloudShare share) =>
      Uri.parse('http://100.64.0.1:8080/share/${share.hash}');

  @override
  Future<CloudUser> currentUser() async => const CloudUser(
    id: 1,
    username: 'owner',
    permissions: CloudPermissions(admin: true),
  );

  @override
  Future<List<CloudUser>> listUsers() async => const [
    CloudUser(id: 2, username: 'kid', permissions: CloudPermissions.member),
  ];

  @override
  Future<bool> exists(String path) async => false;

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

Future<void> _pump(WidgetTester tester, _Backend backend, Widget home) async {
  SharedPreferences.setMockInitialValues({});
  FlutterSecureStorage.setMockInitialValues({});
  final prefs = await SharedPreferences.getInstance();
  tester.view.physicalSize = const Size(380, 760);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    ProviderScope(
      retry: (_, _) => null,
      overrides: [
        sharedPreferencesProvider.overrideWithValue(prefs),
        sessionProvider.overrideWith(_Admin.new),
        cloudBackendProvider.overrideWithValue(backend),
      ],
      child: MaterialApp(home: home),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('making a link: options, copy, Tailscale warning', (tester) async {
    final backend = _Backend();
    final copied = <String>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') {
          copied.add((call.arguments as Map)['text'] as String);
        }
        return null;
      },
    );
    await _pump(
      tester,
      backend,
      Builder(
        builder: (context) => TextButton(
          onPressed: () => showShareDialog(context, path: '/Family/trip', isDir: true),
          child: const Text('go'),
        ),
      ),
    );
    await tester.tap(find.text('go'));
    await tester.pumpAndSettle();
    expect(find.text(tailscaleOnly), findsOneWidget);
    await tester.tap(find.text('Permanent'));
    await tester.enterText(find.byType(TextField), 'secret');
    await tester.tap(find.text('Create link'));
    await tester.pumpAndSettle();
    expect(backend.created, ('/Family/trip', null, 'secret'));
    expect(find.text(tailscaleOnly), findsOneWidget);
    await tester.tap(find.text('Copy link'));
    await tester.pumpAndSettle();
    expect(find.text('Link copied'), findsOneWidget);
    expect(copied, ['http://100.64.0.1:8080/share/new']);
    expect(tester.takeException(), isNull);
  });

  testWidgets('phone: a refused link says why, in sight', (tester) async {
    const refused =
        'Your account is not allowed to share. An administrator can allow it in '
        '"Family & quotas".';
    final backend = _Backend()
      ..refuse = const CloudException('Permission denied.', statusCode: 403);
    await _pump(
      tester,
      backend,
      Builder(
        builder: (context) => TextButton(
          onPressed: () =>
              showShareDialog(context, path: '/Family/trip', isDir: true),
          child: const Text('go'),
        ),
      ),
    );
    await tester.tap(find.text('go'));
    await tester.pumpAndSettle();
    // The keyboard takes half of the screen, with the password field.
    tester.view.viewInsets = const FakeViewPadding(bottom: 360);
    await tester.showKeyboard(find.byType(TextField));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byType(TextField));
    await tester.tap(find.text('Create link'));
    await tester.pumpAndSettle();
    expect(find.text(refused).hitTestable(), findsOneWidget);
    expect(tester.testTextInput.hasAnyClients, isFalse);
    expect(tester.takeException(), isNull);
  });

  testWidgets("another member's private link: revoke, no name, no copy", (tester) async {
    final backend = _Backend();
    await _pump(tester, backend, const SharesPage());
    expect(find.text('/Family/trip'), findsOneWidget);
    expect(find.textContaining('diary'), findsNothing);
    expect(find.text('Something in the folder of kid'), findsOneWidget);
    expect(find.byTooltip('Copy link'), findsOneWidget);
    expect(find.byTooltip('Revoke'), findsNWidgets(2));

    await tester.tap(find.byTooltip('Revoke').last);
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Revoke'));
    await tester.pumpAndSettle();
    expect(backend.deleted, ['theirs']);
    expect(find.text('Something in the folder of kid'), findsNothing);
    expect(tester.takeException(), isNull);
  });
}
