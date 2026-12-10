import 'dart:convert';

import 'package:celeau_cloud/features/usb/usb_window.dart';
import 'package:celeau_cloud/providers/cloud_providers.dart';
import 'package:celeau_cloud/providers/core_providers.dart';
import 'package:celeau_cloud/providers/session_provider.dart';
import 'package:celeau_cloud/providers/usb_provider.dart';
import 'package:celeau_cloud/services/cloud/cloud_backend.dart';
import 'package:celeau_cloud/services/family/session.dart';
import 'package:celeau_cloud/services/ssh/remote_command.dart';
import 'package:celeau_cloud/services/usb/usb_scanner.dart';
import 'package:celeau_cloud/services/usb/usb_service.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

FbItem _item(String path, {bool dir = false}) =>
    FbItem(path: path, name: fbPath.basename(path), isDir: dir, size: dir ? null : 1);

class _Backend implements CloudBackend {
  @override
  Future<FbListing> list(String path) async => FbListing(
    folder: _item(path, dir: true),
    items: switch (path) {
      '/' => [
        _item('/users', dir: true),
        _item('/.celeau-admin', dir: true),
        _item('/Family', dir: true),
      ],
      '/users' => [_item('/users/kid', dir: true)],
      _ => [_item('$path/secret.txt')],
    },
  );

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Shell implements UsbShell {
  @override
  Future<CommandResult> run(String script, {required bool asRoot}) async {
    final disks = jsonEncode({
      'blockdevices': [
        {
          'path': '/dev/sdb',
          'type': 'disk',
          'tran': 'usb',
          'children': [
            {'path': '/dev/sdb1', 'fstype': 'exfat', 'uuid': 'u', 'mountpoint': '/media/x'},
          ],
        },
      ],
    });
    return CommandResult(
      exitCode: 0,
      stdout: script.startsWith('find ')
          ? 'f\tf\t5\t0\tphoto.jpg\u0000'
          : '@@LSBLK\n$disks\n@@MOUNTS\n@@DF\n@@FSTAB\n@@UNITS\n@@SNAPRAID\n@@END\n',
      stderr: '',
    );
  }

  @override
  Future<LiveCommand> stream(String script, {required bool asRoot}) =>
      throw UnimplementedError();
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

Future<void> _pump(WidgetTester tester, Size size) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  SharedPreferences.setMockInitialValues({
    'settings.v1': jsonEncode({'cloudRootOnNas': '/srv/example/cloud'}),
  });
  FlutterSecureStorage.setMockInitialValues({});
  final prefs = await SharedPreferences.getInstance();
  await tester.pumpWidget(
    ProviderScope(
      retry: (_, _) => null,
      overrides: [
        sharedPreferencesProvider.overrideWithValue(prefs),
        sessionProvider.overrideWith(_Admin.new),
        cloudBackendProvider.overrideWithValue(_Backend()),
        usbShellProvider.overrideWithValue(_Shell()),
      ],
      child: const MaterialApp(
        home: UsbWindow(
          volume: UsbVolume(device: '/dev/sdb1', disk: '/dev/sdb', uuid: 'u', fsType: 'exfat'),
          announce: true,
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('wide: the drive and the cloud side by side', (tester) async {
    await _pump(tester, const Size(1300, 800));
    expect(find.text('USB drive connected'), findsOneWidget);
    expect(find.text('photo.jpg'), findsOneWidget);
    expect(find.text('Family'), findsOneWidget);
    expect(find.text('.celeau-admin'), findsNothing);
    // Nothing goes from the cloud to the drive.
    expect(find.byType(Checkbox), findsOneWidget);
    expect(find.text('Move'), findsNothing);
    expect(find.text('Copy to Cloud root'), findsOneWidget);

    await tester.tap(find.byType(Checkbox).first);
    await tester.pumpAndSettle();
    expect(find.text('1 selected'), findsOneWidget);
    expect(find.text('Eject'), findsOneWidget);

    // A member's folder is a destination, its content stays private.
    await tester.tap(find.text('users'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('kid'));
    await tester.pumpAndSettle();
    expect(find.text("A member's folder"), findsOneWidget);
    expect(find.text('secret.txt'), findsNothing);
    expect(find.text('Copy to kid'), findsOneWidget);
  });

  testWidgets('phone: one pane at a time', (tester) async {
    await _pump(tester, const Size(380, 760));
    expect(find.text('photo.jpg'), findsOneWidget);
    await tester.tap(find.text('Destination'));
    await tester.pumpAndSettle();
    expect(find.text('Family'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
