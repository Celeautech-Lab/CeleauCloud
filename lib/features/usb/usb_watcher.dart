import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../data/models/node.dart';
import '../../providers/lock_provider.dart';
import '../../providers/nodes_provider.dart';
import '../../providers/settings_provider.dart';
import '../../providers/usb_provider.dart';
import '../../services/usb/usb_scanner.dart';
import 'usb_window.dart';

/// While an administrator is using the app, looks now and then for a drive
/// plugged into the NAS and opens its window.
///
/// The NAS counts an SSH connection as activity, so this stops as soon as the
/// app is no longer used: otherwise an app left open would keep the NAS on.
class UsbWatcher extends ConsumerStatefulWidget {
  const UsbWatcher({super.key, required this.child});

  final Widget child;

  static const every = Duration(seconds: 15);
  static const idleAfter = Duration(minutes: 2);

  @override
  ConsumerState<UsbWatcher> createState() => _UsbWatcherState();
}

class _UsbWatcherState extends ConsumerState<UsbWatcher> {
  final _arrivals = UsbArrivals();
  Timer? _timer;
  DateTime _lastInput = DateTime.now();
  bool _scanning = false;
  bool _tidied = false;

  @override
  void initState() {
    super.initState();
    GestureBinding.instance.pointerRouter.addGlobalRoute(_onPointer);
    HardwareKeyboard.instance.addHandler(_onKey);
    _timer = Timer.periodic(UsbWatcher.every, (_) => _poll());
  }

  @override
  void dispose() {
    _timer?.cancel();
    GestureBinding.instance.pointerRouter.removeGlobalRoute(_onPointer);
    HardwareKeyboard.instance.removeHandler(_onKey);
    super.dispose();
  }

  void _onPointer(PointerEvent event) => _used();

  bool _onKey(KeyEvent event) {
    _used();
    return false;
  }

  void _used() {
    final now = DateTime.now();
    final back = now.difference(_lastInput) > UsbWatcher.idleAfter;
    _lastInput = now;
    // Coming back to the computer after plugging a drive in.
    if (back) unawaited(_poll());
  }

  bool get _wanted {
    final lifecycle = WidgetsBinding.instance.lifecycleState;
    if (lifecycle == AppLifecycleState.hidden ||
        lifecycle == AppLifecycleState.paused ||
        lifecycle == AppLifecycleState.detached) {
      return false;
    }
    final lock = ref.read(appLockProvider);
    return !(lock.enabled && lock.locked) &&
        ref.read(settingsProvider).usbPopup &&
        (ref.read(nodeConfigsProvider)[NodeKind.nas]?.isConfigured ?? false) &&
        DateTime.now().difference(_lastInput) <= UsbWatcher.idleAfter;
  }

  Future<void> _poll() async {
    if (!mounted || _scanning || UsbWindow.isOpen || !_wanted) return;
    _scanning = true;
    UsbVolume? arrived;
    try {
      // Once, when detection starts: tidy up what earlier runs left behind.
      // Asked again only when the NAS could not be reached.
      if (!_tidied) {
        await ref.read(usbServiceProvider).cleanup();
        _tidied = true;
      }
      final scan = await ref.read(usbServiceProvider).scan();
      if (scan.problem == null) {
        arrived = _arrivals.update(scan.volumes).firstOrNull;
      }
    } catch (_) {
      // NAS asleep or unreachable: nothing to announce.
    } finally {
      _scanning = false;
    }
    if (arrived == null || !mounted || !_wanted) return;
    await UsbWindow.show(context, arrived, announce: true);
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
