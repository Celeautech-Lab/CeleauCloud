/// What the app changes on a television, where the only input is a remote:
/// arrows, OK and Back.
library;

import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

/// Tells the screens below whether they are shown on a TV.
class TvMode extends InheritedWidget {
  const TvMode({super.key, required super.child});

  static bool of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<TvMode>() != null;

  @override
  bool updateShouldNotify(TvMode oldWidget) => false;
}

/// Wraps the whole app on a TV:
///
/// * the focused element has a thick outline, on every screen;
/// * the arrows always move the focus, also out of a text field (left and right
///   first move its caret) and past sliders;
/// * the keyboard of the TV opens when OK is pressed on a field, not when the
///   arrows only pass over it.
class TvShell extends StatefulWidget {
  const TvShell({super.key, required this.child});

  final Widget child;

  @override
  State<TvShell> createState() => _TvShellState();
}

class _TvShellState extends State<TvShell> {
  @override
  void initState() {
    super.initState();
    FocusManager.instance.highlightStrategy =
        FocusHighlightStrategy.alwaysTraditional;
  }

  @override
  void dispose() {
    FocusManager.instance.highlightStrategy = FocusHighlightStrategy.automatic;
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return TvMode(
      child: MediaQuery(
        // Sliders then leave up and down to the focus.
        data: MediaQuery.of(context)
            .copyWith(navigationMode: NavigationMode.directional),
        child: Shortcuts(
          shortcuts: const {
            SingleActivator(LogicalKeyboardKey.arrowUp): _MoveIntent(
              TraversalDirection.up,
            ),
            SingleActivator(LogicalKeyboardKey.arrowDown): _MoveIntent(
              TraversalDirection.down,
            ),
            SingleActivator(LogicalKeyboardKey.arrowLeft): _MoveIntent(
              TraversalDirection.left,
            ),
            SingleActivator(LogicalKeyboardKey.arrowRight): _MoveIntent(
              TraversalDirection.right,
            ),
            SingleActivator(LogicalKeyboardKey.select): _KeyboardIntent(),
          },
          child: Actions(
            actions: {
              _MoveIntent: _MoveAction(),
              _KeyboardIntent: _KeyboardAction(),
            },
            child: _FocusRing(child: widget.child),
          ),
        ),
      ),
    );
  }
}

/// The text field that has the focus, if one does.
EditableTextState? _focusedField() => FocusManager
    .instance
    .primaryFocus
    ?.context
    ?.findAncestorStateOfType<EditableTextState>();

class _MoveIntent extends Intent {
  const _MoveIntent(this.direction);

  final TraversalDirection direction;
}

class _MoveAction extends Action<_MoveIntent> {
  @override
  bool isEnabled(_MoveIntent intent) {
    final field = _focusedField();
    if (field == null || field.widget.readOnly) return true;
    final value = field.textEditingValue;
    final caret = value.selection;
    return switch (intent.direction) {
      TraversalDirection.up || TraversalDirection.down => true,
      // Left and right walk through the text, then leave it.
      TraversalDirection.left =>
        !caret.isValid || (caret.isCollapsed && caret.extentOffset <= 0),
      TraversalDirection.right =>
        !caret.isValid ||
            (caret.isCollapsed && caret.extentOffset >= value.text.length),
    };
  }

  @override
  void invoke(_MoveIntent intent) {
    final from = FocusManager.instance.primaryFocus;
    if (from == null) return;
    if (!from.focusInDirection(intent.direction)) {
      _scroll(from, intent.direction);
      return;
    }
    // Reaching a field must not open the keyboard over the screen.
    WidgetsBinding.instance
      ..addPostFrameCallback((_) {
        final field = _focusedField();
        if (field != null && !field.widget.readOnly) {
          unawaited(
            SystemChannels.textInput.invokeMethod<void>('TextInput.hide'),
          );
        }
      })
      ..scheduleFrame();
  }

  /// Nothing left to focus that way: show the rest of the page.
  void _scroll(FocusNode from, TraversalDirection direction) {
    final context = from.context;
    if (context == null) return;
    final scrollable = Scrollable.maybeOf(context);
    if (scrollable == null) return;
    final position = scrollable.position;
    final down = direction == TraversalDirection.down;
    final up = direction == TraversalDirection.up;
    if (axisDirectionToAxis(scrollable.axisDirection) != Axis.vertical ||
        (!up && !down)) {
      return;
    }
    unawaited(
      position.animateTo(
        (position.pixels + (down ? 120 : -120))
            .clamp(position.minScrollExtent, position.maxScrollExtent)
            .toDouble(),
        duration: const Duration(milliseconds: 120),
        curve: Curves.easeOut,
      ),
    );
  }
}

class _KeyboardIntent extends Intent {
  const _KeyboardIntent();
}

