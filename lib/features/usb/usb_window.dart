import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

import '../../core/utils/format.dart';
import '../../core/widgets/breadcrumbs.dart';
import '../../core/widgets/common.dart';
import '../../core/widgets/dialogs.dart';
import '../../core/widgets/file_icons.dart';
import '../../core/widgets/live_output_page.dart';
import '../../data/models/log_entry.dart';
import '../../data/models/remote_entry.dart';
import '../../providers/cloud_providers.dart';
import '../../providers/family_provider.dart';
import '../../providers/log_provider.dart';
import '../../providers/session_provider.dart';
import '../../providers/settings_provider.dart';
import '../../providers/usb_provider.dart';
import '../../services/cloud/cloud_backend.dart';
import '../../services/family/family_layout.dart';
import '../../services/family/quota.dart';
import '../../services/ssh/ssh_errors.dart';
import '../../services/usb/usb_scanner.dart';
import '../../services/usb/usb_service.dart';
import '../cloud/cloud_drag.dart';
import '../cloud/cloud_tiles.dart';
import 'cloud_root_dialog.dart';

/// Files of the drive being dragged (their paths on the NAS).
class UsbDrag {
  const UsbDrag(this.paths);
  final List<String> paths;
}

/// The explorer of one USB drive: its files on one side, the destination in
/// the cloud on the other. The copy runs on the NAS and only reads the drive.
class UsbWindow extends ConsumerStatefulWidget {
  const UsbWindow({
    super.key,
    required this.volume,
    this.announce = false,
    this.destination = '/',
  });

  final UsbVolume volume;

  /// Cloud folder the destination pane opens on.
  final String destination;

  /// Opened because the drive has just been plugged in.
  final bool announce;

  static bool _open = false;

  /// Only one window at a time.
  static bool get isOpen => _open;

  static Future<void> show(
    BuildContext context,
    UsbVolume volume, {
    bool announce = false,
    String destination = '/',
  }) async {
    if (_open) return;
    _open = true;
    try {
      await showDialog<void>(
        context: context,
        barrierDismissible: false,
        builder: (context) {
          final size = MediaQuery.sizeOf(context);
          final window = UsbWindow(
            volume: volume,
            announce: announce,
            destination: destination,
          );
          return size.width < 700
              ? Dialog.fullscreen(child: window)
              : Dialog(
                  clipBehavior: Clip.antiAlias,
                  child: SizedBox(
                    width: 1100,
                    height: size.height * 0.85,
                    child: window,
                  ),
                );
        },
      );
    } finally {
      _open = false;
    }
  }

  @override
  ConsumerState<UsbWindow> createState() => _UsbWindowState();
}

class _UsbWindowState extends ConsumerState<UsbWindow> {
  /// Null until mounted.
  UsbVolume? _volume;
  Object? _error;
  bool _working = false;

  String _usbPath = '/';
  List<RemoteEntry>? _entries;
  Object? _usbError;
  final Set<String> _usbSelected = {};

  late String _cloudPath = widget.destination;
  List<FbItem>? _items;
  Object? _cloudError;

  UsbService get _usb => ref.read(usbServiceProvider);

  String get _me => ref.read(sessionProvider).session?.username ?? '';

  /// Another member's folder: a destination, never browsed.
  bool _private(String path) =>
      fbPath.isWithin(FamilyLayout.usersRoot, path) &&
      !FamilyLayout.isWithinOrEqual(FamilyLayout.homeOf(_me), path);

  @override
  void initState() {
    super.initState();
    unawaited(_mount());
    unawaited(_openCloud(widget.destination));
  }

  Future<void> _mount() async {
    setState(() => _error = null);
    try {
      final volume = await _usb.mount(widget.volume);
      if (!mounted) return;
      setState(() {
        _volume = volume;
        _usbPath = volume.mountPoint!;
      });
      await _openUsb(volume.mountPoint!);
    } catch (e) {
      if (mounted) setState(() => _error = e);
    }
  }

