/// NAS health alerts for administrators, read over SSH.
library;

import '../snapraid/snapraid_config.dart';
import '../storage/cloud_root.dart';
import '../usb/usb_scripts.dart';

/// Run as root. Sleeping disks are not woken up (`-n standby`).
String healthScript({String snapraidConfig = ''}) =>
    '''
$_beforeCloudRoot
(
$detectCloudRootScript)
echo @@SNAPRAID
if command -v snapraid >/dev/null 2>&1; then
${snapraidResolveScript(snapraidConfig)}
  if [ -n "\$snapraid_conf" ]; then
    snapraid -c "\$snapraid_conf" status 2>&1 | tail -n 60
  else
    echo "$snapraidProblemMarker \$snapraid_problem"
  fi
fi
echo @@END
''';

const _beforeCloudRoot = r'''
export LC_ALL=C
echo @@TEMP
cat /sys/class/thermal/thermal_zone*/temp 2>/dev/null
echo @@DF
df -P -x tmpfs -x devtmpfs -x overlay -x squashfs -x efivarfs 2>/dev/null
echo @@SMART
if command -v smartctl >/dev/null 2>&1; then
  for d in $(lsblk -dn -o NAME,TYPE 2>/dev/null | awk '$2=="disk"{print $1}'); do
    echo "DISK $d"
    smartctl -n standby -H -A "/dev/$d" 2>&1
  done
else
  echo NOSMARTCTL
fi
echo @@CLOUDROOT
''';

abstract final class HealthLimits {
  static const diskUsagePercent = 90;
  static const diskTemperature = 50;
  static const cpuTemperature = 75;
}

class HealthAlert {
  const HealthAlert(this.message, {this.critical = false});

  final String message;
  final bool critical;
}

List<String> _section(String output, String name) {
  final lines = output.replaceAll('\r', '').split('\n');
  final start = lines.indexOf('@@$name');
  if (start < 0) return const [];
  return lines.skip(start + 1).takeWhile((l) => !l.startsWith('@@')).toList();
}

/// The folders the FileBrowser containers serve, from the output of
/// [healthScript].
List<String> servedFolders(String output) =>
    parseServedFolders(_section(output, 'CLOUDROOT').join('\n'));

/// Alerts found in the output of [healthScript]. An incomplete output is an
/// alert itself: silence must not mean "healthy".
List<HealthAlert> parseHealth(String output) {
  if (!output.contains('@@END')) {
    return const [HealthAlert('The health check did not finish.')];
  }
  final alerts = <HealthAlert>[];

  var hottest = 0;
  for (final line in _section(output, 'TEMP')) {
    final value = int.tryParse(line.trim()) ?? 0;
    final celsius = value > 1000 ? value ~/ 1000 : value;
    if (celsius > hottest) hottest = celsius;
  }
  if (hottest > HealthLimits.cpuTemperature) {
    alerts.add(HealthAlert('CPU temperature is $hottest °C.'));
  }

  for (final line in _section(output, 'DF').skip(1)) {
    final f = line.trim().split(RegExp(r'\s+'));
    if (f.length < 6) continue;
    final percent = int.tryParse(f[4].replaceAll('%', ''));
    if (percent != null && percent > HealthLimits.diskUsagePercent) {
      final mount = f.sublist(5).join(' ');
      alerts.add(
        HealthAlert('$mount is $percent% full.', critical: percent >= 98),
      );
    }
  }

  var disk = '';
  for (final line in _section(output, 'SMART')) {
    if (line == 'NOSMARTCTL') {
      alerts.add(
        const HealthAlert(
          'smartctl is not installed: disk health is not monitored '
          '(install smartmontools).',
        ),
      );
    }
    if (line.startsWith('DISK ')) {
      disk = line.substring(5).trim();
      continue;
    }
    if (line.contains('overall-health') && !line.contains('PASSED') ||
        line.startsWith('SMART Health Status:') && !line.contains('OK')) {
      alerts.add(HealthAlert('Disk $disk fails its SMART test.', critical: true));
    }
    final f = line.trim().split(RegExp(r'\s+'));
    if (f.length >= 10 && int.tryParse(f[0]) != null) {
      final id = int.parse(f[0]);
      final raw = int.tryParse(f[9]) ?? 0;
      if ((id == 5 || id == 197 || id == 198) && raw > 0) {
        alerts.add(HealthAlert('Disk $disk: ${f[1].replaceAll('_', ' ')} = $raw.'));
      }
      if (id == 194 && raw > HealthLimits.diskTemperature) {
        alerts.add(HealthAlert('Disk $disk is at $raw °C.'));
      }
    }
    final nvme = RegExp(r'^Temperature:\s+(\d+) Celsius').firstMatch(line);
    if (nvme != null && int.parse(nvme[1]!) > HealthLimits.diskTemperature + 20) {
      alerts.add(HealthAlert('Disk $disk is at ${nvme[1]} °C.'));
    }
  }

  final snapraid = _section(output, 'SNAPRAID').join('\n');
  final problem = _section(output, 'SNAPRAID')
      .where((line) => line.startsWith(snapraidProblemMarker))
      .firstOrNull;
  if (problem != null) {
    // No usable configuration: say so, rather than doubt the array.
    alerts.add(
      HealthAlert('${problem.substring(snapraidProblemMarker.length).trim()}.'),
    );
  } else if (snapraid.contains('DANGER!') ||
      RegExp(r'[1-9]\d* errors? in the array|with silent errors').hasMatch(snapraid)) {
    alerts.add(
      const HealthAlert('SnapRAID reports errors in the array.', critical: true),
    );
  } else if (snapraid.trim().isNotEmpty && !snapraid.contains('No error detected')) {
    alerts.add(
      const HealthAlert('SnapRAID status could not confirm the array is healthy.'),
    );
  }
  return alerts;
}
