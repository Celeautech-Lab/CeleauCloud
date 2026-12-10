/// Which drives of the NAS are removable USB drives.
///
/// Data safety comes first: a disk is listed only when it is a USB disk, and
/// nothing about it says it belongs to the NAS (system, swap, RAID / LVM /
/// ZFS / encrypted member, SnapRAID data or parity, mergerfs branch, the
/// cloud folder). When this cannot be checked, nothing is listed.
library;

import 'dart:convert';

import '../../core/utils/shell.dart';
import '../../data/models/system_stats.dart';
import '../stats/stats_parser.dart';
import '../storage/storage_layout.dart';

/// Where the app mounts the drives itself.
const usbMountBase = '/media/celeau-usb';

/// File systems the app mounts.
const usbFileSystems = {'vfat', 'exfat', 'ntfs', 'ext2', 'ext3', 'ext4'};

/// A volume of a removable USB drive.
class UsbVolume {
  const UsbVolume({
    required this.device,
    required this.disk,
    this.uuid,
    this.label,
    this.model,
    this.fsType,
    this.sizeBytes,
    this.mountPoint,
    this.usedBytes,
    this.availableBytes,
    this.otherMounts = const [],
  });

  /// e.g. `/dev/sdb1`; may change when the drive is plugged again.
  final String device;

  /// The physical disk holding it.
  final String disk;
  final String? uuid;
  final String? label;
  final String? model;
  final String? fsType;
  final int? sizeBytes;

  /// Null while the volume is not mounted.
  final String? mountPoint;
  final int? usedBytes;
  final int? availableBytes;

  /// More folders where it is mounted besides [mountPoint].
  final List<String> otherMounts;

  List<String> get mountPoints => [?mountPoint, ...otherMounts];

  /// Recognises the same volume from one scan to the next.
  String get id => uuid ?? '$model|$label|$sizeBytes';

  bool get mounted => mountPoint != null;
  bool get supported => usbFileSystems.contains(fsType);

  String get displayName {
    final parts = [
      if (label != null && label!.isNotEmpty) label!,
      if (model != null && model!.isNotEmpty) model!,
    ];
    return parts.isEmpty ? device : parts.join(' · ');
  }
}

class UsbScan {
  const UsbScan(
    this.volumes, {
    this.protectedDisks = 0,
    this.problem,
    this.poolBranches = const [],
  });

  final List<UsbVolume> volumes;

  /// Folders of the disks that make a mergerfs pool (fstab, systemd units and
  /// the pools mounted now). Files must reach the pool, never one of them.
  final List<String> poolBranches;

  /// USB disks left out because the NAS uses them.
  final int protectedDisks;

  /// Why no drive can be offered at all.
  final String? problem;
}

/// Everything needed to decide, in one round trip. Read only. [snapraidConfig]
/// is a configuration chosen by the administrator outside the usual places.
String usbScanScript({String snapraidConfig = '', String etc = '/etc'}) {
  final own = snapraidConfig.trim();
  final script = _scanScript.replaceFirst(
    '@@CHOSEN@@',
    own.isEmpty ? '' : ' ${shQuote(own)}',
  );
  return 'etc=${shQuote(etc)}\n$script';
}

const _scanScript = r'''
export LC_ALL=C
echo '@@LSBLK'
lsblk -J -b -o NAME,PATH,MAJ:MIN,TYPE,TRAN,SIZE,FSTYPE,LABEL,UUID,MODEL,MOUNTPOINT 2>/dev/null
echo '@@MOUNTS'
cat /proc/self/mountinfo 2>/dev/null
echo '@@DF'
df -P -B1 2>/dev/null
echo '@@FSTAB'
cat "$etc"/fstab 2>/dev/null
echo '@@UNITS'
for f in "$etc"/systemd/system/*.mount; do [ -r "$f" ] || continue; echo '@@UNIT'; cat "$f"; echo; done
echo '@@SNAPRAID'
for f in "$etc"/snapraid.conf "$etc"/snapraid/*.conf@@CHOSEN@@; do
  [ -e "$f" ] || continue
  if [ -r "$f" ]; then cat "$f"; echo; else echo '@@UNREADABLE'; fi
done
echo '@@END'
''';

abstract final class UsbScanner {
  static const _memberTypes = {
    'linux_raid_member',
    'LVM2_member',
    'zfs_member',
    'crypto_LUKS',
  };