  Future<void> _openUsb(String path) async {
    setState(() {
      if (path != _usbPath) _usbSelected.clear();
      _usbPath = path;
      _entries = null;
      _usbError = null;
    });
    try {
      final entries = await _usb.list(
        path,
        showHidden: ref.read(settingsProvider).showHiddenFiles,
      );
      if (mounted && path == _usbPath) setState(() => _entries = entries);
    } catch (e) {
      if (mounted && path == _usbPath) setState(() => _usbError = e);
    }
  }

  Future<void> _openCloud(String path) async {
    setState(() {
      _cloudPath = path;
      _items = null;
      _cloudError = null;
    });
    if (_private(path)) {
      setState(() => _items = const []);
      return;
    }
    try {
      final backend = ref.read(cloudBackendProvider);
      if (backend == null) {
        throw const CloudException('No FileBrowser server configured.');
      }
      final listing = await backend.list(path);
      final items = [
        for (final i in listing.items)
          if (!FamilyLayout.isAppPath(i.path) &&
              (path == FamilyLayout.usersRoot
                  ? i.isDir
                  : i.path == FamilyLayout.usersRoot ||
                        FamilyLayout.isVisible(i.path, _me)))
            i,
      ]..sort((a, b) {
        if (a.isDir != b.isDir) return a.isDir ? -1 : 1;
        return a.name.toLowerCase().compareTo(b.name.toLowerCase());
      });
      if (mounted && path == _cloudPath) setState(() => _items = items);
    } catch (e) {
      if (mounted && path == _cloudPath) setState(() => _cloudError = e);
    }
  }

  static String _count(List<String> paths) => paths.length == 1
      ? '"${p.posix.basename(paths.first)}"'
      : '${paths.length} items';

  static String _folderName(String path) =>
      path == '/' ? 'the Cloud root' : path;

  /// Everything that can refuse a copy, checked before it starts: the copy on
  /// the NAS goes through none of the usual checks.
  Future<void> _check(List<String> paths, String folder) async {
    if (ref.read(usbBusyProvider) > 0) {
      throw const UsbException('A copy is already running: wait for it to end.');
    }
    await verifyCloudRoot(ref);
    final admin = ref.read(familyAdminProvider);
    final backend = ref.read(cloudBackendProvider);
    if (admin == null || backend == null) {
      throw const UsbException(
        'The quotas cannot be checked, so nothing is copied.',
      );
    }
    final book = await admin.readBook();
    final needed = await _usb.sizeOf(paths);
    await ensureImportFits(backend, book, folder, needed);
    final free = await _usb.freeSpace(folder);
    if (needed > free) {
      throw UsbException(
        'Not enough free space on the server: ${formatBytes(needed)} needed, '
        '${formatBytes(free)} free.',
      );
    }
  }

