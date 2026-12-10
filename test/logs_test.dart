import 'package:celeau_cloud/data/models/log_entry.dart';
import 'package:celeau_cloud/data/storage/log_file_store.dart';
import 'package:celeau_cloud/features/logs/logs_page.dart';
import 'package:celeau_cloud/providers/core_providers.dart';
import 'package:celeau_cloud/providers/log_provider.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

Future<ProviderContainer> _container() async {
  SharedPreferences.setMockInitialValues({});
  final prefs = await SharedPreferences.getInstance();
  final container = ProviderContainer(
    retry: (_, _) => null,
    overrides: [
      sharedPreferencesProvider.overrideWithValue(prefs),
      logFileStoreProvider.overrideWithValue(LogFileStore.memory()),
    ],
  );
  addTearDown(container.dispose);
  return container;
}

void main() {
  test('every category is in exactly one journal', () {
    for (final c in LogCategory.values) {
      expect(LogJournal.values.where((j) => j.holds(c)), hasLength(1), reason: c.name);
      expect(LogJournal.of(c).holds(c), isTrue);
    }
    expect(LogJournal.of(LogCategory.app), LogJournal.app);
    expect(LogJournal.of(LogCategory.connection), LogJournal.app);
    expect(LogJournal.of(LogCategory.files), LogJournal.activity);
    expect(LogJournal.of(LogCategory.usb), LogJournal.activity);
    expect(LogJournal.of(LogCategory.power), LogJournal.activity);
  });

  test('clearing one journal keeps the other', () async {
    final container = await _container();
    final log = container.read(activityLogProvider.notifier)
      ..info(LogCategory.app, 'App started')
      ..error(LogCategory.connection, 'Connection failed')
      ..info(LogCategory.files, 'Uploaded')
      ..info(LogCategory.power, 'Wake-up requested');
    await Future<void>.delayed(Duration.zero);
    expect(container.read(activityLogProvider), hasLength(4));
    await log.clear(journal: LogJournal.activity);
    expect(
      container.read(activityLogProvider).map((e) => e.message),
      ['App started', 'Connection failed'],
    );
    await log.clear();
    expect(container.read(activityLogProvider), isEmpty);
  });

  testWidgets('one journal per tab, recording settings in the menu', (tester) async {
    final container = await _container();
    container.read(activityLogProvider.notifier)
      ..info(LogCategory.app, 'App started')
      ..error(LogCategory.connection, 'Connection to the NAS failed')
      ..info(LogCategory.files, 'Uploaded a photo')
      ..info(LogCategory.snapraid, 'Express sync started');
    await tester.pump();
    tester.view.physicalSize = const Size(1000, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(home: LogsPage()),
      ),
    );
    await tester.pumpAndSettle();

    // App logs: the app itself.
    expect(find.text('App started'), findsOneWidget);
    expect(find.text('Connection to the NAS failed'), findsOneWidget);
    expect(find.text('Uploaded a photo'), findsNothing);
    expect(find.text('All (2)'), findsOneWidget);
    // The recording settings are not a tab: no switch on this page.
    expect(find.text('Record the logs'), findsNothing);

    await tester.tap(find.text('Activity logs'));
    await tester.pumpAndSettle();
    expect(find.text('Uploaded a photo'), findsOneWidget);
    expect(find.text('Express sync started'), findsOneWidget);
    expect(find.text('App started'), findsNothing);
    expect(find.text('All (2)'), findsOneWidget);
    expect(find.text('Record the logs'), findsNothing);

    // The menu opens them.
    await tester.tap(find.byTooltip('More'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Recording settings'));
    await tester.pumpAndSettle();
    expect(find.text('Record the logs'), findsOneWidget);
    expect(find.text('Delete entries older than'), findsOneWidget);
    await tester.tap(find.text('Done'));
    await tester.pumpAndSettle();
    expect(find.text('Record the logs'), findsNothing);

    // Clearing empties this journal only.
    await tester.tap(find.byTooltip('Clear this journal'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Clear'));
    await tester.pumpAndSettle();
    expect(find.text('Uploaded a photo'), findsNothing);
    await tester.tap(find.text('App logs'));
    await tester.pumpAndSettle();
    expect(find.text('App started'), findsOneWidget);
  });
}
