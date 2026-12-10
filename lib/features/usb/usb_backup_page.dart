import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/widgets/common.dart';
import '../../core/widgets/dialogs.dart';
import '../../core/widgets/live_output_page.dart';
import '../../core/widgets/page_scaffold.dart';
import '../../data/models/log_entry.dart';
import '../../providers/log_provider.dart';
import '../../providers/settings_provider.dart';
import '../../providers/usb_provider.dart';
import '../../services/ssh/ssh_errors.dart';
import '../../services/usb/usb_backup.dart';
import '../../services/usb/usb_scanner.dart';
import '../../services/usb/usb_service.dart';
import 'cloud_root_dialog.dart';
import 'usb_import.dart';

/// Administrator: copy the cloud (or some of its folders) to a USB drive
/// plugged into the NAS. The data goes from the NAS to the drive, never
/// through this device; file names are never shown.
class UsbBackupPage extends ConsumerStatefulWidget {
  const UsbBackupPage({super.key});

  @override
  ConsumerState<UsbBackupPage> createState() => _UsbBackupPageState();
}

class _UsbBackupPageState extends ConsumerState<UsbBackupPage> {
  List<String>? _units;
  Object? _error;
  final Set<String> _selected = {};
  bool _mirror = false;
  bool _trash = false;
  bool _working = false;

  /// The drive of the last backup of this page, to eject it.
  UsbVolume? _volume;