  /// From the drive into [folder] of the cloud. [confirm] after a drop.
  Future<void> _toCloud(
    List<String> paths,
    String folder, {
    bool confirm = false,
  }) async {
    final volume = _volume;
    if (volume == null || paths.isEmpty || _working) return;
    if (folder == FamilyLayout.usersRoot) {
      showSnack(context, 'Open or drop onto the folder of a member.');
      return;
    }
    if (FamilyLayout.isAppPath(folder)) return;
    if (confirm) {
      final ok = await confirmDialog(
        context,
        title: 'Copy ${_count(paths)}?',
        message:
            'To ${_folderName(folder)}. Existing files are never overwritten.',
        confirmLabel: 'Copy',
        icon: Icons.usb,
      );
      if (!ok || !mounted) return;
    }
    if (ref.read(settingsProvider).cloudRootOnNas.isEmpty) {
      await chooseCloudRoot(context);
      if (!mounted || ref.read(settingsProvider).cloudRootOnNas.isEmpty) return;
    }
    setState(() => _working = true);
    try {
      await _check(paths, folder);
    } catch (e) {
      if (mounted) await showErrorDialog(context, e, title: 'Not started');
      return;
    } finally {
      if (mounted) setState(() => _working = false);
    }
    if (!mounted) return;
    final summary = '${_count(paths)} to ${_folderName(folder)}';
    final log = ref.read(activitySinkProvider);
    final busy = ref.read(usbBusyProvider.notifier)..begin();
    // Kept for the Stop button: the window may be gone by then.
    final usb = _usb;
    final job = UsbService.newJob();
    log(LogLevel.info, LogCategory.usb, 'USB copy started: $summary');
    await LiveOutputPage.open(
      context,
      title: 'USB copy',
      subtitle: summary,
      start: () => usb.importToCloud(volume, paths, folder, job: job),
      onStop: () => usb.stopImport(job),
      stopWarning:
          'The item being copied is removed from the Cloud; what is already '
          'copied stays. The drive is not changed.',
      leaveWarning:
          'The copy goes on while the app stays open, but can no longer be '
          'stopped from here.',
      onFinished: (code, cancelled, error) {
        busy.end();
        final ok = code == 0 && !cancelled && error == null;
        log(
          ok ? LogLevel.info : LogLevel.error,
          LogCategory.usb,
          ok
              ? 'USB copy completed: $summary'
              : cancelled
              ? 'USB copy stopped by the user: $summary'
              : 'USB copy failed (${error == null ? 'exit code $code' : describeError(error)}): $summary',
        );
      },
    );
    if (!mounted) return;
    setState(_usbSelected.clear);
    await Future.wait([_openUsb(_usbPath), _openCloud(_cloudPath)]);
  }

  Future<void> _eject() async {
    final volume = _volume;
    if (volume == null) return;
    setState(() => _working = true);
    try {
      await _usb.eject(volume);
      ref.read(activitySinkProvider)(
        LogLevel.info,
        LogCategory.usb,
        'USB drive ejected: ${volume.displayName}',
      );
      if (!mounted) return;
      final messenger = ScaffoldMessenger.maybeOf(context);
      Navigator.pop(context);
      messenger?.showSnackBar(
        const SnackBar(content: Text('You can unplug the drive.')),
      );
    } catch (e) {
      if (mounted) await showErrorDialog(context, e, title: 'Not ejected');
    } finally {
      if (mounted) setState(() => _working = false);
    }
  }

