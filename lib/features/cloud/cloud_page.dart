import 'dart:async';

import 'package:desktop_drop/desktop_drop.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path_provider/path_provider.dart';

import '../../core/constants.dart';
import '../../core/utils/file_names.dart';
import '../../core/utils/format.dart';
import '../../core/utils/platform_info.dart';
import '../../core/widgets/brand.dart';
import '../../core/widgets/common.dart';
import '../../core/widgets/tv.dart';
import '../../core/widgets/dialogs.dart';
import '../../core/widgets/shell_menu.dart';
import '../../data/models/log_entry.dart';
import '../../providers/auto_shutdown_provider.dart';
import '../../providers/cloud_providers.dart';
import '../../providers/express_sync_provider.dart';
import '../../providers/log_provider.dart';
import '../../providers/parity_provider.dart';
import '../../providers/session_provider.dart';
import '../../providers/settings_provider.dart';
import '../../providers/transfers_provider.dart';
import '../../providers/trash_provider.dart';
import '../../providers/wake_provider.dart';
import '../../services/cloud/cloud_backend.dart';
import '../../services/cloud/explorer.dart';
import '../../services/family/family_layout.dart';
import '../../services/family/quota.dart';
import '../../services/family/session.dart';
import '../../services/family/share_rules.dart';
import '../../services/parity/parity.dart';
import '../../services/ssh/ssh_errors.dart';
import '../../services/trash/trash_service.dart';
import '../../services/wake/wake_service.dart';
import '../control/snapraid_flows.dart';
import '../backup/backup_page.dart';
import '../settings/filebrowser_settings_page.dart';
import '../shell/home_shell.dart';
import '../usb/usb_import.dart';
import '../wake/wake_panel.dart';
import 'cloud_drag.dart';
import 'cloud_folder_picker.dart';
import 'cloud_tiles.dart';
import 'cloud_toolbar.dart';
import 'share_dialog.dart';
import 'shares_page.dart';
import 'cloud_viewer.dart';
import 'cloud_views.dart';
import 'media_timeline_page.dart';
import 'quick_sort_page.dart';
import 'transfer_bar.dart';
import 'transfers_sheet.dart';
import 'trash_page.dart';
import 'versions_dialog.dart';

class _ItemAction {
  const _ItemAction(this.label, this.icon, this.run);
  final String label;
  final IconData icon;
  final VoidCallback run;
}

/// The Cloud tab: files of the FileBrowser instance running on the NAS.
///
/// * "All files" browses folders; Photos / Videos / Documents and the search
///   field use FileBrowser's streamed search in the current folder (or
///   everywhere).
/// * List or grid layout, sortable, server thumbnails cached on the device.
/// * Upload (files, photos, folders and drag and drop on desktop), open,
///   download, share, new folder, rename, copy, move and delete (to the trash).
/// * Multiple selection: long press, Ctrl/Shift+click and Ctrl+A.
class CloudPage extends ConsumerStatefulWidget {
  const CloudPage({super.key});

  @override
  ConsumerState<CloudPage> createState() => _CloudPageState();
}

class _CloudPageState extends ConsumerState<CloudPage> with SingleTickerProviderStateMixin {
  static const _maxResults = 2000;

  late final TabController _tabs = TabController(length: FbCategory.values.length, vsync: this)
    ..addListener(_onTabChanged);
  final _searchCtl = TextEditingController();
  final _searchFocus = FocusNode();
  Timer? _debounce;

  String? _path;
  List<FbItem>? _items;
  Object? _error;
  bool _loading = false;
  int _request = 0;
  final _selected = ItemSelection();
  /// Holds the keyboard shortcuts; the arrows go to the items, not to it.
  final _listFocus = FocusNode(debugLabel: 'cloud list', skipTraversal: true);

  /// Files from the system are being dragged over the window.
  bool _dropping = false;

  StreamSubscription<FbItem>? _searchSub;
  List<FbItem> _results = const [];
  final List<FbItem> _pendingResults = [];
  Timer? _flush;
  bool _searchRunning = false;
  bool _searchTruncated = false;
  bool _everywhere = false;

  FbCategory get _category => FbCategory.values[_tabs.index];
  bool get _searchMode =>
      _category != FbCategory.all || _searchCtl.text.trim().isNotEmpty;
  CloudSession? get _session => ref.read(sessionProvider).session;
  String get _root => _session?.rootOf(_path ?? _session!.home) ?? '/';
  String get _scope => _everywhere ? _root : (_path ?? _root);
  bool get _canGoUp => _path != null && _path != _root;
  bool get _selecting => _selectMode || _selected.isNotEmpty;

  /// "Select" was pressed: taps select, even before anything is selected.
  bool _selectMode = false;

  void _endSelection() {
    _selectMode = false;
    _selected.clear();
  }
  CloudBackend? get _fb => ref.read(cloudBackendProvider);

  /// Reads the sync state once the Cloud is on screen.
  void _checkSync() => WidgetsBinding.instance.addPostFrameCallback((_) {
    if (mounted) unawaited(ref.read(expressSyncProvider.notifier).refresh());
  });

  @override
  void initState() {
    super.initState();
    _checkSync();
    unawaited(_init());
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _flush?.cancel();
    unawaited(_searchSub?.cancel());
    _tabs.dispose();
    _searchCtl.dispose();
    _searchFocus.dispose();
    _listFocus.dispose();
    super.dispose();
  }

  void _log(LogLevel level, String message) =>
      ref.read(activitySinkProvider)(level, LogCategory.files, message);

  // --- Navigation ----------------------------------------------------------------

  Future<void> _init() async {
    await _stopSearch();
    if (!mounted) return;
    setState(() {
      _path = null;
      _items = null;
      _results = const [];
      _error = null;
      _endSelection();
    });
    final session = _session;
    if (_fb == null || session == null) return;
    final start = _startFolder(session);
    await _open(start, fallbackToRoot: start != session.home);
  }

  /// The configured start folder if this account may browse it, else home.
  String _startFolder(CloudSession session) {
    final start = normalizeFbPath(ref.read(settingsProvider).cloudStartPath);
    return start != '/' && session.canBrowse(start) ? start : session.home;
  }

  Future<void> _open(String path, {bool fallbackToRoot = false}) async {
    final fb = _fb;
    final session = _session;
    if (fb == null || session == null) return;
    var target = normalizeFbPath(path);
    if (!session.canBrowse(target)) target = session.home;
    final request = ++_request;
    setState(() {
      _loading = true;
      _error = null;
      if (target != _path) _endSelection();
    });
    try {
      final listing = await fb.list(target);
      if (!mounted || request != _request) return;
      setState(() {
        _path = target;
        _items = listing.items
            .where((i) => FamilyLayout.isVisible(i.path, session.username))
            .toList();
        _selected.retain(listing.items);
      });
      if (_searchMode) unawaited(_runSearch());
    } catch (e) {
      if (!mounted || request != _request) return;
      if (fallbackToRoot &&
          e is CloudException &&
          (e.isNotFound || e.isForbidden)) {
        await _open(session.home);
        return;
      }
      setState(() {
        _error = e;
        _path ??= target;
      });
    } finally {
      if (mounted && request == _request) setState(() => _loading = false);
    }
  }