  static const _topLabel = 'Files at the top level';
  static const _ages = [0, 7, 14, 30, 60, 90];

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    setState(() {
      _units = null;
      _error = null;
    });
    if (ref.read(settingsProvider).cloudRootOnNas.isEmpty) {
      setState(() => _units = const []);
      return;
    }
    try {
      final units = [...await ref.read(usbServiceProvider).backupUnits()];
      if (!mounted) return;
      setState(() {
        _units = [...units, usbBackupTopFiles];
        _selected
          ..clear()
          ..addAll(_units!);
      });
    } catch (e) {
      if (mounted) setState(() => _error = e);
    }
  }

  Future<void> _chooseRoot() async {
    await chooseCloudRoot(context);
    if (mounted) await _load();
  }

  Future<void> _start() async {
    if (_working || _selected.isEmpty) return;
    if (_mirror) {
      final ok = await typedConfirmDialog(
        context,
        title: 'Mirror the deletions?',
        message:
            'Files that no longer exist in the cloud (or that a member deleted '
            'by mistake) will also be removed from the backup. After that, the '
            'backup cannot bring them back. Only the chosen folders of '
            '$usbBackupFolder are affected.',
        phrase: 'MIRROR',
        confirmLabel: 'Mirror',
      );
      if (!ok || !mounted) return;
    }
    final picked = await pickUsbDrive(context);
    if (picked == null || !mounted) return;
    final usb = ref.read(usbServiceProvider);
    setState(() => _working = true);
    UsbVolume? volume;
    try {
      volume = await runWithProgress<UsbVolume>(
        context,
        'Preparing the drive…',
        () => usb.mount(picked),
        errorTitle: 'The drive could not be used',
      );
    } finally {
      if (mounted) setState(() => _working = false);
    }
    if (volume == null || !mounted) return;
    final drive = volume;
    // Mounted from now on: it can be ejected, whatever happens next.
    setState(() => _volume = drive);
    final units = [
      for (final u in _units ?? const <String>[])
        if (_selected.contains(u)) u,
    ];
    final includeTrash = _trash;
    if (drive.fsType == 'vfat' && !await _acceptFat32(units, includeTrash)) {
      return;
    }
    if (!mounted) return;
    final job = UsbService.newJob();
    final log = ref.read(activitySinkProvider);
    final busy = ref.read(usbBusyProvider.notifier)..begin();
    final settings = ref.read(settingsProvider.notifier);
    final mirror = _mirror;
    final summary =
        '${units.length} folder(s)${mirror ? ', mirroring deletions' : ''}';
    log(LogLevel.info, LogCategory.usb, 'USB backup started: $summary');
    await LiveOutputPage.open(
      context,
      title: 'Backup to a USB drive',
      subtitle: summary,
      start: () => usb.backupToUsb(
        drive,
        units,
        job: job,
        mirrorDeletions: mirror,
        includeTrash: includeTrash,
      ),
      onStop: () => usb.stopImport(job),
      stopWarning: 'What is already copied stays on the drive. The cloud is not changed.',
      leaveWarning:
          'The backup goes on while the app stays open, but can no longer be '
          'stopped from here.',
      onFinished: (code, cancelled, error) {
        busy.end();
        final ok = code == 0 && !cancelled && error == null;
        if (ok) {
          settings.change(
            (s) => s.copyWith(
              lastUsbBackupAt: DateTime.now().toUtc().toIso8601String(),
            ),
          );
        }
        log(
          ok ? LogLevel.info : LogLevel.error,
          LogCategory.usb,
          ok
              ? 'USB backup completed: $summary'
              : cancelled
              ? 'USB backup stopped by the user: $summary'
              : 'USB backup failed (${error == null ? 'exit code $code' : describeError(error)}): $summary',
        );
      },
    );
  }

  /// A FAT32 drive takes no file over 4 GiB: said before anything is copied,
  /// rather than after minutes of copy. False = nothing is to be copied.
  Future<bool> _acceptFat32(List<String> units, bool includeTrash) async {
    setState(() => _working = true);
    try {
      final count = await runWithProgress<int>(
        context,
        'Checking what has to be copied…',
        () => ref
            .read(usbServiceProvider)
            .backupBigFiles(units, includeTrash: includeTrash),
        errorTitle: 'The backup could not start',
      );
      if (count == null || !mounted) return false;
      if (count == 0) return true;
      return await confirmDialog(
        context,
        title: 'Files too large for this drive',
        message:
            'This drive is FAT32: $count file(s) over 4 GiB cannot be copied. '
            'Use a drive formatted in exFAT, NTFS or ext4.\n\n'
            'You can copy the rest: the backup is then reported as incomplete, '
            'and the date of the last backup is not updated.',
        confirmLabel: 'Copy the rest',
        icon: Icons.warning_amber_outlined,
      );
    } finally {
      if (mounted) setState(() => _working = false);
    }
  }

  Future<void> _eject() async {
    final volume = _volume;
    if (volume == null) return;
    setState(() => _working = true);
    try {
      await ref.read(usbServiceProvider).eject(volume);
      ref.read(activitySinkProvider)(
        LogLevel.info,
        LogCategory.usb,
        'USB drive ejected: ${volume.displayName}',
      );
      if (!mounted) return;
      setState(() => _volume = null);
      showSnack(context, 'You can unplug the drive.');
    } catch (e) {
      if (mounted) await showErrorDialog(context, e, title: 'Not ejected');
    } finally {
      if (mounted) setState(() => _working = false);
    }
  }

  String _lastText(String last) {
    final at = DateTime.tryParse(last);
    if (at == null) return 'No backup made with this app yet.';
    final days = DateTime.now().toUtc().difference(at.toUtc()).inDays;
    final when = days <= 0 ? 'today' : '$days day(s) ago';
    return 'Last complete backup: $when (${at.toLocal().toString().substring(0, 16)}).';
  }

  @override
  Widget build(BuildContext context) {
    final settings = ref.watch(settingsProvider);
    final busy = ref.watch(usbBusyProvider) > 0;
    final units = _units;
    final canStart =
        !_working && !busy && _selected.isNotEmpty && units != null;
    return Scaffold(
      appBar: AppBar(title: const Text('Backup to a USB drive')),
      body: SafeArea(
        child: PageBody(
          maxWidth: 760,
          children: [
            const InfoBanner(
              text:
                  'Copies the cloud from the NAS to a USB drive plugged into '
                  'the NAS, in the folder $usbBackupFolder of the drive. The '
                  'data never goes through this device. Nothing is deleted from '
                  'the drive unless you ask for it, and file names are never '
                  'shown.',
            ),
            SectionCard(
              title: 'Last backup',
              icon: Icons.history,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(_lastText(settings.lastUsbBackupAt)),
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      const Expanded(child: Text('Alert in Alerts after')),
                      DropdownButton<int>(
                        value: _ages.contains(settings.usbBackupMaxAgeDays)
                            ? settings.usbBackupMaxAgeDays
                            : 30,
                        items: [
                          for (final d in _ages)
                            DropdownMenuItem(
                              value: d,
                              child: Text(d == 0 ? 'Never' : '$d days'),
                            ),
                        ],
                        onChanged: (d) {
                          if (d == null) return;
                          ref
                              .read(settingsProvider.notifier)
                              .change(
                                (s) => s.copyWith(usbBackupMaxAgeDays: d),
                              );
                        },
                      ),
                    ],
                  ),
                ],
              ),
            ),
            if (settings.cloudRootOnNas.isEmpty)
              SectionCard(
                title: 'Cloud folder on the NAS',
                icon: Icons.cloud_outlined,
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: FilledButton(
                    onPressed: _chooseRoot,
                    child: const Text('Set the cloud folder'),
                  ),
                ),
              )
            else
              SectionCard(
                title: 'What to back up',
                icon: Icons.folder_copy_outlined,
                trailing: IconButton(
                  tooltip: 'Reload',
                  onPressed: _working ? null : _load,
                  icon: const Icon(Icons.refresh),
                ),
                child: _error != null
                    ? Text(describeError(_error!))
                    : units == null
                    ? const Padding(
                        padding: EdgeInsets.all(16),
                        child: Center(child: CircularProgressIndicator()),
                      )
                    : Column(
                        children: [
                          for (final u in units)
                            CheckboxListTile(
                              contentPadding: EdgeInsets.zero,
                              dense: true,
                              value: _selected.contains(u),
                              title: Text(
                                u == usbBackupTopFiles ? _topLabel : u,
                              ),
                              onChanged: (v) => setState(
                                () => v == true
                                    ? _selected.add(u)
                                    : _selected.remove(u),
                              ),
                            ),
                          const Divider(),
                          SwitchListTile(
                            contentPadding: EdgeInsets.zero,
                            title: const Text('Include the trash and versions'),
                            subtitle: const Text(
                              'Off: .trash and .versions folders are left out',
                            ),
                            value: _trash,
                            onChanged: (v) => setState(() => _trash = v),
                          ),
                          SwitchListTile(
                            contentPadding: EdgeInsets.zero,
                            title: const Text('Mirror deletions'),
                            subtitle: const Text(
                              'Dangerous: also removes from the backup what '
                              'was deleted from the cloud',
                            ),
                            value: _mirror,
                            onChanged: (v) => setState(() => _mirror = v),
                          ),
                        ],
                      ),
              ),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                FilledButton.icon(
                  onPressed: canStart ? _start : null,
                  icon: const Icon(Icons.usb),
                  label: const Text('Choose the drive and start'),
                ),
                if (_volume != null)
                  OutlinedButton.icon(
                    onPressed: _working || busy ? null : _eject,
                    icon: const Icon(Icons.eject),
                    label: const Text('Eject the drive'),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
