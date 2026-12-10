import 'package:celeau_cloud/core/theme/app_theme.dart';
import 'package:celeau_cloud/core/widgets/dialogs.dart';
import 'package:celeau_cloud/features/control/snapraid_flows.dart';
import 'package:celeau_cloud/services/snapraid/snapraid_status.dart';
import 'package:celeau_cloud/services/wake/wake_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

const _disks = [
  DataDiskMount(
    name: 'data3to1',
    path: '/srv/example/d1/',
    state: MountState.mounted,
    detail: '/dev/sdb1 ext4',
  ),
  DataDiskMount(
    name: 'data1to1',
    path: '/srv/example/d2/',
    state: MountState.notMounted,
  ),
];

Widget _app(Widget Function(BuildContext) home) => MaterialApp(
  theme: AppTheme.light(),
  home: Builder(builder: (context) => Scaffold(body: home(context))),
);

void main() {
  testWidgets('forcing needs the exact phrase, and shows unmounted disks', (
    tester,
  ) async {
    bool? answer;
    await tester.pumpWidget(
      _app(
        (context) => TextButton(
          onPressed: () async {
            answer = await typedConfirmDialog(
              context,
              title: 'Force the sync?',
              message: forceEmptyWarning,
              phrase: forceSyncPhrase,
              confirmLabel: 'Force sync',
              details: const DataDiskList(disks: _disks, warn: true),
            );
          },
          child: const Text('open'),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();

    expect(find.textContaining('data3to1'), findsOneWidget);
    expect(find.textContaining('NOT MOUNTED'), findsOneWidget);
    expect(find.textContaining('A data disk is not mounted'), findsOneWidget);

    FilledButton button() =>
        tester.widget<FilledButton>(find.widgetWithText(FilledButton, 'Force sync'));
    expect(button().onPressed, isNull);
    await tester.enterText(find.byType(TextField), 'force');
    await tester.pump();
    expect(button().onPressed, isNull, reason: 'case matters');
    await tester.enterText(find.byType(TextField), 'FORCE');
    await tester.pump();
    expect(button().onPressed, isNotNull);
    await tester.tap(find.widgetWithText(FilledButton, 'Force sync'));
    await tester.pumpAndSettle();
    expect(answer, isTrue);
  });

  testWidgets('a failed sync shows its exit code and the text of SnapRAID', (
    tester,
  ) async {
    const status = SyncStatus(
      SyncState.failed,
      exitCode: 2,
      detail: "use 'snapraid --force-empty sync'.",
    );
    await tester.pumpWidget(
      _app((_) => const SingleChildScrollView(child: SyncFailureBody(status: status))),
    );
    expect(find.textContaining('exit code: 2'), findsOneWidget);
    expect(find.textContaining('--force-empty'), findsWidgets);
    expect(find.textContaining('refused to sync'), findsOneWidget);
    expect(syncFailureText(status), startsWith('Exit code: 2'));
  });
}
