import 'dart:convert';

import 'package:celeau_cloud/features/usb/usb_backup_page.dart';
import 'package:celeau_cloud/providers/core_providers.dart';
import 'package:celeau_cloud/providers/usb_provider.dart';
import 'package:celeau_cloud/services/ssh/remote_command.dart';
import 'package:celeau_cloud/services/usb/usb_scanner.dart';
import 'package:celeau_cloud/services/usb/usb_service.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _drive = UsbVolume(
  device: '/dev/sdb1',
  disk: '/dev/sdb',
  uuid: 'u',
  fsType: 'vfat',
  mountPoint: '/media/celeau-usb/u',
);

class _NoShell implements UsbShell {
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// A FAT32 drive, with [big] files too large for it in the cloud.
class _Usb extends UsbService {
  _Usb(this.big)
    : super(
        _NoShell(),
        cloudRoot: '/srv/example/cloud',
        transfersAsRoot: false,
      );

  final int big;
  int copies = 0;

  @override
  Future<List<String>> backupUnits() async => ['Family'];

  @override
  Future<UsbScan> scan() async => const UsbScan([_drive]);

  @override
  Future<UsbVolume> mount(UsbVolume volume) async => volume;

  @override
  Future<int> backupBigFiles(
    List<String> units, {
    bool includeTrash = false,
  }) async => big;

  @override
  Future<LiveCommand> backupToUsb(
    UsbVolume volume,
    List<String> units, {
    required String job,
    bool mirrorDeletions = false,
    bool includeTrash = false,
  }) async {
    copies++;
    throw const UsbException('Not run in a test.');
  }
}

Future<void> _pump(WidgetTester tester, _Usb usb) async {
  tester.view.physicalSize = const Size(380, 1400);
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
        usbServiceProvider.overrideWithValue(usb),
      ],
      child: const MaterialApp(home: UsbBackupPage()),
    ),
  );
  await tester.pumpAndSettle();
}

Future<void> _start(WidgetTester tester) async {
  await tester.tap(find.text('Choose the drive and start'));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('FAT32 with large files: warned before copying', (tester) async {
    final usb = _Usb(3);
    await _pump(tester, usb);
    await _start(tester);
    expect(
      find.textContaining(
        'This drive is FAT32: 3 file(s) over 4 GiB cannot be copied.',
      ),
      findsOneWidget,
    );
    expect(usb.copies, 0);

    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(usb.copies, 0);
    // The drive was mounted: it can still be ejected.
    expect(find.text('Eject the drive'), findsOneWidget);

    await _start(tester);
    await tester.tap(find.text('Copy the rest'));
    await tester.pumpAndSettle();
    expect(usb.copies, 1);
  });

  testWidgets('FAT32 without large files: no question', (tester) async {
    final usb = _Usb(0);
    await _pump(tester, usb);
    await _start(tester);
    expect(find.textContaining('FAT32'), findsNothing);
    expect(usb.copies, 1);
  });
}
