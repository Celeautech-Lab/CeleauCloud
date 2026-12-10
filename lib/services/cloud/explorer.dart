/// Pure logic of the file explorer: sorting, multiple selection, archives.
library;

import 'cloud_backend.dart';

enum CloudSort {
  name('Name'),
  date('Date'),
  size('Size'),
  type('Type');

  const CloudSort(this.label);
  final String label;
}

/// Sorted copy of [items]. Folders always come first.
List<FbItem> sortItems(
  List<FbItem> items,
  CloudSort sort, {
  bool ascending = true,
}) {
  int byName(FbItem a, FbItem b) =>
      a.name.toLowerCase().compareTo(b.name.toLowerCase());
  int compare(FbItem a, FbItem b) => switch (sort) {
    CloudSort.name => byName(a, b),
    CloudSort.date => (a.modified?.millisecondsSinceEpoch ?? 0).compareTo(
      b.modified?.millisecondsSinceEpoch ?? 0,
    ),
    CloudSort.size => (a.size ?? 0).compareTo(b.size ?? 0),
    CloudSort.type => a.extension.compareTo(b.extension),
  };
  return [...items]..sort((a, b) {
    if (a.isDir != b.isDir) return a.isDir ? -1 : 1;
    final result = compare(a, b);
    if (result != 0) return ascending ? result : -result;
    return byName(a, b);
  });
}

/// Multiple selection as in desktop file managers.
class ItemSelection {
  final Set<FbItem> _items = {};

  /// Start of the next Shift+click range.
  FbItem? _anchor;

  Set<FbItem> get items => _items;
  List<FbItem> get toList => _items.toList();
  int get length => _items.length;
  bool get isEmpty => _items.isEmpty;
  bool get isNotEmpty => _items.isNotEmpty;
  bool contains(FbItem item) => _items.contains(item);

  /// Ctrl+click, or a tap in selection mode.
  void toggle(FbItem item) {
    if (!_items.remove(item)) _items.add(item);
    _anchor = item;
  }

  /// Shift+click: everything of [visible] between the anchor and [item].
  void range(List<FbItem> visible, FbItem item) {
    final anchor = _anchor;
    final from = anchor == null ? -1 : visible.indexOf(anchor);
    final to = visible.indexOf(item);
    if (from < 0 || to < 0) return toggle(item);
    _items
      ..clear()
      ..addAll(visible.sublist(from < to ? from : to, (from < to ? to : from) + 1));
  }

  void selectAll(List<FbItem> visible) => _items.addAll(visible);

  /// Selects [item] alone (right-click outside the selection).
  void only(FbItem item) {
    _items
      ..clear()
      ..add(item);
    _anchor = item;
  }

  void clear() {
    _items.clear();
    _anchor = null;
  }

  /// Forgets what is no longer listed.
  void retain(Iterable<FbItem> listed) {
    final keep = listed.toSet();
    _items.removeWhere((i) => !keep.contains(i));
    if (!keep.contains(_anchor)) _anchor = null;
  }
}

/// One download that must be an archive: a folder, or several items.
bool needsArchive(List<FbItem> items) =>
    items.length > 1 || (items.length == 1 && items.single.isDir);

/// The folder to ask the archive from (closest common parent) and the names
/// of [items] relative to it.
({String folder, List<String> names}) archiveRequest(List<FbItem> items) {
  var folder = fbPath.dirname(items.first.path);
  for (final item in items) {
    while (folder != '/' && !fbPath.isWithin(folder, item.path)) {
      folder = fbPath.dirname(folder);
    }
  }
  return (
    folder: folder,
    names: [for (final i in items) fbPath.relative(i.path, from: folder)],
  );
}

String archiveName(List<FbItem> items) {
  if (items.length == 1) return '${items.single.name}.zip';
  final folder = archiveRequest(items).folder;
  final base = folder == '/' ? 'CeleauCloud' : fbPath.basename(folder);
  return '$base (${items.length} items).zip';
}

/// Whether [tail] (the last bytes of a file) holds the end record of a ZIP
/// archive, which is written last: without it the archive is cut short.
bool hasZipEnd(List<int> tail) {
  // The record is 22 bytes long, followed by an optional comment.
  for (var i = tail.length - 22; i >= 0; i--) {
    if (tail[i] == 0x50 &&
        tail[i + 1] == 0x4b &&
        tail[i + 2] == 0x05 &&
        tail[i + 3] == 0x06) {
      return true;
    }
  }
  return false;
}

/// Files that a system would run instead of showing. They are never opened
/// straight from the cloud: the user downloads them and decides.
bool isRiskyToOpen(String name) {
  const risky = {
    'exe', 'bat', 'cmd', 'com', 'scr', 'pif', 'msi', 'msp', 'msix', 'appx', //
    'ps1', 'psm1', 'vbs', 'vbe', 'js', 'jse', 'wsf', 'wsh', 'hta', 'cpl',
    'jar', 'reg', 'lnk', 'url', 'scf', 'inf', 'msc', 'appref-ms',
    'application', 'gadget', 'iso', 'img', 'vhd', 'vhdx',
    'sh', 'run', 'bin', 'appimage', 'desktop', 'deb', 'rpm',
    'app', 'command', 'tool', 'pkg', 'dmg', 'workflow', 'scpt', 'terminal',
    'apk', 'apks', 'xapk',
  };
  // Windows ignores trailing dots and spaces.
  final cleaned = name.toLowerCase().replaceFirst(RegExp(r'[. ]+$'), '');
  final dot = cleaned.lastIndexOf('.');
  return dot >= 0 && risky.contains(cleaned.substring(dot + 1));
}