  Future<void> _refresh() async {
    if (_path == null) return _init();
    if (_searchMode) return _runSearch();
    await _open(_path!);
  }

  void _up() {
    final path = _path;
    if (path == null || !_canGoUp) return;
    unawaited(_open(fbPath.dirname(path)));
  }

  void _browseTo(String folder) {
    _searchCtl.clear();
    _everywhere = false;
    if (_tabs.index != 0) {
      _tabs.index = 0; // triggers _onTabChanged
    }
    unawaited(_stopSearch());
    unawaited(_open(folder));
  }

  // --- Search ------------------------------------------------------------------------

  void _onTabChanged() {
    if (_tabs.indexIsChanging) return;
    setState(_endSelection);
    if (_searchMode) {
      unawaited(_runSearch());
    } else {
      unawaited(_stopSearch());
    }
  }

  void _onSearchChanged(String _) {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 450), () {
      if (!mounted) return;
      if (_searchMode) {
        unawaited(_runSearch());
      } else {
        unawaited(_stopSearch());
        setState(() {});
      }
    });
    setState(() {});
  }

  Future<void> _stopSearch() async {
    _flush?.cancel();
    _flush = null;
    _pendingResults.clear();
    final sub = _searchSub;
    _searchSub = null;
    await sub?.cancel();
    if (mounted && _searchRunning) setState(() => _searchRunning = false);
  }

  static bool _isHiddenPath(String path) =>
      path.split('/').any((segment) => segment.startsWith('.'));

  Future<void> _runSearch() async {
    await _stopSearch();
    final fb = _fb;
    final query = _category.query(_searchCtl.text);
    if (fb == null || query == null || !mounted) return;
    final showHidden = ref.read(settingsProvider).showHiddenFiles;
    final category = _category;
    setState(() {
      _results = const [];
      _searchRunning = true;
      _searchTruncated = false;
      _error = null;
      _endSelection();
    });
    late final StreamSubscription<FbItem> sub;
    sub = fb.search(_scope, query).listen(
      (item) {
        if (!category.matches(item)) return;
        if (_session?.canBrowse(item.path) != true) return;
        if (!showHidden && _isHiddenPath(item.path)) return;
        _pendingResults.add(item);
        if (_results.length + _pendingResults.length >= _maxResults) {
          _searchTruncated = true;
          unawaited(sub.cancel());
          _flushResults(done: true);
          return;
        }
        _flush ??= Timer(const Duration(milliseconds: 200), _flushResults);
      },
      onError: (Object e) {
        if (!mounted || _searchSub != sub) return;
        _flushResults(done: true);
        setState(() => _error = e);
      },
      onDone: () {
        if (mounted && _searchSub == sub) _flushResults(done: true);
      },
      cancelOnError: true,
    );
    _searchSub = sub;
  }

  void _flushResults({bool done = false}) {
    _flush?.cancel();
    _flush = null;
    if (!mounted) return;
    setState(() {
      if (_pendingResults.isNotEmpty) {
        _results = [..._results, ..._pendingResults];
        _pendingResults.clear();
      }
      if (done) {
        _searchRunning = false;
        _searchSub = null;
      }
    });
  }

  // --- Item actions ---------------------------------------------------------------

  CloudSort get _sort => CloudSort.values.firstWhere(
    (s) => s.name == ref.read(settingsProvider).cloudSort,
    orElse: () => CloudSort.name,
  );

  List<FbItem> get _visible {
    final settings = ref.read(settingsProvider);
    var items = _searchMode ? _results : _items ?? const <FbItem>[];
    if (!_searchMode && !settings.showHiddenFiles) {
      items = items.where((i) => !i.isHidden).toList();
    }
    return sortItems(items, _sort, ascending: settings.cloudSortAscending);
  }

  void _toggle(FbItem item) => setState(() => _selected.toggle(item));

  void _selectAll() => setState(() => _selected.selectAll(_visible));

  /// Click or tap, with the desktop modifiers.
  void _tap(FbItem item) {
    final keys = HardwareKeyboard.instance;
    if (PlatformInfo.isDesktop) _listFocus.requestFocus();
    if (keys.isShiftPressed) {
      setState(() => _selected.range(_visible, item));
    } else if (keys.isControlPressed || keys.isMetaPressed || _selecting) {
      _toggle(item);
    } else {
      _openItem(item);
    }
  }

  void _openItem(FbItem item) {
    if (item.isDir) {
      _browseTo(item.path);
    } else if (canPreviewItem(item)) {
      unawaited(
        openCloudViewer(
          context,
          item,
          siblings: _visible,
          onDownload: (i) => _download([i]),
          onOpenExternally: (i) => unawaited(_openExternally(i)),
        ),
      );
    } else {
      unawaited(_openExternally(item));
    }
  }

  /// A temporary copy, opened by the application of the system.
  Future<void> _openExternally(FbItem item) async {
    if (isRiskyToOpen(item.name)) {
      final download = await confirmDialog(
        context,
        title: 'Not opened from the Cloud',
        message:
            '"${item.name}" can run programs on your device. Download it, then '
            'open it yourself only if you trust it.',
        confirmLabel: 'Download',
        icon: Icons.warning_amber_outlined,
      );
      if (download && mounted) await _download([item]);
      return;
    }
    ref.read(transfersProvider.notifier).download([item], const OpenTarget());
  }

  List<_ItemAction> _actionsFor(FbItem item) => [
    _ItemAction('Open', item.isDir ? Icons.folder_open : Icons.open_in_new, () => _openItem(item)),
    if (canPreviewItem(item))
      _ItemAction('Open with another app', Icons.launch, () => _openExternally(item)),
    if (_searchMode)
      _ItemAction('Show in folder', Icons.drive_folder_upload_outlined, () => _browseTo(fbPath.dirname(item.path))),
    _ItemAction(item.isDir ? 'Download as ZIP' : 'Download', Icons.download, () => _download([item])),
    if (PlatformInfo.isMobile && !TvMode.of(context)) _ItemAction('Send file', Icons.send_outlined, () => _share([item])),
    if (_session?.canShare ?? false)
      _ItemAction('Share by link', Icons.share_outlined, () => _shareByLink(item.path, item.isDir)),
    _ItemAction('Rename', Icons.drive_file_rename_outline, () => _rename(item)),
    if (!item.isDir && _hasVersions(item.path)) ...[
      _ItemAction('Replace with a new version…', Icons.upload_file, () => _replace(item)),
      _ItemAction('Versions', Icons.history, () => _versions(item)),
    ],
    _ItemAction('Copy to…', Icons.copy_all, () => _copyOrMove([item], move: false)),
    _ItemAction('Move to…', Icons.drive_file_move_outline, () => _copyOrMove([item], move: true)),
    _ItemAction('Delete', Icons.delete_outline, () => _delete([item])),
    _ItemAction('Details', Icons.info_outline, () => _details(item)),
  ];

  /// Actions on the whole selection.
  List<_ItemAction> _bulkActions() {
    final items = _selected.toList;
    return [
      _ItemAction('Download', Icons.download, () => _download(items)),
      if (PlatformInfo.isMobile && !TvMode.of(context)) _ItemAction('Send file', Icons.send_outlined, () => _share(items)),
      _ItemAction('Copy to…', Icons.copy_all, () => _copyOrMove(items, move: false)),
      _ItemAction('Move to…', Icons.drive_file_move_outline, () => _copyOrMove(items, move: true)),
      _ItemAction('Delete', Icons.delete_outline, () => _delete(items)),
    ];
  }

  List<PopupMenuEntry<_ItemAction>> _entries(List<_ItemAction> actions) => [
    for (final a in actions)
      PopupMenuItem(
        value: a,
        child: MenuRow(icon: a.icon, label: a.label),
      ),
  ];

  Widget _menu(FbItem item) => PopupMenuButton<_ItemAction>(
    tooltip: 'Actions',
    onSelected: (a) => a.run(),
    itemBuilder: (_) => _entries(_actionsFor(item)),
  );

  /// Right-click: the selection when the item is part of it, else the item.
  Future<void> _showContextMenu(FbItem item, Offset position) async {
    final bulk = _selected.contains(item) && _selected.length > 1;
    if (!bulk && _selecting) setState(() => _selected.only(item));
    final overlay = Overlay.of(context).context.findRenderObject()! as RenderBox;
    final chosen = await showMenu<_ItemAction>(
      context: context,
      position: RelativeRect.fromRect(position & const Size(1, 1), Offset.zero & overlay.size),
      items: _entries(bulk ? _bulkActions() : _actionsFor(item)),
    );
    chosen?.run();
  }

  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent) return KeyEventResult.ignored;
    final keys = HardwareKeyboard.instance;
    final key = event.logicalKey;
    final command = keys.isControlPressed || keys.isMetaPressed;
    final single = _selected.length == 1 ? _selected.toList.single : null;
    // macOS deletes with Cmd+Backspace, as the Finder does.
    final delete =
        key == LogicalKeyboardKey.delete ||
        (defaultTargetPlatform == TargetPlatform.macOS &&
            keys.isMetaPressed &&
            key == LogicalKeyboardKey.backspace);
    if (command && key == LogicalKeyboardKey.keyA) {
      _selectAll();
    } else if (delete && _selected.isNotEmpty) {
      unawaited(_delete(_selected.toList));
    } else if (command || keys.isAltPressed) {
      return KeyEventResult.ignored;
    } else if (key == LogicalKeyboardKey.f2 && single != null) {
      unawaited(_rename(single));
    } else if ((key == LogicalKeyboardKey.enter || key == LogicalKeyboardKey.numpadEnter) && single != null) {
      setState(_endSelection);
      _openItem(single);
    } else if (key == LogicalKeyboardKey.backspace && !_searchMode && _canGoUp) {
      _up();
    } else if (key == LogicalKeyboardKey.escape && _selecting) {
      setState(_endSelection);
    } else {
      return KeyEventResult.ignored;
    }
    return KeyEventResult.handled;
  }

  void _shareByLink(String path, bool isDir) {
    final session = _session;
    if (session == null || !session.canShare) return;
    final problem = shareProblem(session, path);
    if (problem != null) {
      showSnack(context, problem);
      return;
    }
    unawaited(showShareDialog(context, path: path, isDir: isDir));
  }

  /// The toolbar shares the selected item, else the folder shown.
  void _shareFromToolbar() {
    final items = _selected.toList;
    if (items.length > 1) {
      showSnack(context, 'Select one item to share it by link.');
    } else if (items.length == 1) {
      _shareByLink(items.single.path, items.single.isDir);
    } else if (_path != null) {
      _shareByLink(_path!, true);
    }
  }

  static const _linksUnchecked =
      'Shared links could not be checked: see "My shared links".';

  /// Removes the links to what is no longer at [paths]. False when it could
  /// not be done.
  Future<bool> _dropShares(List<String> paths) async {
    final fb = _fb;
    if (fb == null || paths.isEmpty) return true;
    try {
      final removed = await revokeSharesUnder(fb, paths);
      if (removed > 0) {
        _log(LogLevel.info, 'Removed $removed shared link(s) of moved items');
      }
      return true;
    } catch (e) {
      _log(LogLevel.error, 'Shared links not checked: ${describeError(e)}');
      return false;
    }
  }

  static String _describe(List<FbItem> items) => items.length == 1
      ? '"${items.first.name}"'
      : '${items.length} items (${items.take(3).map((e) => e.name).join(', ')}${items.length > 3 ? ', …' : ''})';

  /// Only the files of your own folder have a history (private to you).
  bool _hasVersions(String path) {
    final home = ref.read(sessionProvider).session?.home;
    return home != null &&
        fbPath.isWithin(home, path) &&
        !FamilyLayout.isAppPath(path);
  }

  /// Picks a file and puts it in place of [item]; the old content is kept as a
  /// version (only for what is replaced from the app).
  Future<void> _replace(FbItem item) async {
    final files = await FilePicker.pickFiles(
      dialogTitle: 'Replace ${item.name}',
      type: FileType.any,
    );
    if (files.isEmpty || !mounted) return;
    final ok = await confirmDialog(
      context,
      title: 'Replace "${item.name}"?',
      message:
          'It will be replaced by "${files.first.name}" (the name stays '
          '"${item.name}"). The current content is kept as a version.',
      confirmLabel: 'Replace',
      icon: Icons.upload_file,
    );
    if (!ok || !mounted) return;
    ref.read(transfersProvider.notifier).replaceFile(files.first, item);
  }

  Future<void> _versions(FbItem item) async {
    if (await showVersions(context, item) && mounted) await _refresh();
  }

  Future<void> _rename(FbItem item) async {
    final name = await promptText(
      context,
      title: 'Rename',
      label: 'New name',
      initial: item.name,
      confirmLabel: 'Rename',
      validator: validateFileName,
    );
    if (name == null || name.trim() == item.name || !mounted) return;
    final ok = await runWithProgress<bool>(context, 'Renaming…', () async {
      await _fb!.rename(item.path, name.trim());
      return true;
    }, errorTitle: 'Rename failed');
    if (ok == true) {
      _log(LogLevel.info, 'Renamed ${item.path} to ${name.trim()}');
      final checked = await _dropShares([item.path]);
      await _refresh();
      if (!checked && mounted) showSnack(context, _linksUnchecked);
    }
  }

  Future<void> _copyOrMove(List<FbItem> items, {required bool move}) async {
    final verb = move ? 'Move' : 'Copy';
    final destination = await CloudFolderPicker.pick(
      context,
      title: '$verb ${items.length == 1 ? '"${items.first.name}"' : '${items.length} items'} to…',
      initialPath: _path ?? '/',
      confirmLabel: '$verb here',
    );
    if (destination == null || !mounted) return;
    await _transfer(items, destination, move: move);
  }

  /// Copies or moves [items] into the cloud folder [destination].
  Future<void> _transfer(
    List<FbItem> items,
    String destination, {
    required bool move,
  }) async {
    final verb = move ? 'Move' : 'Copy';
    for (final e in items) {
      if (e.isDir && (destination == e.path || destination.startsWith('${e.path}/'))) {
        await showErrorDialog(
          context,
          UnsupportedError('A folder cannot be ${move ? 'moved' : 'copied'} into itself.'),
        );
        return;
      }
    }
    final todo = move
        ? items.where((e) => fbPath.dirname(e.path) != destination).toList()
        : items;
    if (todo.isEmpty) return;
    final moved = <String>[];
    final ok = await runWithProgress<bool>(
      context,
      '${move ? 'Moving' : 'Copying'} on the NAS…',
      () async {
        final fb = _fb!;
        await ref
            .read(quotaGuardProvider)!
            .checkTransfer(todo, destination, move: move);
        for (final e in todo) {
          if (move) {
            await fb.move(e.path, destination);
            moved.add(e.path);
          } else {
            await fb.copy(e.path, destination);
          }
        }
        return true;
      },
      errorTitle: '$verb failed',
    );
    // Also after a failure halfway.
    final checked = await _dropShares(moved);
    if (!mounted) return;
    if (ok == true) {
      _log(LogLevel.info, '${move ? 'Moved' : 'Copied'} ${_describe(todo)} to $destination');
      setState(_endSelection);
      await _refresh();
      if (mounted) {
        showSnack(
          context,
          checked ? '${move ? 'Moved' : 'Copied'} to $destination' : _linksUnchecked,
        );
      }
    } else {
      await _refresh();
      if (!checked && mounted) showSnack(context, _linksUnchecked);
    }
  }

  Future<void> _delete(List<FbItem> items) async {
    final names = items.take(6).map((e) => '• ${e.name}${e.isDir ? '/' : ''}').join('\n');
    final more = items.length > 6 ? '\n… and ${items.length - 6} more' : '';
    final ok = await confirmDialog(
      context,
      title: 'Move to the trash?',
      message: '$names$more\n\nYou can restore from the trash for 30 days.',
      confirmLabel: 'Move to trash',
      icon: Icons.delete_outline,
    );
    if (!ok || !mounted) return;
    final trash = ref.read(trashServiceProvider);
    if (trash == null) return;
    final moved = <TrashEntry>[];
    final trashed = <String>[];
    final done = await runWithProgress<bool>(context, 'Moving to the trash…', () async {
      for (final e in items) {
        moved.add(await trash.moveToTrash(e));
        trashed.add(e.path);
      }
      return true;
    }, errorTitle: 'Could not move to the trash');
    if (done == true) {
      _log(LogLevel.info, 'Moved ${_describe(items)} to the trash');
      setState(_endSelection);
    } else {
      _log(LogLevel.error, 'Moving ${_describe(items)} to the trash failed');
    }
    final checked = await _dropShares(trashed);
    await _refresh();
    if (!mounted || moved.isEmpty) return;
    showSnack(
      context,
      '${moved.length} item${moved.length == 1 ? '' : 's'} moved to the trash'
      '${checked ? '' : '. $_linksUnchecked'}',
      action: SnackBarAction(
        label: 'Undo',
        onPressed: () async {
          try {
            for (final entry in moved) {
              await trash.restore(entry);
            }
          } catch (e) {
            if (mounted) await showErrorDialog(context, e);
          }
          if (mounted) await _refresh();
        },
      ),
    );
  }

  Future<void> _details(FbItem item) async {
    var info = item;
    if (item.modified == null && !item.isDir) {
      try {
        info = await _fb!.stat(item.path);
      } catch (_) {}
    }
    if (!mounted) return;
    Widget kv(String k, String v) => Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(k, style: Theme.of(context).textTheme.labelSmall),
          SelectableText(v),
        ],
      ),
    );
    await showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        icon: Icon(iconForItem(info), size: 32),
        title: Text(info.name, overflow: TextOverflow.ellipsis),
        content: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 480),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              kv('Path', info.path),
              kv('Type', info.isDir ? 'Folder' : (info.type.isEmpty ? 'File' : 'File (${info.type})')),
              if (!info.isDir && info.size != null)
                kv('Size', '${formatBytes(info.size)} (${info.size} bytes)'),
              if (info.modified != null) kv('Modified', formatDateTime(info.modified!)),
              if (!info.isDir)
                kv(
                  'Parity',
                  protectionOf(info, ref.read(lastParityProvider).value).label,
                ),
            ],
          ),
        ),
        actions: [
          if (!info.isDir)
            TextButton.icon(
              onPressed: () {
                Navigator.pop(context);
                _openItem(info);
              },
              icon: const Icon(Icons.open_in_new),
              label: const Text('Open'),
            ),
          TextButton.icon(
            onPressed: () {
              Navigator.pop(context);
              unawaited(_download([info]));
            },
            icon: const Icon(Icons.download),
            label: const Text('Download'),
          ),
          TextButton(
            onPressed: () {
              Clipboard.setData(ClipboardData(text: info.path));
              showSnack(context, 'Path copied');
            },
            child: const Text('Copy path'),
          ),
          FilledButton(onPressed: () => Navigator.pop(context), child: const Text('Close')),
        ],
      ),
    );
  }

  Future<void> _gallery() async {
    final path = _path;
    if (path == null) return;
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => MediaTimelinePage(
          folder: path,
          onDownload: (i) => _download([i]),
        ),
      ),
    );
    if (mounted) await _refresh();
  }

  Future<void> _quickSort() async {
    final path = _path;
    if (path == null) return;
    final media = await runWithProgress<List<FbItem>>(
      context,
      'Finding photos and videos…',
      () => loadMedia(ref, path),
    );
    if (media == null || !mounted) return;
    await QuickSortPage.open(context, media);
    if (mounted) await _refresh();
  }

  // --- Transfers ---------------------------------------------------------------------

  Future<DownloadTarget?> _downloadTarget() async {
    if (!PlatformInfo.isDesktop) return const SaveDialogTarget();
    final s = ref.read(settingsProvider);
    if (!s.askDownloadLocation) {
      if (s.downloadDirectory.trim().isNotEmpty) return FolderTarget(s.downloadDirectory.trim());
      final downloads = await getDownloadsDirectory();
      if (downloads != null) return FolderTarget(downloads.path);
    }
    final uri = await FilePicker.pickDirectory(dialogTitle: 'Download to…');
    if (uri == null || uri.scheme != 'file') return null;
    return FolderTarget(uri.toFilePath());
  }

  Future<void> _download(List<FbItem> items) async {
    final target = await _downloadTarget();
    if (target == null || !mounted) return;
    ref.read(transfersProvider.notifier).download(items, target);
    setState(_endSelection);
  }

  void _share(List<FbItem> items) {
    ref.read(transfersProvider.notifier).download(items, const ShareTarget());
    setState(_endSelection);
  }

  /// Files dropped from the system file manager.
  void _dropFiles(List<String> paths) {
    final folder = _path;
    if (folder == null || paths.isEmpty) return;
    unawaited(ref.read(transfersProvider.notifier).uploadPaths(paths, folder));
  }

  Future<void> _upload(FileType type) async {
    final path = _path;
    if (path == null) return;
    final files = await FilePicker.pickFiles(
      dialogTitle: 'Upload to ${path == '/' ? 'Cloud' : path}',
      type: type,
    );
    if (files.isEmpty || !mounted) return;
    ref.read(transfersProvider.notifier).uploadFiles(files, path);
  }

  Future<void> _uploadFolder() async {
    final path = _path;
    if (path == null) return;
    final uri = await FilePicker.pickDirectory(dialogTitle: 'Upload a folder to $path');
    if (uri == null || !mounted) return;
    if (uri.scheme != 'file') {
      showSnack(context, 'Folder upload is available on desktop. Select files instead.');
      return;
    }
    ref.read(transfersProvider.notifier).uploadLocalFolder(uri.toFilePath(), path);
  }

  Future<void> _newFolder() async {
    final path = _path;
    if (path == null) return;
    final taken = (_items ?? const <FbItem>[]).map((i) => i.name).toSet();
    final name = await promptText(
      context,
      title: 'New folder',
      label: 'Name',
      confirmLabel: 'Create',
      validator: (v) =>
          validateFileName(v) ?? (taken.contains(v.trim()) ? 'This name is already used here' : null),
    );
    if (name == null || !mounted) return;
    final target = fbPath.join(path, name.trim());
    final ok = await runWithProgress<bool>(context, 'Creating folder…', () async {
      await _fb!.createFolder(target);
      return true;
    }, errorTitle: 'Could not create the folder');
    if (ok == true) {
      _log(LogLevel.info, 'Created folder $target');
      if (_searchMode) {
        _browseTo(target);
      } else {
        await _refresh();
      }
    }
  }

  void _showAddMenu() {
    final mobile = !PlatformInfo.isDesktop;
    final destination = _path == '/' ? 'Cloud root' : _path ?? '/';
    unawaited(
      showModalBottomSheet<void>(
        context: context,
        constraints: const BoxConstraints(maxWidth: 560),
        builder: (sheet) {
          void run(Future<void> Function() action) {
            Navigator.pop(sheet);
            unawaited(action());
          }

          return SafeArea(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                ListTile(
                  dense: true,
                  title: Text('Upload to $destination', style: const TextStyle(fontWeight: FontWeight.w700)),
                ),
                if (mobile)
                  ListTile(
                    leading: const Icon(Icons.add_photo_alternate_outlined),
                    title: const Text('Upload photos & videos'),
                    subtitle: const Text('From the gallery, original quality'),
                    onTap: () => run(() => _upload(FileType.media)),
                  ),
                ListTile(
                  leading: const Icon(Icons.upload_file),
                  title: const Text('Upload files'),
                  subtitle: const Text('From this device'),
                  onTap: () => run(() => _upload(FileType.any)),
                ),
                if (!mobile)
                  ListTile(
                    leading: const Icon(Icons.drive_folder_upload),
                    title: const Text('Upload a folder'),
                    subtitle: const Text('With all its sub-folders'),
                    onTap: () => run(_uploadFolder),
                  ),
                // Everything happens on the NAS over SSH.
                if (ref.read(isAdminProvider))
                  ListTile(
                    leading: const Icon(Icons.usb),
                    title: const Text(
                      'Import from a USB drive plugged into the server',
                    ),
                    onTap: () => run(_importFromUsb),
                  ),
                const SizedBox(height: 8),
              ],
            ),
          );
        },
      ),
    );
  }

  Future<void> _importFromUsb() async {
    final folder = _path;
    if (folder == null) return;
    await importFromUsb(context, destination: folder);
    if (mounted) await _refresh();
  }

  Future<void> _showUsage() async {
    final fb = _fb;
    if (fb == null) return;
    final session = _session;
    if (session == null) return;
    final result = await runWithProgress<({FbUsage disk, int? mine, int? quota})>(
      context,
      'Reading disk usage…',
      () async {
        final disk = await fb.usage(session.home);
        if (!session.hasFamilyHome) return (disk: disk, mine: null, quota: null);
        return (
          disk: disk,
          mine: totalSize(await fb.listRecursive(session.home)),
          quota: (await MemberFile.read(fb, session.home)).quota,
        );
      },
      errorTitle: 'Disk usage unavailable',
    );
    if (result == null || !mounted) return;
    final usage = result.disk;
    final mine = result.mine;
    final quota = result.quota;
    await showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        icon: const Icon(Icons.storage_outlined),
        title: const Text('Storage'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (mine != null) ...[
              Text(
                'Your files: ${formatBytes(mine)}'
                '${quota == null ? ' (no quota)' : ' of ${formatBytes(quota)}'}',
              ),
              if (quota != null) ...[
                const SizedBox(height: 8),
                UsageBar(value: (mine / quota).clamp(0.0, 1.0), height: 10),
              ],
              const SizedBox(height: 16),
            ],
            if (usage.total <= 0)
              const Text('FileBrowser did not report the disk usage.')
            else ...[
              UsageBar(value: usage.fraction ?? 0, height: 10),
              const SizedBox(height: 8),
              Text(
                'Server storage: ${formatBytes(usage.used)} used of '
                '${formatBytes(usage.total)} '
                '(${formatBytes(usage.total - usage.used)} free)',
              ),
            ],
          ],
        ),
        actions: [
          FilledButton(onPressed: () => Navigator.pop(context), child: const Text('Close')),
        ],
      ),
    );
  }

  // --- Build --------------------------------------------------------------------------

  PreferredSizeWidget _appBar(BuildContext context, {required bool configured}) {
    final narrow = MediaQuery.sizeOf(context).width < Breakpoints.rail;
    final tabBar = TabBar(
      controller: _tabs,
      isScrollable: narrow,
      tabAlignment: narrow ? TabAlignment.start : null,
      tabs: [
        for (final c in FbCategory.values)
          Tab(
            height: 44,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(switch (c) {
                  FbCategory.all => Icons.folder_outlined,
                  FbCategory.photos => Icons.photo_outlined,
                  FbCategory.videos => Icons.movie_outlined,
                  FbCategory.documents => Icons.description_outlined,
                }, size: 18),
                const SizedBox(width: 8),
                Text(c.label),
              ],
            ),
          ),
      ],
    );

    if (_selecting) {
      final items = _selected.toList;
      final single = items.length == 1 ? items.single : null;
      Widget button(String tooltip, IconData icon, VoidCallback run) =>
          IconButton(
            tooltip: tooltip,
            icon: Icon(icon),
            // Nothing to act on yet.
            onPressed:
                items.isEmpty && icon != Icons.close && icon != Icons.select_all
                ? null
                : run,
          );
      return AppBar(
        leading: button('Clear selection', Icons.close, () => setState(_endSelection)),
        title: Text('${_selected.length} selected'),
        actions: [
          button('Select all', Icons.select_all, _selectAll),
          button('Download', Icons.download, () => _download(items)),
          if (!narrow) ...[
            if (PlatformInfo.isMobile && !TvMode.of(context)) button('Send file', Icons.send_outlined, () => _share(items)),
            button('Copy to…', Icons.copy_all, () => _copyOrMove(items, move: false)),
            button('Move to…', Icons.drive_file_move_outline, () => _copyOrMove(items, move: true)),
          ],
          button('Delete', Icons.delete_outline, () => _delete(items)),
          PopupMenuButton<_ItemAction>(
            tooltip: 'More actions',
            enabled: items.isNotEmpty,
            onSelected: (a) => a.run(),
            itemBuilder: (_) => _entries(
              single != null
                  ? _actionsFor(single)
                  : _bulkActions(),
            ),
          ),
          const SizedBox(width: 8),
        ],
        bottom: configured ? tabBar : null,
      );
    }

    final menu = ShellMenu.button(context);
    return AppBar(
      leading: menu,
      titleSpacing: menu != null ? 0 : (narrow ? 12 : 24),
      title: narrow ? const BrandTitle(subtitle: 'Cloud') : const Text('Cloud'),
      bottom: configured ? tabBar : null,
    );
  }

  @override
  Widget build(BuildContext context) {
    // Server or account changed in Settings: start over.
    ref.listen(cloudBackendProvider, (previous, next) {
      if (!identical(previous, next)) unawaited(_init());
    });
    ref.listen(sessionProvider.select((s) => s.session?.home), (previous, next) {
      if (next != null && previous != next) unawaited(_init());
    });
    ref.listen(transfersProvider, (previous, next) {
      final path = _path;
      if (path == null || _searchMode) return;
      final before = {for (final t in previous ?? const <TransferTask>[]) t.id: t.status};
      final finishedHere = next.any(
        (t) =>
            t.direction == TransferDirection.upload &&
            t.status == TransferStatus.done &&
            before[t.id] != TransferStatus.done &&
            t.destination != null &&
            fbPath.dirname(t.destination!) == path,
      );
      if (finishedHere) unawaited(_refresh());
    });
    ref.listen(wakeServiceProvider, (_, _) => _checkSync());
    ref.listen(expressSyncProvider, (previous, next) {
      if (!(previous?.running ?? false) || next.running) return;
      switch (next.status?.state) {
        case SyncState.done:
          showSnack(context, 'Sync finished.');
        case SyncState.failed:
          unawaited(
            showExpressSyncFailure(
              context,
              ref,
              next.status!,
              admin: ref.read(isAdminProvider),
            ),
          );
        case SyncState.idle || SyncState.running || null:
          break;
      }
    });
    // Tell where a download went.
    ref.listen(transfersProvider, (previous, next) {
      final before = {for (final t in previous ?? const <TransferTask>[]) t.id: t.status};
      for (final t in next) {
        final where = t.destination;
        if (t.direction == TransferDirection.download &&
            t.status == TransferStatus.done &&
            before[t.id] != TransferStatus.done &&
            where != null &&
            where != 'opened' &&
            where != 'shared') {
          showSnack(context, 'Saved: $where');
        }
      }
    });

    final setup = ref.watch(cloudSetupProvider);
    final configured = setup == CloudSetupState.ready;
    // Kept alive in the shell's IndexedStack: only intercept "back" while
    // this tab is the visible one.
    final active = ActiveTabScope.isActive(context);
    final canPop = !active || (!_canGoUp && !_selecting && !_searchMode);

    return PopScope(
      canPop: canPop,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
        if (_selecting) {
          setState(_endSelection);
        } else if (_searchMode) {
          _browseTo(_path ?? '/');
        } else {
          _up();
        }
      },
      child: Scaffold(
        appBar: _appBar(context, configured: configured),
        bottomNavigationBar: configured ? const TransferBar() : null,
        body: SafeArea(
          top: false,
          child: configured
              ? _dropZone(context, active: active, child: _body(context))
              : _notConfigured(context),
        ),
      ),
    );
  }

  /// Desktop: files dragged from the system upload into the folder shown.
  Widget _dropZone(
    BuildContext context, {
    required bool active,
    required Widget child,
  }) {
    if (!PlatformInfo.isDesktop) return child;
    // Never while hidden behind another tab, another page or the App Lock.
    final enabled =
        active &&
        TickerMode.valuesOf(context).enabled &&
        (ModalRoute.of(context)?.isCurrent ?? true) &&
        _path != null &&
        _error == null &&
        !_searchMode;
    final scheme = Theme.of(context).colorScheme;
    return DropTarget(
      enable: enabled,
      onDragEntered: (_) => setState(() => _dropping = true),
      onDragExited: (_) => setState(() => _dropping = false),
      onDragDone: (d) => _dropFiles([for (final f in d.files) f.path]),
      child: Stack(
        children: [
          Positioned.fill(child: child),
          if (_dropping && enabled)
            Positioned.fill(
              child: IgnorePointer(
                child: ColoredBox(
                  color: scheme.surface.withValues(alpha: 0.9),
                  child: Center(
                    child: Text(
                      'Drop to upload into ${_path == '/' ? 'Cloud' : _path}',
                      style: Theme.of(context).textTheme.titleLarge,
                      textAlign: TextAlign.center,
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _notConfigured(BuildContext context) {
    final url = ref.watch(fileBrowserUrlProvider);
    return EmptyState(
      icon: Icons.cloud_off_outlined,
      title: url.isEmpty ? 'Connect your FileBrowser server' : 'FileBrowser account missing',
      message:
          'The Cloud tab shows the files of the FileBrowser instance running on '
          'your NAS (Docker), through Tailscale. Enter its URL and an account in '
          'Settings.',
      action: FilledButton.icon(
        onPressed: () => FileBrowserSettingsPage.open(context),
        icon: const Icon(Icons.settings_outlined),
        label: const Text('Set up FileBrowser'),
      ),
    );
  }

  Widget _body(BuildContext context) {
    final theme = Theme.of(context);
    final session = ref.watch(sessionProvider.select((s) => s.session));
    return Column(
      children: [
        _toolbar(context),
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 4, 12, 4),
          child: TextField(
            controller: _searchCtl,
            focusNode: _searchFocus,
            onChanged: _onSearchChanged,
            onSubmitted: (_) {
              _debounce?.cancel();
              if (_searchMode) unawaited(_runSearch());
            },
            textInputAction: TextInputAction.search,
            autocorrect: false,
            decoration: InputDecoration(
              isDense: true,
              hintText: _category == FbCategory.all
                  ? 'Search files and folders'
                  : 'Search in ${_category.label.toLowerCase()}',
              prefixIcon: const Icon(Icons.search),
              suffixIcon: _searchCtl.text.isEmpty
                  ? null
                  : IconButton(
                      tooltip: 'Clear',
                      icon: const Icon(Icons.close),
                      onPressed: () {
                        _searchCtl.clear();
                        _onSearchChanged('');
                      },
                    ),
            ),
          ),
        ),
        if (session != null && _path != null)
          CloudViewChips(session: session, root: _root, onSelected: _browseTo),
        if (session != null && _path != null && !_searchMode)
          Row(
            children: [
              if (_canGoUp)
                FolderDropTarget(
                  folder: fbPath.dirname(_path!),
                  onDrop: (items, folder) => _transfer(items, folder, move: true),
                  child: IconButton(
                    tooltip: 'Up one level',
                    icon: const Icon(Icons.arrow_upward),
                    onPressed: _up,
                  ),
                )
              else
                const IconButton(
                  tooltip: 'Up one level',
                  icon: Icon(Icons.arrow_upward),
                  onPressed: null,
                ),
              Expanded(
                child: CloudBreadcrumbs(session: session, path: _path!, onTap: _open),
              ),
            ],
          ),
        if (_searchMode)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 8, 4),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    _searchRunning
                        ? 'Searching ${_scopeLabel()}… ${_results.length} found'
                        : '${_results.length}${_searchTruncated ? '+' : ''} result${_results.length == 1 ? '' : 's'} ${_scopeLabel()}',
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodySmall,
                  ),
                ),
                if ((_path ?? _root) != _root)
                  FilterChip(
                    label: const Text('Everywhere'),
                    selected: _everywhere,
                    onSelected: (v) {
                      setState(() => _everywhere = v);
                      unawaited(_runSearch());
                    },
                  ),
              ],
            ),
          ),
        if (_loading || _searchRunning) const LinearProgressIndicator(minHeight: 2) else const Divider(height: 2),
        Expanded(
          // The keyboard shortcuts belong to the file list, not to the search
          // field, and only while this tab is on screen.
          child: ExcludeFocus(
            excluding: !ActiveTabScope.isActive(context),
            child: Focus(
              focusNode: _listFocus,
              autofocus: PlatformInfo.isDesktop,
              onKeyEvent: _onKey,
              child: Listener(
                onPointerDown: (_) {
                  if (PlatformInfo.isDesktop) _listFocus.requestFocus();
                },
                child: _content(context),
              ),
            ),
          ),
        ),
        if (!ref.watch(isAdminProvider)) const _ShutdownNotice(),
      ],
    );
  }

  /// The sort choices, in a menu under [anchor].
  Future<void> _showSortMenu(BuildContext anchor) async {
    final sort = ref.read(settingsProvider).cloudSort;
    final ascending = ref.read(settingsProvider).cloudSortAscending;
    final box = anchor.findRenderObject()! as RenderBox;
    final overlay =
        Overlay.of(anchor).context.findRenderObject()! as RenderBox;
    final at = box.localToGlobal(
      Offset(0, box.size.height),
      ancestor: overlay,
    );
    final chosen = await showMenu<CloudSort>(
      context: anchor,
      position: RelativeRect.fromLTRB(
        at.dx,
        at.dy,
        overlay.size.width - at.dx,
        0,
      ),
      items: [
        for (final v in CloudSort.values)
          checkedMenuItem(
            value: v,
            checked: v.name == sort,
            label: v.name == sort
                  ? '${v.label} (${ascending ? 'ascending' : 'descending'})'
                  : v.label,
          ),
      ],
    );
    if (chosen == null) return;
    // Choosing the current column again reverses the order.
    await ref
        .read(settingsProvider.notifier)
        .change(
          (s) => s.copyWith(
            cloudSort: chosen.name,
            cloudSortAscending: chosen.name == sort ? !ascending : true,
          ),
        );
  }

  Future<void> _expressSync() async {
    final sync = ref.read(expressSyncProvider);
    if (sync.running) {
      final started = sync.status?.started;
      showSnack(
        context,
        started == null
            ? 'A sync is running.'
            : 'A sync is running since ${formatDateTime(started)}.',
      );
      return;
    }
    final ok = await confirmDialog(
      context,
      title: 'Start Express Sync?',
      message:
          'The server updates its parity now. A file deleted since the last '
          'sync can no longer be rebuilt from parity afterwards.',
      confirmLabel: 'Start sync',
      icon: Icons.bolt,
    );
    if (!ok || !mounted) return;
    try {
      final result = await ref.read(expressSyncProvider.notifier).start();
      if (result == null || !mounted) return;
      showSnack(
        context,
        result.message,
        action: result == SyncStart.nasOff
            ? SnackBarAction(
                label: 'Wake',
                onPressed: () => unawaited(wakeServerFlow(context, ref)),
              )
            : null,
      );
    } on SyncNotConfigured {
      if (mounted) {
        await showSyncNotConfigured(context, admin: ref.read(isAdminProvider));
      }
    } catch (e) {
      if (mounted) await showErrorDialog(context, e, title: 'Express Sync');
    }
  }

  /// Upload, New folder, Share, Select, Sort, view, Refresh, Express Sync and
  /// Transfers, most used first; the rest in ⋮.
  Widget _toolbar(BuildContext context) {
    final grid = ref.watch(settingsProvider.select((s) => s.cloudGridView));
    final showHidden = ref.watch(
      settingsProvider.select((s) => s.showHiddenFiles),
    );
    final sync = ref.watch(expressSyncProvider);
    final wake = ref.watch(wakeServiceProvider);
    final transfers = ref.watch(
      transfersProvider.select((l) => l.where((t) => t.isActive).length),
    );
    final scheme = Theme.of(context).colorScheme;
    // Without the right the server refuses to make, list or revoke links.
    final canShare = ref.watch(
      sessionProvider.select((s) => s.session?.canShare ?? false),
    );
    final here = _path != null && _error == null;
    void Function(BuildContext)? when(bool enabled, VoidCallback run) =>
        enabled ? (_) => run() : null;

    return CloudToolbar(
      tools: [
        CloudTool(
          label: 'Upload',
          icon: const Icon(Icons.upload),
          run: when(here, _showAddMenu),
        ),
        CloudTool(
          label: 'New folder',
          icon: const Icon(Icons.create_new_folder_outlined),
          run: when(here, () => unawaited(_newFolder())),
        ),
        if (canShare)
          CloudTool(
            label: 'Share',
            icon: const Icon(Icons.share_outlined),
            run: when(here, _shareFromToolbar),
          ),
        CloudTool(
          label: 'Select',
          icon: const Icon(Icons.checklist),
          selected: _selecting,
          run: when(
            here,
            () => setState(
              () => _selecting ? _endSelection() : _selectMode = true,
            ),
          ),
        ),
        CloudTool(
          label: 'Sort',
          icon: const Icon(Icons.sort),
          run: (anchor) => unawaited(_showSortMenu(anchor)),
        ),
        CloudTool(
          label: grid ? 'List view' : 'Grid view',
          icon: Icon(
            grid ? Icons.view_list_outlined : Icons.grid_view_outlined,
          ),
          run: (_) => ref
              .read(settingsProvider.notifier)
              .change((s) => s.copyWith(cloudGridView: !grid)),
        ),
        CloudTool(
          label: 'Refresh',
          icon: const Icon(Icons.refresh),
          run: when(!_loading, () => unawaited(_refresh())),
        ),
        CloudTool(
          label: 'Express Sync',
          tooltip: wake == null
              ? 'Express Sync: set up the wake service in Settings'
              : sync.running
              ? 'Express Sync: running'
              : 'Express Sync',
          badge: sync.running,
          icon: sync.requesting || sync.running
              ? Stack(
                  alignment: Alignment.center,
                  children: [
                    const SizedBox.square(
                      dimension: 24,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    ),
                    Icon(Icons.bolt, size: 14, color: scheme.onSurface),
                  ],
                )
              : const Icon(Icons.bolt),
          run: when(
            wake != null && !sync.requesting,
            () => unawaited(_expressSync()),
          ),
        ),
        CloudTool(
          label: 'Transfers',
          badge: transfers > 0,
          icon: Badge(
            isLabelVisible: transfers > 0,
            label: Text('$transfers'),
            backgroundColor: scheme.onSurface,
            textColor: scheme.surface,
            child: const Icon(Icons.swap_vert),
          ),
          run: (_) => unawaited(showTransfersSheet(context)),
        ),
      ],
      more: [
        CloudTool(
          label: 'Trash',
          icon: const Icon(Icons.delete_outline),
          run: (_) async {
            await TrashPage.open(context);
            if (mounted) await _refresh();
          },
        ),
        if (canShare)
          CloudTool(
            label: 'My shared links',
            icon: const Icon(Icons.link),
            run: (_) => unawaited(SharesPage.open(context)),
          ),
        CloudTool(
          label: 'Gallery by date',
          icon: const Icon(Icons.photo_library_outlined),
          run: (_) => unawaited(_gallery()),
        ),
        CloudTool(
          label: 'Start folder',
          icon: const Icon(Icons.home_outlined),
          run: (_) {
            final session = _session;
            if (session != null) _browseTo(_startFolder(session));
          },
        ),
        CloudTool(
          label: 'Show hidden files',
          icon: const Icon(Icons.visibility_outlined),
          selected: showHidden,
          run: (_) async {
            await ref
                .read(settingsProvider.notifier)
                .change((s) => s.copyWith(showHiddenFiles: !showHidden));
            await _refresh();
          },
        ),
        CloudTool(
          label: 'Quick sort',
          icon: const Icon(Icons.swipe_outlined),
          run: (_) => unawaited(_quickSort()),
        ),
        CloudTool(
          label: 'Storage usage',
          icon: const Icon(Icons.pie_chart_outline),
          run: (_) => unawaited(_showUsage()),
        ),
        CloudTool(
          label: 'Phone backup',
          icon: const Icon(Icons.backup_outlined),
          run: (_) => unawaited(BackupPage.open(context)),
        ),
      ],
    );
  }

  String _scopeLabel() {
    final scope = _scope;
    return scope == _root ? 'in this whole space' : 'in $scope and sub-folders';
  }

  Widget _content(BuildContext context) {
    ref.watch(settingsProvider.select((s) => s.showHiddenFiles));
    ref.watch(settingsProvider.select((s) => s.cloudSort));
    ref.watch(settingsProvider.select((s) => s.cloudSortAscending));
    final error = _error;
    if (error is CloudUnreachableException) {
      return Center(
        child: SingleChildScrollView(
          child: WakePanel(
            onReady: () {
              unawaited(ref.read(sessionProvider.notifier).refresh());
              unawaited(_refresh());
            },
          ),
        ),
      );
    }
    if (error != null) {
      final auth = error is CloudAuthException;
      return EmptyState(
        icon: auth ? Icons.lock_outline : Icons.cloud_off_outlined,
        title: auth
            ? 'Sign-in to FileBrowser failed'
            : 'Cannot open this folder',
        message: describeError(error),
        action: Wrap(
          spacing: 8,
          runSpacing: 8,
          alignment: WrapAlignment.center,
          children: [
            FilledButton.icon(
              onPressed: _refresh,
              icon: const Icon(Icons.refresh),
              label: const Text('Retry'),
            ),
            if (auth)
              OutlinedButton.icon(
                onPressed: () => FileBrowserSettingsPage.open(context),
                icon: const Icon(Icons.settings_outlined),
                label: const Text('Settings'),
              ),
            if (_canGoUp && !_searchMode)
              OutlinedButton(onPressed: _up, child: const Text('Go up')),
          ],
        ),
      );
    }
    if (!_searchMode && _items == null) return const Center(child: CircularProgressIndicator());
    final items = _visible;
    if (items.isEmpty) {
      return RefreshIndicator(
        onRefresh: _refresh,
        child: ListView(
          children: [
            const SizedBox(height: 80),
            if (_searchMode && _searchRunning)
              const SizedBox.shrink()
            else if (_searchMode)
              EmptyState(
                icon: Icons.search_off,
                title: 'Nothing found',
                message: _everywhere || (_path ?? _root) == _root
                    ? null
                    : 'Try "Everywhere" to search the whole Cloud.',
              )
            else
              const EmptyState(
                icon: Icons.folder_open,
                title: 'This folder is empty',
                message: 'Use Upload to add files or photos.',
              ),
          ],
        ),
      );
    }

    final grid = ref.watch(settingsProvider.select((s) => s.cloudGridView));
    final lastSync = ref.watch(lastParityProvider).value;

    // Desktop: items can be dragged onto a folder to move them there.
    Widget draggable(FbItem item, Widget tile) {
      if (!PlatformInfo.isDesktop) return tile;
      final dragged = _selected.contains(item) ? _selected.toList : [item];
      return DraggableItems(
        items: dragged,
        child: item.isDir
            ? FolderDropTarget(
                folder: item.path,
                onDrop: (items, folder) => _transfer(items, folder, move: true),
                child: tile,
              )
            : tile,
      );
    }

    if (grid) {
      return RefreshIndicator(
        onRefresh: _refresh,
        child: LayoutBuilder(
          builder: (context, constraints) {
            final extent = constraints.maxWidth < 500 ? 120.0 : 170.0;
            final columns = (constraints.maxWidth / extent).ceil().clamp(2, 12);
            final tile = constraints.maxWidth / columns;
            return GridView.builder(
              padding: const EdgeInsets.fromLTRB(8, 8, 8, 96),
              gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                crossAxisCount: columns,
                mainAxisSpacing: 6,
                crossAxisSpacing: 6,
                childAspectRatio: 0.86,
              ),
              itemCount: items.length,
              itemBuilder: (context, i) {
                final item = items[i];
                return KeyedSubtree(
                  key: ValueKey(item.path),
                  child: draggable(
                    item,
                    CloudGridTile(
                      item: item,
                      tileSize: tile,
                      protection: protectionOf(item, lastSync),
                      selected: _selected.contains(item),
                      selecting: _selecting,
                      onTap: () => _tap(item),
                      onLongPress: () => _toggle(item),
                      onSecondaryTap: (pos) => _showContextMenu(item, pos),
                      menu: _menu(item),
                      autofocus: i == 0,
                    ),
                  ),
                );
              },
            );
          },
        ),
      );
    }

    return RefreshIndicator(
      onRefresh: _refresh,
      child: ListView.builder(
        padding: const EdgeInsets.only(bottom: 96),
        itemCount: items.length,
        itemBuilder: (context, i) {
          final item = items[i];
          return KeyedSubtree(
            key: ValueKey(item.path),
            child: draggable(
              item,
              CloudListTile(
                item: item,
                selected: _selected.contains(item),
                selecting: _selecting,
                onTap: () => _tap(item),
                onLongPress: () => _toggle(item),
                onSecondaryTap: (pos) => _showContextMenu(item, pos),
                subtitleOverride: _searchMode ? fbPath.dirname(item.path) : null,
                protection: protectionOf(item, lastSync),
                menu: _menu(item),
                autofocus: i == 0,
              ),
            ),
          );
        },
      ),
    );
  }
}

/// Members are only told that the server turns off by itself.
class _ShutdownNotice extends ConsumerWidget {
  const _ShutdownNotice();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final minutes = ref.watch(autoShutdownNoticeProvider).value ?? 0;
    if (minutes <= 0) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 4),
      child: Text(
        'The server turns off automatically after $minutes minutes of '
        'inactivity.',
        textAlign: TextAlign.center,
        style: Theme.of(context).textTheme.bodySmall,
      ),
    );
  }
}
