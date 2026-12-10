import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:xterm/xterm.dart';

import '../../core/constants.dart';
import '../../core/theme/app_theme.dart';
import '../../core/utils/platform_info.dart';
import '../../core/widgets/common.dart';
import '../../core/widgets/dialogs.dart';
import '../../core/widgets/page_scaffold.dart';
import '../../data/models/node.dart';
import '../../providers/nodes_provider.dart';
import '../../providers/terminal_provider.dart';
import '../settings/node_settings_page.dart';
import '../shell/home_shell.dart';
import 'terminal_input.dart';

/// Two interactive SSH terminals (Raspberry Pi and NAS). Sessions survive
/// tab switches.
class TerminalPage extends StatelessWidget {
  const TerminalPage({super.key});

  @override
  Widget build(BuildContext context) {
    return DefaultTabController(
      length: 2,
      child: PageScaffold(
        title: 'Consoles',
        bottom: TabBar(
          tabs: [
            for (final node in [NodeKind.nas, NodeKind.pi])
              Tab(
                child: Consumer(
                  builder: (context, ref, _) {
                    final session = ref.watch(terminalSessionProvider(node));
                    return ListenableBuilder(
                      listenable: session,
                      builder: (_, _) => Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            session.isConnected
                                ? Icons.circle
                                : Icons.circle_outlined,
                            size: 10,
                          ),
                          const SizedBox(width: 8),
                          Flexible(
                            child: Text(
                              node.label,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        ],
                      ),
                    );
                  },
                ),
              ),
          ],
        ),
        body: const TabBarView(
          physics: NeverScrollableScrollPhysics(),
          children: [
            _TerminalTab(node: NodeKind.nas, index: 0),
            _TerminalTab(node: NodeKind.pi, index: 1),
          ],
        ),
      ),
    );
  }
}

/// Public so that its contrast can be checked.
TerminalTheme terminalTheme(ColorScheme scheme) {
  final dark = scheme.brightness == Brightness.dark;
  final fg = scheme.onSurface;
  final bg = scheme.surface;
  // Muted ANSI palette: readable on both backgrounds, coherent with the
  // monochrome UI while keeping `ls --color` / htop information.
  return TerminalTheme(
    cursor: fg,
    selection: fg.withValues(alpha: 0.3),
    foreground: fg,
    background: bg,
    // In the dark theme "black" is a background color for programs.
    black: dark ? const Color(0xFF3A3A3A) : AppTheme.ink,
    white: dark ? const Color(0xFFE5E5E5) : const Color(0xFF6E6E6E),
    red: dark ? const Color(0xFFE06C75) : const Color(0xFFB3261E),
    green: dark ? const Color(0xFF98C379) : const Color(0xFF2E7D32),
    yellow: dark ? const Color(0xFFE5C07B) : const Color(0xFF8D6E00),
    blue: dark ? const Color(0xFF61AFEF) : const Color(0xFF1E5AA8),
    magenta: dark ? const Color(0xFFC678DD) : const Color(0xFF8E24AA),
    cyan: dark ? const Color(0xFF56B6C2) : const Color(0xFF006F7A),
    brightBlack: dark ? const Color(0xFF8E8E8E) : const Color(0xFF686868),
    brightRed: dark ? const Color(0xFFFF7B86) : const Color(0xFFD32F2F),
    brightGreen: dark ? const Color(0xFFB5E890) : const Color(0xFF2F7D32),
    brightYellow: dark ? const Color(0xFFFFD98E) : const Color(0xFF876500),
    brightBlue: dark ? const Color(0xFF82C4FF) : const Color(0xFF1769BD),
    brightMagenta: dark ? const Color(0xFFE29CF2) : const Color(0xFFAB47BC),
    brightCyan: dark ? const Color(0xFF7FD5E0) : const Color(0xFF00737F),
    brightWhite: fg,
    searchHitBackground: fg.withValues(alpha: 0.35),
    searchHitBackgroundCurrent: fg.withValues(alpha: 0.6),
    searchHitForeground: bg,
  );
}