  Widget _usbPane() {
    final volume = _volume;
    if (_error != null) {
      return EmptyState(
        icon: Icons.usb_off,
        title: 'The drive cannot be opened',
        message: describeError(_error!),
        action: OutlinedButton(onPressed: _mount, child: const Text('Retry')),
      );
    }
    if (volume == null) {
      return const Center(child: CircularProgressIndicator());
    }
    final root = volume.mountPoint!;
    final entries = _entries;
    final selected = _usbSelected.toList();
    final Widget body;
    if (_usbError != null) {
      body = EmptyState(
        icon: Icons.error_outline,
        title: 'Cannot open this folder',
        message: describeError(_usbError!),
      );
    } else if (entries == null) {
      body = const Center(child: CircularProgressIndicator());
    } else if (entries.isEmpty) {
      body = const EmptyState(icon: Icons.folder_open, title: 'Empty folder');
    } else {
      body = ListView.builder(
        itemCount: entries.length,
        itemBuilder: (context, i) {
          final e = entries[i];
          if (e.isSymlink) {
            return ListTile(
              dense: true,
              enabled: false,
              leading: const Checkbox(value: false, onChanged: null),
              title: Text(e.name, overflow: TextOverflow.ellipsis),
              subtitle: const Text('Link, not copied'),
            );
          }
          final checked = _usbSelected.contains(e.path);
          void toggle() => setState(() {
            if (!_usbSelected.remove(e.path)) _usbSelected.add(e.path);
          });
          final dragged = checked ? selected : [e.path];
          return MouseDraggable<UsbDrag>(
            data: UsbDrag(dragged),
            icon: Icons.usb,
            label: _count(dragged),
            child: ListTile(
              dense: true,
              leading: Checkbox(value: checked, onChanged: (_) => toggle()),
              title: Row(
                children: [
                  Icon(
                    fileIcon(name: e.name, isDir: e.isDirectory),
                    size: 20,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(e.name, overflow: TextOverflow.ellipsis),
                  ),
                ],
              ),
              trailing: e.isDirectory ? null : Text(formatBytes(e.size)),
              onTap: e.isDirectory ? () => _openUsb(e.path) : toggle,
            ),
          );
        },
      );
    }
    final all = [
      for (final e in entries ?? const <RemoteEntry>[])
        if (!e.isSymlink) e.path,
    ];
    return _Pane(
      path: Breadcrumbs(
        path: _usbPath,
        root: root,
        rootLabel: 'USB',
        onTap: _openUsb,
      ),
      onUp: _usbPath == root ? null : () => _openUsb(p.posix.dirname(_usbPath)),
      body: body,
      footer: Wrap(
        spacing: 8,
        runSpacing: 4,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          Text('${selected.length} selected'),
          TextButton(
            onPressed: all.isEmpty
                ? null
                : () => setState(
                    () => selected.length == all.length
                        ? _usbSelected.clear()
                        : _usbSelected.addAll(all),
                  ),
            child: Text(
              all.isNotEmpty && selected.length == all.length
                  ? 'Select none'
                  : 'Select all',
            ),
          ),
          FilledButton.icon(
            onPressed: selected.isEmpty || _working
                ? null
                : () => _toCloud(selected, _cloudPath),
            icon: const Icon(Icons.download_done),
            label: Text(
              'Copy to ${_cloudPath == '/' ? 'Cloud root' : p.posix.basename(_cloudPath)}',
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ],
      ),
    );
  }

  Widget _cloudPane() {
    if (ref.watch(settingsProvider.select((s) => s.cloudRootOnNas)).isEmpty) {
      return EmptyState(
        icon: Icons.cloud_outlined,
        title: 'Where are the cloud files?',
        message: 'Choose the cloud folder of the NAS once, to copy to and from it.',
        action: FilledButton(
          onPressed: () => chooseCloudRoot(context),
          child: const Text('Choose'),
        ),
      );
    }
    final items = _items;
    final Widget body;
    if (_cloudError != null) {
      body = EmptyState(
        icon: Icons.error_outline,
        title: 'Cannot open this folder',
        message: describeError(_cloudError!),
      );
    } else if (items == null) {
      body = const Center(child: CircularProgressIndicator());
    } else if (_private(_cloudPath)) {
      body = const EmptyState(
        icon: Icons.lock_outline,
        title: "A member's folder",
        message: 'Its content is not shown. You can copy files into it.',
      );
    } else if (items.isEmpty) {
      body = const EmptyState(icon: Icons.folder_open, title: 'Empty folder');
    } else {
      body = ListView.builder(
        itemCount: items.length,
        itemBuilder: (context, i) {
          final item = items[i];
          final tile = ListTile(
            dense: true,
            enabled: item.isDir,
            leading: Icon(iconForItem(item), size: 20),
            title: Text(item.name, overflow: TextOverflow.ellipsis),
            trailing: item.isDir ? null : Text(formatBytes(item.size)),
            onTap: item.isDir ? () => _openCloud(item.path) : null,
          );
          return item.isDir
              ? _Drop<UsbDrag>(
                  onDrop: (d) => _toCloud(d.paths, item.path, confirm: true),
                  child: tile,
                )
              : tile;
        },
      );
    }
    return _Pane(
      path: Breadcrumbs(path: _cloudPath, rootLabel: 'Cloud', onTap: _openCloud),
      onUp: _cloudPath == '/'
          ? null
          : () => _openCloud(p.posix.dirname(_cloudPath)),
      body: _Drop<UsbDrag>(
        onDrop: (d) => _toCloud(d.paths, _cloudPath, confirm: true),
        child: body,
      ),
      footer: Text('Copies go to ${_folderName(_cloudPath)}'),
    );
  }

  @override
  Widget build(BuildContext context) {
    // The folder was just chosen: the lists follow the new setting.
    ref.watch(usbServiceProvider);
    final busy = ref.watch(usbBusyProvider) > 0;
    final wide = MediaQuery.sizeOf(context).width >= 900;
    final appBar = AppBar(
      automaticallyImplyLeading: false,
      leading: IconButton(
        tooltip: 'Close',
        icon: const Icon(Icons.close),
        onPressed: () => Navigator.pop(context),
      ),
      title: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(widget.announce ? 'USB drive connected' : 'USB drive'),
          Text(
            widget.volume.displayName,
            style: Theme.of(context).textTheme.bodySmall,
            overflow: TextOverflow.ellipsis,
          ),
        ],
      ),
      actions: [
        TextButton.icon(
          onPressed: _volume == null || busy || _working ? null : _eject,
          icon: const Icon(Icons.eject),
          label: const Text('Eject'),
        ),
        const SizedBox(width: 8),
      ],
      bottom: wide
          ? null
          : const TabBar(
              tabs: [Tab(text: 'USB drive'), Tab(text: 'Destination')],
            ),
    );
    final progress = _working
        ? const LinearProgressIndicator(minHeight: 2)
        : const SizedBox(height: 2);
    return DefaultTabController(
      length: 2,
      child: Scaffold(
        appBar: appBar,
        body: Column(
          children: [
            progress,
            // A saved folder that FileBrowser no longer serves: say it before
            // anything is copied to the wrong place.
            if (ref.watch(settingsProvider.select((s) => s.cloudRootOnNas)).isNotEmpty)
              const Padding(
                padding: EdgeInsets.fromLTRB(12, 8, 12, 0),
                child: CloudRootWarning(),
              ),
            Expanded(
              child: wide
                  ? Row(
                      children: [
                        Expanded(child: _usbPane()),
                        const VerticalDivider(width: 1),
                        Expanded(child: _cloudPane()),
                      ],
                    )
                  : TabBarView(
                      physics: const NeverScrollableScrollPhysics(),
                      children: [_usbPane(), _cloudPane()],
                    ),
            ),
          ],
        ),
      ),
    );
  }
}

