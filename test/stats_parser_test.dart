import 'package:celeau_cloud/data/models/system_stats.dart';
import 'package:celeau_cloud/services/stats/stats_parser.dart';
import 'package:flutter_test/flutter_test.dart';

const _piOutput = '''
@@HOSTNAME
raspberrypi
@@OS
Debian GNU/Linux 12 (bookworm)
@@UPTIME
93784.52 360000.10
@@LOADAVG
0.15 0.10 0.05 1/234 5678
@@NPROC
4
@@CPU1
cpu  1000 0 500 8000 500 0 0 0 0 0
@@CPU2
cpu  1100 0 550 8300 550 0 0 0 0 0
@@MEMINFO
MemTotal:        3884000 kB
MemFree:          900000 kB
MemAvailable:    2884000 kB
Buffers:          100000 kB
Cached:          1500000 kB
SwapTotal:        102396 kB
SwapFree:         102396 kB
@@THERMAL
cpu-thermal 48312
@@HWMON
cpu_thermal 48312
rpi_volt 0
@@DF
Filesystem         1-blocks        Used   Available Capacity Mounted on
/dev/root       31000000000  6000000000 23700000000      21% /
devtmpfs         1800000000           0  1800000000       0% /dev
tmpfs            1990000000           0  1990000000       0% /dev/shm
/dev/mmcblk0p1    535000000    63000000   472000000      12% /boot/firmware
@@END
''';

const _nasOutput = '''
@@HOSTNAME
omv
@@UPTIME
3600.00 7000.00
@@LOADAVG
1.50 1.20 0.90 2/400 1234
@@NPROC
8
@@CPU1
cpu  0 0 0 1000 0 0 0 0 0 0
@@CPU2
cpu  0 0 0 1100 0 0 0 0 0 0
@@MEMINFO
MemTotal:       16000000 kB
MemAvailable:    8000000 kB
@@THERMAL
acpitz 27800
x86_pkg_temp 41000
@@HWMON
acpitz 27800
coretemp 41000
coretemp 39000
coretemp 44000
nvme 35850
@@DFK
Filesystem     1024-blocks      Used Available Capacity Mounted on
/dev/sda2         50000000  10000000  40000000      20% /
/dev/sdb1       3900000000 2000000000 1900000000    52% /srv/dev-disk-by-uuid-1111
/dev/sdb1       3900000000 2000000000 1900000000    52% /export/media
mergerfs        7800000000 4000000000 3800000000    52% /srv/mergerfs/pool
tmpfs              8000000         0   8000000       0% /run
@@END
''';

void main() {
  group('StatsParser', () {
    test('parses a Raspberry Pi', () {
      final s = StatsParser.parse(_piOutput);
      expect(s.hostname, 'raspberrypi');
      expect(s.osName, 'Debian GNU/Linux 12 (bookworm)');
      expect(s.uptime!.inHours, 26);
      expect(s.loadAverage, [0.15, 0.10, 0.05]);
      expect(s.cpuCores, 4);
      // busy delta = 150, total delta = 500 -> 30 %
      expect(s.cpuUsagePercent, closeTo(30, 0.01));
      expect(s.memTotalBytes, 3884000 * 1024);
      expect(s.memUsedBytes, 1000000 * 1024);
      expect(s.cpuTemperatureC, closeTo(48.312, 0.001));
      expect(s.disks.length, 1, reason: 'tmpfs, devtmpfs and /boot are skipped');
      expect(s.disks.single.mountPoint, '/');
      expect(s.disks.single.usedFraction, closeTo(6 / 29.7, 0.001));
    });

    test('parses an x86 NAS (coretemp, KiB df, bind mounts, mergerfs)', () {
      final s = StatsParser.parse(_nasOutput);
      expect(s.cpuUsagePercent, closeTo(0, 0.01));
      expect(s.cpuTemperatureC, closeTo(44, 0.001), reason: 'hottest coretemp sensor');
      expect(s.memUsedFraction, closeTo(0.5, 0.0001));
      // The pool comes first, then the system disk, then the others.
      expect(s.disks.map((d) => d.mountPoint).toList(), [
        '/srv/mergerfs/pool',
        '/',
        '/srv/dev-disk-by-uuid-1111',
      ]);
      expect(s.disks.map((d) => d.role).toList(), [
        DiskRole.pool,
        DiskRole.system,
        DiskRole.other,
      ]);
      expect(s.disks[2].totalBytes, 3900000000 * 1024);
    });

    test('missing sections give null values instead of throwing', () {
      final s = StatsParser.parse('@@HOSTNAME\nbox\n@@END\n');
      expect(s.hostname, 'box');
      expect(s.cpuUsagePercent, isNull);
      expect(s.cpuTemperatureC, isNull);
      expect(s.disks, isEmpty);
    });
  });
}
