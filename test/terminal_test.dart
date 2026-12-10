import 'dart:async';
import 'dart:convert';

import 'package:celeau_cloud/data/models/node.dart';
import 'package:celeau_cloud/features/terminal/terminal_page.dart';
import 'package:celeau_cloud/providers/core_providers.dart';
import 'package:celeau_cloud/providers/nodes_provider.dart';
import 'package:celeau_cloud/providers/terminal_provider.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Shell implements TerminalShell {
  final input = StringBuffer();
  final _done = Completer<void>();
  bool closed = false;

  @override
  Stream<Uint8List> get stdout => const Stream.empty();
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
    closed = true;
    end();
  }

  void end() {
    if (!_done.isCompleted) _done.complete();
  }
}

void _log(Object _, Object _, String _) {}

class _Configured extends NodeConfigsNotifier {
  @override
  Map<NodeKind, NodeConfig> build() => {
    for (final node in NodeKind.values)
      node: const NodeConfig(host: '192.0.2.1', username: 'example'),
  };
}

void main() {
  group('session', () {
    late List<_Shell> shells;
    late int held;

    TerminalSession session([ShellOpener? open]) => TerminalSession(
      node: NodeKind.nas,
      log: _log,
      hold: () {
        held++;
        return () => held--;
      },
      open:
          open ??
          (_, _) async {
            shells.add(_Shell());
            return shells.last;
          },
    );

    setUp(() {
      shells = [];
      held = 0;
    });

    test('disconnect ends the shell at once', () async {
      final s = session();
      await s.connect();
      expect(s.status, TerminalStatus.connected);
      expect(held, 1);
      s.disconnect();
      expect(s.status, TerminalStatus.closed);
      expect(shells.single.closed, isTrue);
      expect(held, 0);
    });

    test('the end of an old shell does not close the new one', () async {
      final s = session();
      await s.connect();
      await s.reconnect();
      await Future<void>.delayed(Duration.zero);
      expect(s.status, TerminalStatus.connected);
      expect(shells, hasLength(2));
      expect(held, 1);
      shells.last.end();
      await Future<void>.delayed(Duration.zero);
      expect(s.status, TerminalStatus.closed);
      expect(held, 0);
    });

    test('a shell that opens after disconnect or dispose is closed', () async {
      for (final stop in [
        (TerminalSession s) => s.disconnect(),
        (TerminalSession s) => s.dispose(),
      ]) {
        final opened = Completer<TerminalShell>();
        final s = session((_, _) => opened.future);
        final connecting = s.connect();
        stop(s);
        final shell = _Shell();
        opened.complete(shell);
        await connecting;
        expect(shell.closed, isTrue);
        expect(s.isConnected, isFalse);
        expect(held, 0);
      }
    });
  });

  testWidgets('on desktop, typed letters reach the visible terminal', (
    tester,
  ) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    final shells = {for (final node in NodeKind.values) node: _Shell()};
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    await tester.pumpWidget(
      ProviderScope(
        retry: (_, _) => null,
        overrides: [
          sharedPreferencesProvider.overrideWithValue(prefs),
          nodeConfigsProvider.overrideWith(_Configured.new),
          terminalSessionProvider.overrideWith(
            (ref, node) => TerminalSession(
              node: node,
              log: _log,
              open: (_, _) async => shells[node]!,
            ),
          ),
        ],
        child: const MaterialApp(home: TerminalPage()),
      ),
    );
    await tester.pumpAndSettle();

    Future<void> type(LogicalKeyboardKey key, String character) async {
      await tester.sendKeyEvent(key, character: character);
      await tester.pump();
    }

    await type(LogicalKeyboardKey.keyL, 'l');
    await type(LogicalKeyboardKey.keyS, 's');
    expect(shells[NodeKind.nas]!.input.toString(), 'ls');

    // A toolbar button gives the keyboard back to the shell.
    await tester.tap(find.byTooltip('Larger text'));
    await tester.pumpAndSettle();
    await type(LogicalKeyboardKey.keyA, 'a');
    expect(shells[NodeKind.nas]!.input.toString(), 'lsa');

    // Keys follow the tab on screen.
    await tester.tap(find.text(NodeKind.pi.label));
    await tester.pumpAndSettle();
    await type(LogicalKeyboardKey.keyP, 'p');
    expect(shells[NodeKind.pi]!.input.toString(), 'p');
    expect(shells[NodeKind.nas]!.input.toString(), 'lsa');

    await tester.tap(find.text('Disconnect'));
    await tester.pumpAndSettle();
    expect(shells[NodeKind.pi]!.closed, isTrue);
    expect(find.text('Session closed'), findsOneWidget);
    debugDefaultTargetPlatformOverride = null;
  });
}