  /// Parses [usbScanScript] output. [protected] are more folders whose disk
  /// must never be offered (the cloud folder).
  static UsbScan parse(String output, {List<String> protected = const []}) {
    if (!output.contains('@@END')) {
      return const UsbScan([], problem: 'The scan of the NAS did not finish.');
    }
    final snapraid = _between(output, '@@SNAPRAID', '@@END');
    if (snapraid.contains('@@UNREADABLE')) {
      return const UsbScan(
        [],
        problem:
            'The SnapRAID configuration cannot be read, so data and parity '
            'disks cannot be told apart. No drive is offered.',
      );
    }
    List<Object?>? devices;
    try {
      final json = jsonDecode(_between(output, '@@LSBLK', '@@MOUNTS'));
      devices = (json as Map<String, Object?>)['blockdevices'] as List<Object?>;
    } catch (_) {
      return const UsbScan([], problem: 'lsblk did not answer on the NAS.');
    }

    final fstab = _fstab(_between(output, '@@FSTAB', '@@UNITS'));
    final mountInfo = _between(output, '@@MOUNTS', '@@DF');
    final branches = {
      for (final e in fstab)
        if (e.type.endsWith('mergerfs')) ...mergerfsBranches(e.spec),
      ..._unitBranches(_between(output, '@@UNITS', '@@SNAPRAID')),
      // Pools mounted now, even when nothing in the files names them.
      for (final pool in parsePools(mountInfo)) ...pool.branches,
    }.toList();
    final kept = [
      ..._snapraidPaths(snapraid),
      ...branches,
      ...protected.where((p) => p.trim().isNotEmpty),
    ];
    final mounts = _mountInfo(mountInfo);
    final usage = <String, DiskUsage>{
      for (final d in StatsParser.parseDf(
        _between(
          output,
          '@@DF',
          '@@FSTAB',
        ).split('\n').where((l) => l.trim().isNotEmpty).toList(),
        blockSize: 1,
      ))
        d.mountPoint: d,
    };

    final volumes = <UsbVolume>[];
    var refused = 0;
    for (final disk in devices.whereType<Map<String, Object?>>()) {
      if (_text(disk['tran'])?.toLowerCase() != 'usb') continue;
      if (_text(disk['type']) != 'disk') continue;
      final nodes = _flatten(disk);
      var inUse = false;
      final found = <UsbVolume>[];
      for (final node in nodes) {
        final device = _text(node['path']) ?? '/dev/${_text(node['name'])}';
        final fsType = _text(node['fstype']);
        final uuid = _text(node['uuid']);
        final label = _text(node['label']);
        final where = <String>{
          ?_text(node['mountpoint']),
          for (final m in mounts)
            if (m.majmin == _text(node['maj:min']) || m.source == device)
              m.target,
        };
        final dirs = <String>{
          ...where,
          for (final e in fstab)
            if (_names(e.spec, device: device, uuid: uuid, label: label)) e.dir,
          if (uuid != null) '/srv/dev-disk-by-uuid-$uuid',
          if (label != null) '/srv/dev-disk-by-label-$label',
        };
        if (where.any(
              (d) =>
                  d == '/' ||
                  d == '[SWAP]' ||
                  d == '/boot' ||
                  d.startsWith('/boot/'),
            ) ||
            dirs.contains('/') ||
            _memberTypes.contains(fsType) ||
            dirs.any(
              (d) =>
                  d.startsWith('/') &&
                  d != '/' &&
                  kept.any((p) => _holds(d, p)),
            )) {
          inUse = true;
        }
        if (fsType == null || fsType == 'swap') continue;
        // Whole file system mounts only, not folders of it bound elsewhere.
        // A mount the NAS made itself is reused before one of the app.
        final points =
            <String>{
              ?_text(node['mountpoint']),
              for (final m in mounts)
                if (m.root == '/' &&
                    (m.majmin == _text(node['maj:min']) || m.source == device))
                  m.target,
            }.where((d) => d.startsWith('/')).toList()..sort(
              (a, b) =>
                  _ours(a) == _ours(b) ? a.compareTo(b) : (_ours(a) ? 1 : -1),
            );
        final mount = points.firstOrNull;
        found.add(
          UsbVolume(
            device: device,
            disk: _text(disk['path']) ?? '/dev/${_text(disk['name'])}',
            uuid: uuid,
            label: label,
            model: _text(disk['model']),
            fsType: fsType,
            sizeBytes: usage[mount]?.totalBytes ?? _int(node['size']),
            mountPoint: mount,
            usedBytes: usage[mount]?.usedBytes,
            availableBytes: usage[mount]?.availableBytes,
            otherMounts: points.skip(1).toList(),
          ),
        );
      }
      // One protected volume protects the whole disk.
      if (inUse) {
        refused++;
      } else {
        volumes.addAll(found);
      }
    }
    volumes.sort((a, b) => a.device.compareTo(b.device));
    return UsbScan(volumes, protectedDisks: refused, poolBranches: branches);
  }

  static bool _ours(String mount) => mount.startsWith('$usbMountBase/');

