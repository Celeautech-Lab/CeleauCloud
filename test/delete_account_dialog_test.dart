import 'package:celeau_cloud/core/theme/app_theme.dart';
import 'package:celeau_cloud/features/family/delete_account_dialog.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  late List<bool?> answers;

  Future<void> open(WidgetTester tester, {bool canDeleteFiles = true}) async {
    answers = [];
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light(),
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () async => answers.add(
                await showDeleteAccountDialog(
                  context,
                  name: 'kid',
                  used: 2048,
                  canDeleteFiles: canDeleteFiles,
                ),
              ),
              child: const Text('open'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
  }

  FilledButton button(WidgetTester tester) =>
      tester.widget<FilledButton>(find.byType(FilledButton));

  testWidgets('the files are kept unless asked', (tester) async {
    await open(tester);
    expect(tester.widget<Checkbox>(find.byType(Checkbox)).value, isFalse);
    expect(find.byType(TextField), findsNothing);
    await tester.tap(find.text('Delete account'));
    await tester.pumpAndSettle();
    expect(answers, [false]);
  });

  testWidgets('deleting the files needs the exact name', (tester) async {
    // A narrow phone: nothing may overflow.
    tester.view.physicalSize = const Size(320, 560);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await open(tester);
    await tester.tap(find.byType(Checkbox));
    await tester.pumpAndSettle();
    expect(button(tester).onPressed, isNull);
    await tester.enterText(find.byType(TextField), 'Kid');
    await tester.pump();
    expect(button(tester).onPressed, isNull, reason: 'case matters');
    await tester.enterText(find.byType(TextField), 'kid');
    await tester.pump();
    await tester.tap(find.text('Delete account and files'));
    await tester.pumpAndSettle();
    expect(answers, [true]);
  });

  testWidgets('unticking asks for nothing more, cancelling does nothing', (
    tester,
  ) async {
    await open(tester);
    await tester.tap(find.byType(Checkbox));
    await tester.pumpAndSettle();
    await tester.tap(find.byType(Checkbox));
    await tester.pumpAndSettle();
    expect(button(tester).onPressed, isNotNull);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(answers, [null]);
  });

  testWidgets('no choice without a personal folder', (tester) async {
    await open(tester, canDeleteFiles: false);
    expect(find.byType(Checkbox), findsNothing);
  });
}
