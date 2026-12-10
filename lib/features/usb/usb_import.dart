import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/utils/format.dart';
import '../../providers/usb_provider.dart';
import '../../services/ssh/ssh_errors.dart';
import '../../services/usb/usb_scanner.dart';
import 'usb_window.dart';

/// "Import from a USB drive plugged into the server", into the cloud folder
/// [destination]. With one drive plugged in, it opens straight away.
/// Asks which USB drive of the server to use; null when cancelled.
Future<UsbVolume?> pickUsbDrive(BuildContext context) => showDialog<UsbVolume>(
  context: context,
  builder: (_) => const _DrivePicker(),
);

Future<void> importFromUsb(
  BuildContext context, {
  required String destination,
}) async {
  final volume = await pickUsbDrive(context);
  if (volume == null || !context.mounted) return;
  await UsbWindow.show(context, volume, destination: destination);
}

class _DrivePicker extends ConsumerStatefulWidget {
  const _DrivePicker();

  @override
  ConsumerState<_DrivePicker> createState() => _DrivePickerState();
}

class _DrivePickerState extends ConsumerState<_DrivePicker> {
  UsbScan? _scan;
  Object? _error;

  @override
  void initState() {
    super.initState();
    unawaited(_rescan(first: true));
  }

  Future<void> _rescan({bool first = false}) async {
    setState(() {
      _scan = null;
      _error = null;
    });
    try {
      final scan = await ref.read(usbServiceProvider).scan();
      if (!mounted) return;
      final usable = scan.volumes.where((v) => v.supported).toList();
      if (first && usable.length == 1 && scan.volumes.length == 1) {
        // Closed meanwhile: nothing to pop.
        if (ModalRoute.of(context)?.isCurrent ?? false) {
          Navigator.pop(context, usable.single);
        }
        return;
      }
      setState(() => _scan = scan);
    } catch (e) {
      if (mounted) setState(() => _error = e);
    }
  }

  @override
  Widget build(BuildContext context) {
    final scan = _scan;
    final small = Theme.of(context).textTheme.bodySmall;
    return AlertDialog(
      title: const Text('USB drives of the server'),
      content: SizedBox(
        width: 420,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (_error != null)
                Text(describeError(_error!))
              else if (scan == null)
                const Padding(
                  padding: EdgeInsets.all(24),
                  child: Center(child: CircularProgressIndicator()),
                )
              else if (scan.problem != null)
                Text(scan.problem!)
              else ...[
                if (scan.volumes.isEmpty)
                  const Text(
                    'No USB drive detected. Plug a drive into the server, then '
                    'rescan.',
                  ),
                for (final v in scan.volumes)
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    enabled: v.supported,
                    leading: const Icon(Icons.usb),
                    title: Text(v.displayName),
                    subtitle: Text(
                      [
                        v.device,
                        ?v.fsType,
                        if (v.sizeBytes != null) formatBytes(v.sizeBytes),
                        if (!v.supported) 'file system not supported',
                      ].join(' · '),
                    ),
                    onTap: () => Navigator.pop(context, v),
                  ),
                if (scan.protectedDisks > 0)
                  Text(
                    '${scan.protectedDisks} USB disk(s) used by the server '
                    'itself are not listed.',
                    style: small,
                  ),
              ],
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: scan == null && _error == null ? null : _rescan,
          child: const Text('Rescan'),
        ),
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
      ],
    );
  }
}