/// macOS and iOS keep xterm.s own shortcuts (Cmd+C, Cmd+V, Cmd+A). Elsewhere
/// the keys are read in [_TerminalTabState._onKey] (Ctrl+C copies only when text
/// is selected, which a fixed shortcut cannot express), and Ctrl+A belongs to
/// the shell: no shortcut at all.
Map<ShortcutActivator, Intent>? _shortcuts() => _windowsLike ? const {} : null;

bool get _windowsLike =>
    defaultTargetPlatform != TargetPlatform.macOS &&
    defaultTargetPlatform != TargetPlatform.iOS;

class _TerminalTab extends ConsumerStatefulWidget {
  const _TerminalTab({required this.node, required this.index});

  final NodeKind node;
  final int index;

  @override
  ConsumerState<_TerminalTab> createState() => _TerminalTabState();
}

class _TerminalTabState extends ConsumerState<_TerminalTab>
    with AutomaticKeepAliveClientMixin {
  final _controller = TerminalController();
  final _focus = FocusNode();
  final _viewKey = GlobalKey<TerminalViewState>();
  final _clicks = ClickCounter();
  var _clickCount = 0;
  double _fontSize = PlatformInfo.isMobile ? 12 : 14;
  bool _ctrl = false;
  bool _autoConnected = false;

  @override
  bool get wantKeepAlive => true;

  TabController? _tabs;

  /// This terminal is the one on screen: the only one allowed to take keys.
  bool _visible = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    ActiveTabScope.isActive(context);
    final tabs = DefaultTabController.of(context);
    if (tabs != _tabs) {
      _tabs?.removeListener(_syncFocus);
      _tabs = tabs..addListener(_syncFocus);
    }
    _syncFocus();
  }

  void _syncFocus() {
    if (!mounted) return;
    final visible =
        ActiveTabScope.isActive(context) && _tabs?.index == widget.index;
    if (visible == _visible) return;
    setState(() => _visible = visible);
    if (visible) _refocus();
  }

  /// Gives the keyboard back to the terminal. Desktop only: on phones this
  /// would pop the on-screen keyboard up.
  void _refocus() {
    if (!PlatformInfo.isDesktop) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _visible) _focus.requestFocus();
    });
  }

  @override
  void dispose() {
    _tabs?.removeListener(_syncFocus);
    _controller.dispose();
    _focus.dispose();
    super.dispose();
  }

  TerminalSession get _session =>
      ref.read(terminalSessionProvider(widget.node));

  String get _selectedText {
    final selection = _controller.selection;
    return selection == null ? '' : _session.terminal.buffer.getText(selection);
  }

  /// Copies the selection and drops it, as Windows Terminal does. False when
  /// nothing is selected.
  Future<bool> _copySelection() async {
    final text = _selectedText;
    _controller.clearSelection();
    if (text.isEmpty) return false;
    await Clipboard.setData(ClipboardData(text: text));
    return true;
  }

  Future<void> _copy() async {
    _refocus();
    if (_selectedText.isEmpty) {
      showSnack(
        context,
        'Select text first (drag with the mouse or long-press)',
      );
      return;
    }
    await _copySelection();
    if (mounted) showSnack(context, 'Copied');
  }

  /// Ctrl+C, Ctrl+Shift+C, Ctrl+V, Ctrl+Shift+V (see [terminalKeyAction]).
  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    if (!_windowsLike) return KeyEventResult.ignored;
    final keys = HardwareKeyboard.instance;
    final action = terminalKeyAction(
      key: event.logicalKey,
      control: keys.isControlPressed,
      shift: keys.isShiftPressed,
      alt: keys.isAltPressed,
      meta: keys.isMetaPressed,
      hasSelection: _selectedText.isNotEmpty,
    );
    if (action == TerminalKeyAction.none) return KeyEventResult.ignored;
    if (event is KeyDownEvent) {
      unawaited(action == TerminalKeyAction.copy ? _copySelection() : _paste());
    }
    // Repeats and releases of these keys are not for the shell either.
    return KeyEventResult.handled;
  }

  /// Right click: copy when text is selected, paste otherwise.
  void _rightClick() {
    _focus.requestFocus();
    switch (rightClickAction(hasSelection: _selectedText.isNotEmpty)) {
      case TerminalKeyAction.copy:
        unawaited(_copySelection());
      case TerminalKeyAction.paste:
        unawaited(_paste());
      case TerminalKeyAction.none:
        break;
    }
  }

  /// A triple click takes the whole line (the double click, a word, is done by
  /// the terminal itself).
  void _pointerDown(PointerDownEvent event) {
    if (event.kind != PointerDeviceKind.mouse ||
        event.buttons != kPrimaryButton) {
      _clickCount = 0;
      return;
    }
    _clickCount = _clicks.register(DateTime.now(), event.position);
  }

  void _pointerUp(PointerUpEvent event) {
    if (_clickCount != 3 || event.kind != PointerDeviceKind.mouse) return;
    final render = _viewKey.currentState?.renderTerminal;
    if (render == null) return;
    final row = render.getCellOffset(render.globalToLocal(event.position)).y;
    // After the tap handlers of the terminal, which drop the selection.
    scheduleMicrotask(() {
      if (mounted) selectLine(_session.terminal, _controller, row);
    });
  }

  Future<void> _paste() async {
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    final text = data?.text;
    if (text == null || text.isEmpty) return;
    _controller.clearSelection();
    _session.terminal.paste(text);
    _focus.requestFocus();
  }

  void _toggleConnection(TerminalSession session) {
    if (session.isConnected) {
      session.disconnect();
    } else {
      unawaited(session.reconnect());
    }
    _refocus();
  }

  void _key(TerminalKey key) {
    _session.terminal.keyInput(key, ctrl: _ctrl);
    if (_ctrl) setState(() => _ctrl = false);
    _focus.requestFocus();
  }

  void _text(String text) {
    final terminal = _session.terminal;
    if (_ctrl && RegExp(r'^[a-zA-Z]$').hasMatch(text)) {
      terminal.charInput(text.toLowerCase().codeUnitAt(0), ctrl: true);
      setState(() => _ctrl = false);
    } else {
      terminal.textInput(text);
    }
    _focus.requestFocus();
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final configured = ref.watch(
      nodeConfigsProvider.select((m) => m[widget.node]?.isConfigured ?? false),
    );
    if (!configured) {
      return EmptyState(
        icon: Icons.terminal,
        title: '${widget.node.label} not configured',
        message: 'Set up its SSH connection to open a terminal.',
        action: FilledButton(
          onPressed: () => NodeSettingsPage.open(context, widget.node),
          child: const Text('Set up connection'),
        ),
      );
    }
    final session = ref.watch(terminalSessionProvider(widget.node));
    if (!_autoConnected && session.status == TerminalStatus.idle) {
      _autoConnected = true;
      WidgetsBinding.instance.addPostFrameCallback(
        (_) => unawaited(session.connect()),
      );
    }
    final scheme = Theme.of(context).colorScheme;

    return ListenableBuilder(
      listenable: session,
      builder: (context, _) {
        final status = session.status;
        final busy = status == TerminalStatus.connecting;
        return Column(
          children: [
            // Toolbar buttons never take the keyboard from the shell.
            ExcludeFocus(
              child: _Toolbar(
                status: status,
                fontSize: _fontSize,
                onConnect: busy ? null : () => _toggleConnection(session),
                onCopy: _copy,
                onPaste: () {
                  unawaited(_paste());
                  _refocus();
                },
                onZoom: (delta) {
                  setState(() => _fontSize = (_fontSize + delta).clamp(8, 28));
                  _refocus();
                },
                onClear: () {
                  session.clear();
                  _refocus();
                },
                // Always reaches the shell, selection or not.
                onInterrupt: () {
                  session.terminal.textInput('\x03');
                  _refocus();
                },
              ),
            ),
            const Divider(),
            Expanded(
              child: ColoredBox(
                color: scheme.surface,
                child: Padding(
                  padding: const EdgeInsets.all(6),
                  child: ExcludeFocus(
                    excluding: !_visible,
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                        Listener(
                          behavior: HitTestBehavior.translucent,
                          onPointerDown: _pointerDown,
                          onPointerUp: _pointerUp,
                          child: TerminalView(
                            session.terminal,
                            key: _viewKey,
                            controller: _controller,
                            focusNode: _focus,
                            onKeyEvent: _onKey,
                            onSecondaryTapDown: (_, _) => _rightClick(),
                            autofocus: PlatformInfo.isDesktop && _visible,
                            // On desktop the text input path of xterm 4.0 never
                            // receives characters: read the key events instead.
                            // Phones keep it for the on-screen keyboard.
                            hardwareKeyboardOnly: PlatformInfo.isDesktop,
                            shortcuts: _shortcuts(),
                            theme: terminalTheme(scheme),
                            textStyle: TerminalStyle(
                              fontSize: _fontSize,
                              fontFamily: monoFontFamily,
                              fontFamilyFallback: monoFontFallback,
                            ),
                            keyboardAppearance: scheme.brightness,
                            deleteDetection: PlatformInfo.isMobile,
                          ),
                        ),
                        // Phones: after a long press, say what can be done.
                        if (PlatformInfo.isMobile)
                          Positioned(
                            top: 4,
                            right: 4,
                            child: _SelectionBar(
                              controller: _controller,
                              onCopy: _copy,
                              onPaste: () => unawaited(_paste()),
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
            if (PlatformInfo.isMobile) ...[
              const Divider(),
              _KeyBar(
                ctrl: _ctrl,
                onCtrl: () => setState(() => _ctrl = !_ctrl),
                onKey: _key,
                onText: _text,
              ),
            ],
          ],
        );
      },
    );
  }
}

class _Toolbar extends StatelessWidget {
  const _Toolbar({
    required this.status,
    required this.fontSize,
    required this.onConnect,
    required this.onCopy,
    required this.onPaste,
    required this.onZoom,
    required this.onClear,
    required this.onInterrupt,
  });

  final TerminalStatus status;
  final double fontSize;
  final VoidCallback? onConnect;
  final VoidCallback onCopy;
  final VoidCallback onPaste;
  final ValueChanged<double> onZoom;
  final VoidCallback onClear;
  final VoidCallback onInterrupt;

  @override
  Widget build(BuildContext context) {
    final label = switch (status) {
      TerminalStatus.idle => 'Not connected',
      TerminalStatus.connecting => 'Connecting…',
      TerminalStatus.connected => 'Connected',
      TerminalStatus.closed => 'Session closed',
      TerminalStatus.failed => 'Connection failed',
    };
    final connected = status == TerminalStatus.connected;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      child: Row(
        children: [
          const SizedBox(width: 4),
          StatusPill(
            status: switch (status) {
              TerminalStatus.connected => NodeStatus.online,
              TerminalStatus.connecting => NodeStatus.checking,
              _ => NodeStatus.offline,
            },
          ),
          const SizedBox(width: 10),
          Expanded(child: Text(label, overflow: TextOverflow.ellipsis)),
          IconButton(
            tooltip: 'Smaller text',
            icon: const Icon(Icons.text_decrease),
            onPressed: () => onZoom(-1),
          ),
          IconButton(
            tooltip: 'Larger text',
            icon: const Icon(Icons.text_increase),
            onPressed: () => onZoom(1),
          ),
          IconButton(
            tooltip: 'Copy selection',
            icon: const Icon(Icons.copy),
            onPressed: onCopy,
          ),
          IconButton(
            tooltip: 'Paste',
            icon: const Icon(Icons.content_paste),
            onPressed: onPaste,
          ),
          IconButton(
            tooltip: 'Clear screen',
            icon: const Icon(Icons.clear_all),
            onPressed: onClear,
          ),
          IconButton(
            tooltip: 'Interrupt (Ctrl+C)',
            icon: const Icon(Icons.stop_circle_outlined),
            onPressed: connected ? onInterrupt : null,
          ),
          const SizedBox(width: 4),
          connected
              ? OutlinedButton.icon(
                  onPressed: onConnect,
                  icon: const Icon(Icons.link_off, size: 18),
                  label: const Text('Disconnect'),
                )
              : FilledButton.icon(
                  onPressed: onConnect,
                  icon: const Icon(Icons.link, size: 18),
                  label: Text(
                    status == TerminalStatus.idle ? 'Connect' : 'Reconnect',
                  ),
                ),
        ],
      ),
    );
  }
}

/// Keys missing from mobile keyboards.
class _KeyBar extends StatelessWidget {
  const _KeyBar({
    required this.ctrl,
    required this.onCtrl,
    required this.onKey,
    required this.onText,
  });

  final bool ctrl;
  final VoidCallback onCtrl;
  final ValueChanged<TerminalKey> onKey;
  final ValueChanged<String> onText;

  @override
  Widget build(BuildContext context) {
    Widget key(String label, VoidCallback onTap, {bool active = false}) =>
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 3),
          child: active
              ? FilledButton(
                  onPressed: onTap,
                  style: FilledButton.styleFrom(
                    minimumSize: const Size(44, 38),
                    padding: const EdgeInsets.symmetric(horizontal: 10),
                  ),
                  child: Text(label),
                )
              : OutlinedButton(
                  onPressed: onTap,
                  style: OutlinedButton.styleFrom(
                    minimumSize: const Size(44, 38),
                    padding: const EdgeInsets.symmetric(horizontal: 10),
                  ),
                  child: Text(label),
                ),
        );
    return SafeArea(
      top: false,
      child: SizedBox(
        height: 50,
        child: ListView(
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 6),
          children: [
            key('Esc', () => onKey(TerminalKey.escape)),
            key('Tab', () => onKey(TerminalKey.tab)),
            key('Ctrl', onCtrl, active: ctrl),
            key('↑', () => onKey(TerminalKey.arrowUp)),
            key('↓', () => onKey(TerminalKey.arrowDown)),
            key('←', () => onKey(TerminalKey.arrowLeft)),
            key('→', () => onKey(TerminalKey.arrowRight)),
            key('^C', () => onText('\x03')),
            key('^D', () => onText('\x04')),
            key('|', () => onText('|')),
            key('~', () => onText('~')),
            key('/', () => onText('/')),
            key('-', () => onText('-')),
            key('Home', () => onKey(TerminalKey.home)),
            key('End', () => onKey(TerminalKey.end)),
            key('PgUp', () => onKey(TerminalKey.pageUp)),
            key('PgDn', () => onKey(TerminalKey.pageDown)),
          ],
        ),
      ),
    );
  }
}

/// Copy / Paste after a long press (phones have no right click).
class _SelectionBar extends StatelessWidget {
  const _SelectionBar({
    required this.controller,
    required this.onCopy,
    required this.onPaste,
  });

  final TerminalController controller;
  final Future<void> Function() onCopy;
  final VoidCallback onPaste;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: controller,
    builder: (context, _) {
      if (controller.selection == null) return const SizedBox.shrink();
      return Material(
        elevation: 2,
        borderRadius: BorderRadius.circular(8),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 4),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextButton.icon(
                onPressed: () => unawaited(onCopy()),
                icon: const Icon(Icons.copy, size: 18),
                label: const Text('Copy'),
              ),
              TextButton.icon(
                onPressed: onPaste,
                icon: const Icon(Icons.content_paste, size: 18),
                label: const Text('Paste'),
              ),
            ],
          ),
        ),
      );
    },
  );
}
