/// How the disks of the NAS are used: the pool the cloud lives on, the data
/// disks that make it, the parity disk and the system disk. Pure functions on
/// text read from the NAS, so that they are tested without one.
library;

import '../../data/models/system_stats.dart';

/// `/a/b/` to `/a/b`; the root stays `/`.
String trimPath(String path) {
  final p = path.trim();
  return p.length > 1 ? p.replaceFirst(RegExp(r'/+$'), '') : p;
}

/// Whether [path] is [folder] or lies inside it. [folder] may use the
/// wildcards of mergerfs (`/srv/dev-disk-by-uuid-*`).
bool pathIsWithin(String path, String folder) {
  final p = trimPath(path);
  final f = trimPath(folder);
  if (f.contains('*') || f.contains('?')) {
    final pattern = RegExp.escape(f)
        .replaceAll(r'\*', '[^/]*')
        .replaceAll(r'\?', '[^/]');
    return RegExp('^$pattern(/.*)?\$').hasMatch(p);
  }
  return f == '/' || p == f || p.startsWith('$f/');
}

/// `/a=RW:/b=NC:/c*` to `/a`, `/b`, `/c*`.
List<String> mergerfsBranches(String spec) => [
  for (final branch in spec.split(':'))
    if (branch.split('=').first.trim() case final b when b.startsWith('/'))
      trimPath(b),
];

/// A `data`, `parity` or `content` line of a SnapRAID configuration.
typedef SnapraidEntry = ({String kind, String name, String path});

/// The disks named by a SnapRAID configuration. `disk` is an old word for
/// `data`; `2-parity`, `z-parity`... are more parity files; a comma separates
/// the files of one split parity.
List<SnapraidEntry> parseSnapraidEntries(String conf) {
  final entries = <SnapraidEntry>[];
  for (final raw in conf.split('\n')) {
    final line = raw.trim();
    if (line.isEmpty || line.startsWith('#')) continue;
    final space = line.indexOf(RegExp(r'\s'));
    if (space < 0) continue;
    final key = line.substring(0, space);
    final value = line.substring(space).trim();
    if (key == 'data' || key == 'disk') {
      final after = value.indexOf(RegExp(r'\s'));
      if (after < 0) continue;
      final path = value.substring(after).trim();
      if (path.startsWith('/')) {
        entries.add((kind: 'data', name: value.substring(0, after), path: trimPath(path)));
      }
    } else if (key == 'parity' || key.endsWith('-parity')) {
      for (final p in value.split(',')) {
        if (p.trim().startsWith('/')) {
          entries.add((kind: 'parity', name: key, path: p.trim()));
        }
      }
    } else if (key == 'content') {
      if (value.startsWith('/')) {
        entries.add((kind: 'content', name: key, path: value));
      }
    }
  }
  return entries;
}

/// A mount of `/proc/self/mountinfo`.
typedef MountEntry = ({String target, String fsType, String source});

String _unescape(String value) => value.replaceAllMapped(
  RegExp(r'\\([0-7]{3})'),
  (m) => String.fromCharCode(int.parse(m.group(1)!, radix: 8)),
);

List<MountEntry> parseMountInfo(String text) {
  final mounts = <MountEntry>[];
  for (final line in text.split('\n')) {
    final halves = line.trim().split(' - ');
    if (halves.length < 2) continue;
    final left = halves.first.split(' ');
    final right = halves.last.split(' ');
    if (left.length < 5 || right.length < 2) continue;
    mounts.add((
      target: _unescape(left[4]),
      fsType: right[0],
      source: _unescape(right[1]),
    ));
  }
  return mounts;
}

/// Mount folders of the file systems of type mergerfs, with the branches the
/// mount shows (mergerfs names a mount after its branches unless told
/// otherwise).
List<({String target, List<String> branches})> parsePools(String mountInfo) => [
  for (final m in parseMountInfo(mountInfo))
    if (m.fsType.endsWith('mergerfs'))
      (target: trimPath(m.target), branches: mergerfsBranches(m.source)),
];

/// The root of the cloud when it lies on a branch of a pool instead of the
/// pool: files written there skip the pool. Null when it does not.
String? branchHoldingRoot(String cloudRoot, Iterable<String> branches) {
  final root = trimPath(cloudRoot);
  if (!root.startsWith('/')) return null;
  for (final branch in branches) {
    if (pathIsWithin(root, branch)) return branch;
  }
  return null;
}

