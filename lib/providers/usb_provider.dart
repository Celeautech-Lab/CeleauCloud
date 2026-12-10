import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/utils/shell.dart';
import '../data/models/node.dart';
import '../services/ssh/remote_command.dart';
import '../services/ssh/ssh_service.dart';
import '../services/usb/usb_service.dart';
import 'settings_provider.dart';
import 'ssh_providers.dart';

class _SshUsbShell implements UsbShell {
  _SshUsbShell(this._ssh);

  final SshService _ssh;

  @override
  Future<CommandResult> run(String script, {required bool asRoot}) => asRoot
      ? _ssh.runAsRoot(NodeKind.nas, script, timeout: const Duration(minutes: 2))
      : _ssh.run(
          NodeKind.nas,
          'sh -c ${shQuote(script)}',
          timeout: const Duration(minutes: 2),
        );

  @override
  Future<LiveCommand> stream(String script, {required bool asRoot}) => asRoot
      ? _ssh.streamAsRoot(NodeKind.nas, script)
      : _ssh.stream(NodeKind.nas, 'sh -c ${shQuote(script)}');
}

final usbShellProvider = Provider<UsbShell>(
  (ref) => _SshUsbShell(ref.watch(sshServiceProvider)),
);

final usbServiceProvider = Provider<UsbService>((ref) {
  final settings = ref.watch(
    settingsProvider.select(
      (s) => (s.cloudRootOnNas, s.usbTransferUseSudo, s.snapraidConfigPath),
    ),
  );
  return UsbService(
    ref.watch(usbShellProvider),
    cloudRoot: settings.$1,
    transfersAsRoot: settings.$2,
    snapraidConfig: settings.$3,
  );
});

/// Number of USB transfers running: a drive is not ejected meanwhile.
final usbBusyProvider = NotifierProvider<UsbBusyNotifier, int>(
  UsbBusyNotifier.new,
);

class UsbBusyNotifier extends Notifier<int> {
  @override
  int build() => 0;

  void begin() => state++;
  void end() {
    if (state > 0) state--;
  }
}
