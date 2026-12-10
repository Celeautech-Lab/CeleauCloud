import 'dart:async';
import 'dart:convert';

import 'package:celeau_cloud/data/models/node.dart';
import 'package:celeau_cloud/features/terminal/terminal_input.dart';
import 'package:celeau_cloud/features/terminal/terminal_page.dart';
import 'package:celeau_cloud/providers/core_providers.dart';
import 'package:celeau_cloud/providers/nodes_provider.dart';
import 'package:celeau_cloud/providers/terminal_provider.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:xterm/xterm.dart';

void main() {
  group('keys', () {
    TerminalKeyAction press(
      LogicalKeyboardKey key, {
      bool control = true,
      bool shift = false,
      bool alt = false,
      bool meta = false,
      bool selected = false,
    }) => terminalKeyAction(
      key: key,
      control: control,
      shift: shift,
      alt: alt,
      meta: meta,
      hasSelection: selected,
    );

    test('Ctrl+C copies only when text is selected, else interrupts', () {
      expect(press(LogicalKeyboardKey.keyC, selected: true), TerminalKeyAction.copy);
      expect(press(LogicalKeyboardKey.keyC), TerminalKeyAction.none);
    });

    test('Ctrl+Shift+C always copies, Ctrl+V and Ctrl+Shift+V always paste', () {
      expect(press(LogicalKeyboardKey.keyC, shift: true), TerminalKeyAction.copy);
      expect(
        press(LogicalKeyboardKey.keyC, shift: true, selected: true),
        TerminalKeyAction.copy,
      );
      expect(press(LogicalKeyboardKey.keyV), TerminalKeyAction.paste);
      expect(press(LogicalKeyboardKey.keyV, shift: true), TerminalKeyAction.paste);
    });

    test('everything else belongs to the shell', () {
      expect(press(LogicalKeyboardKey.keyC, control: false, selected: true), TerminalKeyAction.none);
      expect(press(LogicalKeyboardKey.keyV, control: false), TerminalKeyAction.none);
      // Ctrl+A, Ctrl+D, Ctrl+Z...
      for (final key in [LogicalKeyboardKey.keyA, LogicalKeyboardKey.keyD, LogicalKeyboardKey.keyZ]) {
        expect(press(key, selected: true), TerminalKeyAction.none);
      }
      expect(press(LogicalKeyboardKey.keyC, alt: true, selected: true), TerminalKeyAction.none);
      expect(press(LogicalKeyboardKey.keyC, meta: true, selected: true), TerminalKeyAction.none);
    });

    test('a right click copies a selection, else pastes', () {
      expect(rightClickAction(hasSelection: true), TerminalKeyAction.copy);
      expect(rightClickAction(hasSelection: false), TerminalKeyAction.paste);
    });
  });

  group('clicks', () {
    test('three close clicks, then a fresh series', () {
      final clicks = ClickCounter();
      final t = DateTime.utc(2030);
      const here = Offset(10, 10);
      expect(clicks.register(t, here), 1);
      expect(clicks.register(t.add(const Duration(milliseconds: 200)), here), 2);
      expect(clicks.register(t.add(const Duration(milliseconds: 400)), here), 3);
      expect(clicks.register(t.add(const Duration(milliseconds: 600)), here), 1);
    });

    test('a pause or a move starts again', () {
      final clicks = ClickCounter();
      final t = DateTime.utc(2030);
      expect(clicks.register(t, Offset.zero), 1);
      expect(clicks.register(t.add(const Duration(seconds: 2)), Offset.zero), 1);
      expect(clicks.register(t.add(const Duration(seconds: 2, milliseconds: 100)), const Offset(100, 0)), 1);
      expect(clicks.register(t.add(const Duration(seconds: 2, milliseconds: 200)), const Offset(102, 0)), 2);
    });
  });

  group('a long line', () {
    test('is taken whole, over every row it wraps on', () {
      final terminal = Terminal(maxLines: 100)..resize(10, 5);
      terminal.write('${'x' * 25}\r\nshort\r\n');
      // 25 characters wrap over three rows of ten.
      final rows = lineRows(terminal.buffer, 1);
      expect((rows.top, rows.bottom), (0, 2));
      expect(lineRows(terminal.buffer, 2).top, 0);
      final next = lineRows(terminal.buffer, 3);
      expect((next.top, next.bottom), (3, 3));
      final controller = TerminalController();
      selectLine(terminal, controller, 1);
      expect(terminal.buffer.getText(controller.selection), 'x' * 25);
    });
  });

  group('in the console', () {
    late _Shell shell;
    String? clipboard;

    Future<void> open(WidgetTester tester, {TargetPlatform platform = TargetPlatform.windows}) async {
      debugDefaultTargetPlatformOverride = platform;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      clipboard = null;
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
        if (call.method == 'Clipboard.setData') {
          clipboard = (call.arguments as Map)['text'] as String?;
        }
        if (call.method == 'Clipboard.getData') return {'text': clipboard};
        return null;
      });
      addTearDown(() => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, null));
      shell = _Shell();
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      tester.view.physicalSize = const Size(1000, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        ProviderScope(
          retry: (_, _) => null,
          overrides: [
            sharedPreferencesProvider.overrideWithValue(prefs),
            nodeConfigsProvider.overrideWith(_Configured.new),
            terminalSessionProvider.overrideWith(
              (ref, node) => TerminalSession(
                node: node,
                log: (_, _, _) {},
                open: (_, _) async => node == NodeKind.nas ? shell : _Shell(),
              ),
            ),
          ],
          child: const MaterialApp(home: TerminalPage()),
        ),
      );
      await tester.pumpAndSettle();
      // Start from an empty screen: the session wrote its own first lines.
      shell.say('\x1b[2J\x1b[Hhello world\r\nsecond line here\r\n');
      await tester.pumpAndSettle();
    }

    Offset cell(WidgetTester tester, int col, int row) {
      final render = tester.state<TerminalViewState>(find.byType(TerminalView)).renderTerminal;
      final size = render.cellSize;
      return tester.getTopLeft(find.byType(TerminalView)) +
          Offset((col + 0.5) * size.width, (row + 0.5) * size.height);
    }

    Future<void> drag(WidgetTester tester, Offset from, Offset to) async {
      final g = await tester.startGesture(from, kind: PointerDeviceKind.mouse);
      await tester.pump();
      await g.moveTo(to);
      await tester.pump();
      await g.up();
      await tester.pump();
    }

    Future<void> keys(WidgetTester tester, LogicalKeyboardKey key, {bool shift = false}) async {
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      if (shift) await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
      await tester.sendKeyEvent(key);
      if (shift) await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await tester.pump();
    }

    Future<void> click(WidgetTester tester, Offset at, {int times = 1, int buttons = kPrimaryMouseButton}) async {
      for (var i = 0; i < times; i++) {
        final g = await tester.createGesture(kind: PointerDeviceKind.mouse, buttons: buttons);
        await g.down(at);
        await g.up();
        await tester.pump(const Duration(milliseconds: 60));
      }
      await tester.pump(const Duration(milliseconds: 20));
    }

    testWidgets('Ctrl+C copies the selection, then the next one interrupts', (tester) async {
      await open(tester);
      await drag(tester, cell(tester, 0, 0), cell(tester, 4, 0));
      await keys(tester, LogicalKeyboardKey.keyC);
      await tester.pumpAndSettle();
      expect(clipboard, 'hello');
      expect(shell.input.toString(), isNot(contains('\x03')), reason: 'copied, not interrupted');
      // The selection is gone: this one is the interrupt.
      await keys(tester, LogicalKeyboardKey.keyC);
      expect(shell.input.toString(), '\x03');
      expect(clipboard, 'hello');
    });

    testWidgets('Ctrl+C with nothing selected interrupts', (tester) async {
      await open(tester);
      await keys(tester, LogicalKeyboardKey.keyC);
      expect(shell.input.toString(), '\x03');
      expect(clipboard, isNull);
    });

    testWidgets('Ctrl+Shift+C copies and never interrupts, even with nothing selected', (tester) async {
      await open(tester);
      await keys(tester, LogicalKeyboardKey.keyC, shift: true);
      expect(shell.input.toString(), isEmpty);
      await drag(tester, cell(tester, 6, 0), cell(tester, 10, 0));
      await keys(tester, LogicalKeyboardKey.keyC, shift: true);
      await tester.pumpAndSettle();
      expect(clipboard, 'world');
      expect(shell.input.toString(), isEmpty);
    });

    testWidgets('Ctrl+V and Ctrl+Shift+V paste into the shell', (tester) async {
      await open(tester);
      clipboard = 'ls -l';
      await keys(tester, LogicalKeyboardKey.keyV);
      await tester.pumpAndSettle();
      expect(shell.input.toString(), 'ls -l');
      await keys(tester, LogicalKeyboardKey.keyV, shift: true);
      await tester.pumpAndSettle();
      expect(shell.input.toString(), 'ls -lls -l');
    });

    testWidgets('right click copies a selection, else pastes', (tester) async {
      await open(tester);
      clipboard = 'pwd';
      await click(tester, cell(tester, 3, 1), buttons: kSecondaryMouseButton);
      await tester.pumpAndSettle();
      expect(shell.input.toString(), 'pwd');
      // With text selected the same click copies it.
      await drag(tester, cell(tester, 0, 1), cell(tester, 5, 1));
      await click(tester, cell(tester, 3, 1), buttons: kSecondaryMouseButton);
      await tester.pumpAndSettle();
      expect(clipboard, 'second');
      expect(shell.input.toString(), 'pwd', reason: 'nothing more was pasted');
    });

    testWidgets('double click takes a word', (tester) async {
      await open(tester);
      await click(tester, cell(tester, 2, 0), times: 2);
      await keys(tester, LogicalKeyboardKey.keyC, shift: true);
      await tester.pumpAndSettle();
      expect(clipboard, 'hello');
    });

    testWidgets('triple click takes the line', (tester) async {
      await open(tester);
      await click(tester, cell(tester, 2, 0), times: 3);
      await tester.pumpAndSettle();
      await keys(tester, LogicalKeyboardKey.keyC, shift: true);
      await tester.pumpAndSettle();
      expect(clipboard, 'hello world');
      expect(shell.input.toString(), isEmpty);
      // Let the terminal's own double-click timer run out.
      await tester.pump(const Duration(seconds: 1));
    });

    testWidgets('a Mac keeps Cmd+C and Ctrl+C is only the interrupt', (tester) async {
      await open(tester, platform: TargetPlatform.macOS);
      await drag(tester, cell(tester, 0, 0), cell(tester, 4, 0));
      await keys(tester, LogicalKeyboardKey.keyC);
      expect(shell.input.toString(), '\x03', reason: 'Ctrl+C interrupts even with a selection');
      expect(clipboard, isNull);
    });

    testWidgets('on a phone a long press offers Copy and Paste', (tester) async {
      await open(tester, platform: TargetPlatform.android);
      expect(find.text('Copy'), findsNothing);
      final g = await tester.startGesture(cell(tester, 1, 0));
      await tester.pump(const Duration(milliseconds: 700));
      await g.up();
      await tester.pumpAndSettle();
      expect(find.text('Copy'), findsOneWidget);
      expect(find.text('Paste'), findsOneWidget);
      await tester.tap(find.text('Copy'));
      await tester.pumpAndSettle();
      expect(clipboard, 'hello');
      // Pasting from the bar.
      clipboard = 'echo hi';
      await tester.tap(find.byTooltip('Paste'));
      await tester.pumpAndSettle();
      expect(shell.input.toString(), 'echo hi');
    });

    testWidgets('the Interrupt button reaches the shell whatever is selected', (tester) async {
      await open(tester);
      await drag(tester, cell(tester, 0, 0), cell(tester, 4, 0));
      await tester.tap(find.byTooltip('Interrupt (Ctrl+C)'));
      await tester.pump();
      expect(shell.input.toString(), '\x03');
    });
  });
}

class _Shell implements TerminalShell {
  final input = StringBuffer();
  final _out = StreamController<Uint8List>();
  final _done = Completer<void>();

  void say(String text) => _out.add(Uint8List.fromList(utf8.encode(text)));

  @override
  Stream<Uint8List> get stdout => _out.stream;
  @override
  Stream<Uint8List> get stderr => const Stream.empty();
  @override
  Future<void> get done => _done.future;
  @override
  void write(Uint8List data) => input.write(utf8.decode(data));
  @override
  void resize(int width, int height, int pixelWidth, int pixelHeight) {}
  @override
  void close() {
    if (!_done.isCompleted) _done.complete();
  }
}

class _Configured extends NodeConfigsNotifier {
  @override
  Map<NodeKind, NodeConfig> build() => {
    for (final node in NodeKind.values)
      node: const NodeConfig(host: '192.0.2.1', username: 'example'),
  };
}
