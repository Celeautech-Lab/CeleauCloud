import '../../data/models/system_stats.dart';
import '../storage/storage_layout.dart';

/// One SSH round trip collecting everything the dashboard shows.
///
/// It only reads standard Linux sources (`/proc/*`, `/sys/class/thermal`,
/// `/sys/class/hwmon`, `df`, `nproc`, `hostname`), works on Raspberry Pi OS,
/// Debian and OpenMediaVault, and needs no root rights. Sections are delimited
/// by `@@NAME` markers parsed by [StatsParser].
const statsScript = r'''
export LC_ALL=C
echo '@@HOSTNAME'; hostname 2>/dev/null || cat /etc/hostname 2>/dev/null
echo '@@OS'; (. /etc/os-release 2>/dev/null && echo "$PRETTY_NAME") || uname -sr
echo '@@UPTIME'; cat /proc/uptime 2>/dev/null
echo '@@LOADAVG'; cat /proc/loadavg 2>/dev/null
echo '@@NPROC'; nproc 2>/dev/null || grep -c ^processor /proc/cpuinfo
echo '@@CPU1'; head -n1 /proc/stat
sleep 0.5 2>/dev/null || sleep 1
echo '@@CPU2'; head -n1 /proc/stat
echo '@@MEMINFO'; cat /proc/meminfo 2>/dev/null
echo '@@THERMAL'
for z in /sys/class/thermal/thermal_zone*; do
  [ -r "$z/temp" ] && echo "$(cat "$z/type" 2>/dev/null || echo zone) $(cat "$z/temp" 2>/dev/null)"
done
echo '@@HWMON'
for h in /sys/class/hwmon/hwmon*; do
  n=$(cat "$h/name" 2>/dev/null || echo hwmon)
  for t in "$h"/temp*_input; do [ -r "$t" ] && echo "$n $(cat "$t" 2>/dev/null)"; done
done
if df -P -B1 / >/dev/null 2>&1; then
  echo '@@DF'; df -P -B1 2>/dev/null
else
  echo '@@DFK'; df -P -k 2>/dev/null
fi
# What each file system is for (pool, SnapRAID data and parity): read only.
echo '@@MOUNTINFO'; cat /proc/self/mountinfo 2>/dev/null
echo '@@SNAPRAID'
for f in /etc/snapraid.conf /etc/snapraid/*.conf; do
  [ -r "$f" ] && { cat "$f"; echo; }
done 2>/dev/null
echo '@@END'
''';

abstract final class StatsParser {
  static Map<String, List<String>> sections(String output) {
    final result = <String, List<String>>{};
    List<String>? current;
    for (final raw in output.split('\n')) {
      final line = raw.trimRight();
      if (line.startsWith('@@')) {
        current = result.putIfAbsent(line.substring(2).trim(), () => []);
      } else if (current != null && line.isNotEmpty) {
        current.add(line);
      }
    }
    return result;
  }

  static SystemStats parse(String output, {DateTime? now}) {
    final s = sections(output);
    final disks = classifyDisks(
      s.containsKey('DF')
          ? parseDf(s['DF']!, blockSize: 1)
          : parseDf(s['DFK'] ?? const [], blockSize: 1024),
      mountInfo: (s['MOUNTINFO'] ?? const []).join('\n'),
      snapraid: (s['SNAPRAID'] ?? const []).join('\n'),
    );
    final mem = parseMeminfo(s['MEMINFO'] ?? const []);
    return SystemStats(
      fetchedAt: now ?? DateTime.now(),
      hostname: _first(s['HOSTNAME']),
      osName: _first(s['OS']),
      uptime: parseUptime(_first(s['UPTIME'])),
      loadAverage: parseLoadAvg(_first(s['LOADAVG'])),
      cpuCores: int.tryParse(_first(s['NPROC']) ?? ''),
      cpuUsagePercent: cpuUsage(_first(s['CPU1']), _first(s['CPU2'])),
      memTotalBytes: mem['MemTotal'],
      memAvailableBytes:
          mem['MemAvailable'] ??
          _sumOrNull([mem['MemFree'], mem['Buffers'], mem['Cached']]),
      swapTotalBytes: mem['SwapTotal'],
      swapFreeBytes: mem['SwapFree'],
      cpuTemperatureC: pickTemperature(
        thermal: s['THERMAL'] ?? const [],
        hwmon: s['HWMON'] ?? const [],
      ),
      disks: disks,
    );
  }

  static String? _first(List<String>? lines) =>
      (lines == null || lines.isEmpty) ? null : lines.first.trim();

  static int? _sumOrNull(List<int?> values) {
    if (values.any((v) => v == null)) return null;
    return values.fold<int>(0, (a, b) => a + b!);
  }

  /// `/proc/uptime`: "12345.67 54321.00"
  static Duration? parseUptime(String? line) {
    if (line == null) return null;
    final seconds = double.tryParse(line.split(RegExp(r'\s+')).first);
    return seconds == null ? null : Duration(milliseconds: (seconds * 1000).round());
  }

  /// `/proc/loadavg`: "0.15 0.10 0.05 1/123 4567"
  static List<double>? parseLoadAvg(String? line) {
    if (line == null) return null;
    final parts = line.split(RegExp(r'\s+'));
    if (parts.length < 3) return null;
    final values = parts.take(3).map(double.tryParse).toList();
    if (values.any((v) => v == null)) return null;
    return values.cast<double>();
  }