/// Sets the role of each file system of [disks]: pool (type mergerfs), data
/// (named by SnapRAID, or a branch of the pool), parity, system (`/`).
/// [mountInfo] is `/proc/self/mountinfo` and [snapraid] the SnapRAID
/// configuration(s); either may be empty, then less is known. Pool first,
/// then data disks, parity, system, the others.
List<DiskUsage> classifyDisks(
  List<DiskUsage> disks, {
  String mountInfo = '',
  String snapraid = '',
}) {
  final mounts = {for (final m in parseMountInfo(mountInfo)) trimPath(m.target): m};
  final entries = parseSnapraidEntries(snapraid);

  bool isPool(DiskUsage d) {
    final m = mounts[trimPath(d.mountPoint)];
    if (m != null) return m.fsType.endsWith('mergerfs');
    // Without the mount table: df names a mergerfs mount after its branches.
    return d.device.toLowerCase().contains('mergerfs') ||
        (d.device.contains(':') && d.device.startsWith('/'));
  }

  final pools = [for (final d in disks) if (isPool(d)) d];
  final branches = <String>[
    for (final pool in pools) ...mergerfsBranches(mounts[trimPath(pool.mountPoint)]?.source ?? pool.device),
  ];

  /// The disk (never `/`, never a pool) whose file system holds [path]: the
  /// most specific mount.
  DiskUsage? holder(String path) {
    DiskUsage? best;
    for (final d in disks) {
      final mount = trimPath(d.mountPoint);
      if (mount == '/' || pools.contains(d)) continue;
      if (!pathIsWithin(path, mount)) continue;
      if (best == null || mount.length > trimPath(best.mountPoint).length) best = d;
    }
    return best;
  }

  final roles = <DiskUsage, ({DiskRole role, String? name})>{};
  for (final e in entries) {
    if (e.kind == 'content') continue;
    final disk = holder(e.path);
    if (disk == null) continue;
    final role = e.kind == 'parity' ? DiskRole.parity : DiskRole.data;
    final known = roles[disk];
    // A disk of data that also holds a parity file stays a data disk.
    if (known == null || (known.role == DiskRole.parity && role == DiskRole.data)) {
      roles[disk] = (role: role, name: e.name);
    }
  }
  for (final branch in branches) {
    for (final d in disks) {
      final mount = trimPath(d.mountPoint);
      if (mount == '/' || pools.contains(d) || roles.containsKey(d)) continue;
      if (pathIsWithin(mount, branch) || pathIsWithin(branch, mount)) {
        roles[d] = (role: DiskRole.data, name: null);
      }
    }
  }

  int rank(DiskRole role) => switch (role) {
    DiskRole.pool => 0,
    DiskRole.data => 1,
    DiskRole.parity => 2,
    DiskRole.system => 3,
    DiskRole.other => 4,
  };
  final result = [
    for (final d in disks)
      if (pools.contains(d))
        d.withRole(DiskRole.pool)
      else if (roles[d] case final r?)
        d.withRole(r.role, name: r.name)
      else if (trimPath(d.mountPoint) == '/')
        d.withRole(DiskRole.system)
      else
        d.withRole(DiskRole.other),
  ];
  // Stable: disks of one role stay in the order of the NAS.
  final order = {for (var i = 0; i < result.length; i++) result[i]: i};
  result.sort((a, b) {
    final c = rank(a.role).compareTo(rank(b.role));
    return c != 0 ? c : order[a]!.compareTo(order[b]!);
  });
  return result;
}

/// "Pool", "Data disk d1", "Parity disk 2", "System disk"; the folder for the
/// others.
String diskTitle(DiskUsage d) => switch (d.role) {
  DiskRole.pool => 'Pool',
  DiskRole.data => d.name == null ? 'Data disk' : 'Data disk ${d.name}',
  DiskRole.parity => switch (d.name) {
    null || 'parity' => 'Parity disk',
    'z-parity' => 'Parity disk 6',
    final n => 'Parity disk ${n.replaceAll('-parity', '')}',
  },
  DiskRole.system => 'System disk',
  DiskRole.other => d.mountPoint,
};

/// Quotas and gauges use the room FileBrowser sees. When the pool of the NAS
/// is much bigger or smaller than that, FileBrowser probably serves a folder
/// of one disk (or the pool was not mounted): say so. Null when they agree or
/// one of the two is unknown.
String? capacityDisagreement({
  required int fileBrowserTotal,
  required int? poolTotal,
  required String Function(int) formatBytes,
}) {
  if (fileBrowserTotal <= 0 || poolTotal == null || poolTotal <= 0) return null;
  final ratio = fileBrowserTotal / poolTotal;
  if (ratio >= 0.9 && ratio <= 1.1) return null;
  return 'FileBrowser sees ${formatBytes(fileBrowserTotal)} of storage, but '
      'the pool of the NAS has ${formatBytes(poolTotal)}. Quotas follow what '
      'FileBrowser sees: check which folder its container serves (Settings, '
      'Cloud folder on the NAS).';
}