/// OK on a text field opens the keyboard again.
class _KeyboardAction extends Action<_KeyboardIntent> {
  @override
  bool isEnabled(_KeyboardIntent intent) {
    final field = _focusedField();
    return field != null && !field.widget.readOnly;
  }

  @override
  void invoke(_KeyboardIntent intent) => _focusedField()?.requestKeyboard();
}

/// The outline around whatever has the focus.
class _FocusRing extends StatefulWidget {
  const _FocusRing({required this.child});

  final Widget child;

  @override
  State<_FocusRing> createState() => _FocusRingState();
}

class _FocusRingState extends State<_FocusRing> {
  final _area = GlobalKey();
  Rect? _rect;

  @override
  void initState() {
    super.initState();
    FocusManager.instance.addListener(_onFocus);
    _follow();
  }

  @override
  void dispose() {
    FocusManager.instance.removeListener(_onFocus);
    super.dispose();
  }

  void _onFocus() => WidgetsBinding.instance.scheduleFrame();

  /// After each frame that happens anyway (scrolling, animations included);
  /// none is requested for it.
  void _follow() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final rect = _focusedRect();
      if (rect != _rect) setState(() => _rect = rect);
      _follow();
    });
  }

  Rect? _focusedRect() {
    final node = FocusManager.instance.primaryFocus;
    final context = node?.context;
    final area = _area.currentContext?.findRenderObject();
    if (node == null ||
        node is FocusScopeNode ||
        context == null ||
        !context.mounted) {
      return null;
    }
    // The whole decorated box of a text field, not only its line of text.
    var target = context.findRenderObject();
    if (context.findAncestorStateOfType<EditableTextState>() != null) {
      context.visitAncestorElements((element) {
        if (element.widget is! InputDecorator) return true;
        target = element.findRenderObject();
        return false;
      });
    }
    final box = target;
    if (area is! RenderBox ||
        box is! RenderBox ||
        !box.attached ||
        !box.hasSize) {
      return null;
    }
    final rect = Rect.fromPoints(
      box.localToGlobal(Offset.zero, ancestor: area),
      box.localToGlobal(box.size.bottomRight(Offset.zero), ancestor: area),
    );
    // A page that listens to keys is not an element to outline.
    final screen = area.size;
    if (rect.width > screen.width * 0.7 && rect.height > screen.height * 0.6) {
      return null;
    }
    return rect;
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final rect = _rect;
    return Stack(
      key: _area,
      textDirection: TextDirection.ltr,
      children: [
        Positioned.fill(child: widget.child),
        if (rect != null) ...[
          // Two tones, so it shows on any background, pictures included.
          _ring(rect.inflate(2), scheme.surface, 2),
          _ring(rect.inflate(5), scheme.onSurface, 3),
        ],
      ],
    );
  }

  Widget _ring(Rect rect, Color color, double width) => Positioned.fromRect(
    rect: rect,
    child: IgnorePointer(
      child: DecoratedBox(
        decoration: BoxDecoration(
          border: Border.all(color: color, width: width),
          borderRadius: BorderRadius.circular(12),
        ),
      ),
    ),
  );
}

/// For a tile of a TV: OK opens it, holding OK (or the Menu key) opens its
/// actions. On other platforms nothing changes.
class TvHold extends StatefulWidget {
  const TvHold({
    super.key,
    required this.onPressed,
    required this.onHold,
    required this.child,
  });

  final VoidCallback onPressed;

  /// Given the centre of the tile, where its menu opens.
  final void Function(Offset position) onHold;
  final Widget child;

  @override
  State<TvHold> createState() => _TvHoldState();
}

class _TvHoldState extends State<TvHold> {
  bool _down = false;
  bool _held = false;

  void _hold() {
    final box = context.findRenderObject()! as RenderBox;
    widget.onHold(box.localToGlobal(box.size.center(Offset.zero)));
  }

  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    final key = event.logicalKey;
    if (key == LogicalKeyboardKey.contextMenu) {
      if (event is KeyDownEvent) _hold();
      return KeyEventResult.handled;
    }
    if (key != LogicalKeyboardKey.select &&
        key != LogicalKeyboardKey.enter &&
        key != LogicalKeyboardKey.gameButtonA) {
      return KeyEventResult.ignored;
    }
    switch (event) {
      case KeyDownEvent():
        _down = true;
        _held = false;
      case KeyRepeatEvent():
        _held = true;
      case KeyUpEvent():
        // Acting on release: a menu opened while the key is still down would
        // take its repeats as presses.
        if (!_down) break;
        _down = false;
        _held ? _hold() : widget.onPressed();
    }
    return KeyEventResult.handled;
  }

  @override
  Widget build(BuildContext context) => Focus(
    canRequestFocus: false,
    skipTraversal: true,
    onKeyEvent: _onKey,
    child: widget.child,
  );
}