  /// CPU usage between two `/proc/stat` "cpu" lines, in percent.
  static double? cpuUsage(String? first, String? second) {
    final a = _cpuTimes(first);
    final b = _cpuTimes(second);
    if (a == null || b == null) return null;
    final totalDelta = b.total - a.total;
    final idleDelta = b.idle - a.idle;
    if (totalDelta <= 0) return null;
    return ((1 - idleDelta / totalDelta) * 100).clamp(0.0, 100.0);
  }

  static ({int total, int idle})? _cpuTimes(String? line) {
    if (line == null || !line.startsWith('cpu')) return null;
    final fields = line
        .split(RegExp(r'\s+'))
        .skip(1)
        .map(int.tryParse)
        .whereType<int>()
        .toList();
    if (fields.length < 4) return null;
    // user nice system idle iowait irq softirq steal (guest is part of user).
    final used = fields.take(8).toList();
    final total = used.fold<int>(0, (a, b) => a + b);
    final idle = fields[3] + (fields.length > 4 ? fields[4] : 0);
    return (total: total, idle: idle);
  }

  /// `/proc/meminfo` in bytes: {"MemTotal": 1024 * kB, ...}
  static Map<String, int> parseMeminfo(List<String> lines) {
    final result = <String, int>{};
    final re = RegExp(r'^(\w+):\s+(\d+)(?:\s+(\w+))?');
    for (final line in lines) {
      final m = re.firstMatch(line);
      if (m == null) continue;
      final value = int.parse(m[2]!);
      final unit = (m[3] ?? '').toLowerCase();
      result[m[1]!] = unit == 'kb' ? value * 1024 : value;
    }
    return result;
  }

  static const _preferredSensors = [
    'cpu_thermal', // Raspberry Pi
    'cpu-thermal',
    'coretemp', // Intel
    'k10temp', // AMD
    'zenpower',
    'x86_pkg_temp',
    'soc_thermal',
    'cpu',
    'acpitz',
  ];

  /// Lines are `<sensor name> <millidegrees>`. Returns the most relevant CPU
  /// temperature in °C.
  static double? pickTemperature({
    required List<String> thermal,
    required List<String> hwmon,
  }) {
    final readings = <String, List<double>>{};
    for (final line in [...hwmon, ...thermal]) {
      final parts = line.trim().split(RegExp(r'\s+'));
      if (parts.length < 2) continue;
      final raw = double.tryParse(parts.last);
      if (raw == null) continue;
      final celsius = raw.abs() > 1000 ? raw / 1000 : raw;
      if (celsius < -40 || celsius > 150) continue;
      final name = parts.sublist(0, parts.length - 1).join(' ').toLowerCase();
      readings.putIfAbsent(name, () => []).add(celsius);
    }
    if (readings.isEmpty) return null;
    for (final sensor in _preferredSensors) {
      final values = readings[sensor];
      if (values != null && values.isNotEmpty) {
        return values.reduce((a, b) => a > b ? a : b);
      }
    }
    return readings.values
        .expand((v) => v)
        .reduce((a, b) => a > b ? a : b);
  }

  static const _ignoredMountPrefixes = [
    '/run', '/dev', '/sys', '/proc', '/snap', '/boot', '/var/lib/docker', //
    '/var/lib/containers', '/var/folder2ram',
  ];

  /// `df -P` output. Pseudo file systems, boot partitions and duplicate
  /// mounts of the same device (OMV bind mounts under /export) are skipped.
  static List<DiskUsage> parseDf(List<String> lines, {required int blockSize}) {
    final disks = <DiskUsage>[];
    final seenDevices = <String>{};
    for (final line in lines) {
      if (line.startsWith('Filesystem')) continue;
      final parts = line.split(RegExp(r'\s+'));
      if (parts.length < 6) continue;
      final device = parts[0];
      final total = int.tryParse(parts[1]);
      final used = int.tryParse(parts[2]);
      final available = int.tryParse(parts[3]);
      final mount = parts.sublist(5).join(' ');
      if (total == null || used == null || available == null || total == 0) {
        continue;
      }
      final isRealDevice =
          mount == '/' ||
          device.startsWith('/dev/') ||
          device.contains(':') || // mergerfs branch lists, NFS
          device.toLowerCase().contains('mergerfs') ||
          (!device.startsWith('/') && device.contains('/')); // ZFS datasets
      if (!isRealDevice) continue;
      if (mount != '/' &&
          _ignoredMountPrefixes.any((p) => mount == p || mount.startsWith('$p/'))) {
        continue;
      }
      if (!seenDevices.add(device)) continue;
      disks.add(
        DiskUsage(
          device: device,
          mountPoint: mount,
          totalBytes: total * blockSize,
          usedBytes: used * blockSize,
          availableBytes: available * blockSize,
        ),
      );
    }
    disks.sort((a, b) {
      if (a.mountPoint == '/') return -1;
      if (b.mountPoint == '/') return 1;
      return a.mountPoint.compareTo(b.mountPoint);
    });
    return disks;
  }
}