  static List<Map<String, Object?>> _flatten(Map<String, Object?> node) => [
    node,
    if (node['children'] case final List<Object?> children)
      for (final c in children.whereType<Map<String, Object?>>())
        ..._flatten(c),
  ];

  /// Whether the file system mounted at [dir] holds [path] (which may use the
  /// wildcards of mergerfs).
  static bool _holds(String dir, String path) {
    final p = _trim(path);
    final d = _trim(dir);
    if (p.contains('*') || p.contains('?')) {
      final pattern = RegExp.escape(p)
          .replaceAll(r'\*', '[^/]*')
          .replaceAll(r'\?', '[^/]');
      return RegExp('^$pattern(/.*)?\$').hasMatch(d);
    }
    return p == d || p.startsWith('$d/');
  }

  static String _trim(String path) =>
      path.length > 1 ? path.replaceFirst(RegExp(r'/+$'), '') : path;

  static List<String> _snapraidPaths(String conf) {
    final paths = <String>[];
    for (final raw in conf.split('\n')) {
      final line = raw.trim();
      final space = line.indexOf(RegExp(r'\s'));
      if (line.startsWith('#') || space < 0) continue;
      final key = line.substring(0, space);
      var value = line.substring(space).trim();
      if (key == 'data' || key == 'disk') {
        final after = value.indexOf(RegExp(r'\s'));
        if (after < 0) continue;
        value = value.substring(after).trim();
        paths.add(value);
      } else if (key == 'content' ||
          key == 'parity' ||
          key.endsWith('-parity')) {
        paths.addAll(value.split(',').map((v) => v.trim()));
      }
    }
    return paths.where((p) => p.startsWith('/')).toList();
  }

  static List<({String spec, String dir, String type})> _fstab(String text) => [
    for (final line in text.split('\n'))
      if (line.trim().split(RegExp(r'\s+')) case final f
          when f.length >= 3 && !f.first.startsWith('#'))
        (spec: _unescape(f[0]), dir: _trim(_unescape(f[1])), type: f[2]),
  ];

  static bool _names(
    String spec, {
    required String device,
    String? uuid,
    String? label,
  }) =>
      spec == device ||
      (uuid != null &&
          (spec == 'UUID=$uuid' || spec == '/dev/disk/by-uuid/$uuid')) ||
      (label != null &&
          (spec == 'LABEL=$label' || spec == '/dev/disk/by-label/$label'));

  static List<String> _unitBranches(String units) => [
    for (final unit in units.split('@@UNIT'))
      if (RegExp(r'^Type=.*mergerfs', multiLine: true).hasMatch(unit))
        for (final m in RegExp(
          r'^What=(.+)$',
          multiLine: true,
        ).allMatches(unit))
          ...mergerfsBranches(m.group(1)!.trim()),
  ];

  static List<({String majmin, String root, String target, String source})>
  _mountInfo(String text) {
    final mounts =
        <({String majmin, String root, String target, String source})>[];
    for (final line in text.split('\n')) {
      final halves = line.trim().split(' - ');
      if (halves.length < 2) continue;
      final left = halves.first.split(' ');
      final right = halves.last.split(' ');
      if (left.length < 5 || right.length < 2) continue;
      mounts.add((
        majmin: left[2],
        root: left[3],
        target: _unescape(left[4]),
        source: _unescape(right[1]),
      ));
    }
    return mounts;
  }

  /// `\040` and friends, as written in fstab and mountinfo.
  static String _unescape(String value) => value.replaceAllMapped(
    RegExp(r'\\([0-7]{3})'),
    (m) => String.fromCharCode(int.parse(m.group(1)!, radix: 8)),
  );

  static String? _text(Object? v) {
    final s = v is String ? v.trim() : null;
    return s == null || s.isEmpty ? null : s;
  }

  static int? _int(Object? v) =>
      v is num ? v.toInt() : (v is String ? int.tryParse(v) : null);

  static String _between(String text, String start, String end) {
    final s = text.indexOf(start);
    if (s < 0) return '';
    final from = s + start.length;
    final e = text.indexOf(end, from);
    return text.substring(from, e < 0 ? text.length : e);
  }
}

/// Tells which drives have just been plugged in, from successive scans.
class UsbArrivals {
  Set<String>? _known;

  /// The volumes to announce. At the first scan, drives that are already
  /// mounted have been dealt with and stay silent. An ejected drive that is
  /// still plugged in is not announced again.
  List<UsbVolume> update(List<UsbVolume> volumes) {
    final known = _known;
    _known = {for (final v in volumes) v.id};
    return [
      for (final v in volumes)
        if (v.supported && (known == null ? !v.mounted : !known.contains(v.id)))
          v,
    ];
  }
}