class _Pane extends StatelessWidget {
  const _Pane({
    required this.path,
    required this.onUp,
    required this.body,
    required this.footer,
  });

  final Widget path;
  final VoidCallback? onUp;
  final Widget body;
  final Widget footer;

  @override
  Widget build(BuildContext context) => Column(
    children: [
      Row(
        children: [
          IconButton(
            tooltip: 'Up one level',
            icon: const Icon(Icons.arrow_upward),
            onPressed: onUp,
          ),
          Expanded(child: path),
        ],
      ),
      const Divider(height: 1),
      Expanded(child: body),
      const Divider(height: 1),
      SizedBox(
        width: double.infinity,
        child: Padding(padding: const EdgeInsets.all(8), child: footer),
      ),
    ],
  );
}

/// Highlights what can receive the dragged data.
class _Drop<T extends Object> extends StatelessWidget {
  const _Drop({required this.onDrop, required this.child});

  final ValueChanged<T> onDrop;
  final Widget child;

  @override
  Widget build(BuildContext context) => DragTarget<T>(
    onAcceptWithDetails: (details) => onDrop(details.data),
    builder: (context, candidates, _) => DecoratedBox(
      position: DecorationPosition.foreground,
      decoration: BoxDecoration(
        border: candidates.isEmpty
            ? null
            : Border.all(color: Theme.of(context).colorScheme.primary, width: 2),
      ),
      child: child,
    ),
  );
}
