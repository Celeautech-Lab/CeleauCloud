/// The made-up world the screenshots show: a FileBrowser server with a family,
/// a NAS and a Raspberry Pi that answer over a pretended SSH, and a pretended
/// wake service. Every name, address, size and date below is invented.
library;

import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:celeau_cloud/data/models/node.dart';
import 'package:celeau_cloud/services/cloud/cloud_backend.dart';
import 'package:celeau_cloud/services/family/family_layout.dart';
import 'package:celeau_cloud/services/family/quota.dart';
import 'package:celeau_cloud/services/ssh/remote_command.dart';
import 'package:celeau_cloud/services/ssh/ssh_service.dart';
import 'package:celeau_cloud/services/wake/wake_service.dart';

import '../../test/fakes/fake_filebrowser.dart';

const adminName = 'admin';
const adminPassword = 'demo-password-admin';
const memberName = 'Alice';
const memberPassword = 'demo-password-alice';

const nasHost = '100.64.0.10';
const piHost = '100.64.0.11';
const cloudFolder = '/srv/mergerfs/pool/cloud';
const syncScript = '/usr/local/bin/night_sync.sh';
const syncLog = '/home/pi-user/scripts/night_sync.log';

const _mib = 1 << 20;
const _gb = 1000 * 1000 * 1000;

/// The pool of the two data disks: FileBrowser must see the same room.
const poolBytes = 8000 * _gb;

// --- Pictures ----------------------------------------------------------------

/// Drawn pictures, so that no photo of anyone is ever published.
const pictureNames = [
  'Beach.jpg',
  'City lights.jpg',
  'Desert.jpg',
  'Forest.jpg',
  'Garden.jpg',
  'Lake.jpg',
  'Mountains.jpg',
  'Sunset.jpg',
];

Future<Map<String, Uint8List>> drawPictures() async => {
  for (final name in pictureNames) name: await _picture(name),
};

Future<Uint8List> _picture(String name) async {
  const w = 640.0, h = 480.0;
  final recorder = ui.PictureRecorder();
  final canvas = ui.Canvas(recorder);

  void sky(int top, int bottom) => canvas.drawRect(
    const ui.Rect.fromLTWH(0, 0, w, h),
    ui.Paint()
      ..shader = ui.Gradient.linear(
        ui.Offset.zero,
        const ui.Offset(0, h),
        [ui.Color(top), ui.Color(bottom)],
      ),
  );
  void disc(double x, double y, double r, int color) => canvas.drawCircle(
    ui.Offset(x, y),
    r,
    ui.Paint()..color = ui.Color(color),
  );
  void shape(List<(double, double)> points, int color) {
    final path = ui.Path()..moveTo(points.first.$1, points.first.$2);
    for (final (x, y) in points.skip(1)) {
      path.lineTo(x, y);
    }
    canvas.drawPath(path..close(), ui.Paint()..color = ui.Color(color));
  }

  void ground(double from, int color) =>
      shape([(0, from), (w, from), (w, h), (0, h)], color);

  final random = math.Random(name.length);
  switch (name) {
    case 'Beach.jpg':
      sky(0xFF7EC8F2, 0xFFDDF3FF);
      disc(500, 90, 46, 0xFFFFE08A);
      ground(250, 0xFF2A8FB5);
      shape([(0, 360), (220, 320), (640, 390), (640, 480), (0, 480)], 0xFFF2D7A0);
    case 'City lights.jpg':
      sky(0xFF14163A, 0xFF5B3F76);
      disc(110, 90, 30, 0xFFF4F1DE);
      for (var x = 0.0; x < w; x += 62) {
        final top = 150 + random.nextInt(190).toDouble();
        shape([(x, top), (x + 54, top), (x + 54, h), (x, h)], 0xFF0C0D22);
        for (var y = top + 14; y < h - 14; y += 30) {
          for (var i = 0; i < 2; i++) {
            if (random.nextBool()) {
              canvas.drawRect(
                ui.Rect.fromLTWH(x + 10 + i * 22, y, 11, 14),
                ui.Paint()..color = const ui.Color(0xFFFFD166),
              );
            }
          }
        }
      }
    case 'Desert.jpg':
      sky(0xFFFFC37A, 0xFFFFEBC2);
      disc(180, 150, 52, 0xFFFF8A4C);
      shape([(0, 330), (210, 240), (470, 360), (640, 300), (640, 480), (0, 480)], 0xFFE09B4F);
      shape([(0, 420), (300, 330), (640, 440), (640, 480), (0, 480)], 0xFFB86E32);
    case 'Forest.jpg':
      sky(0xFFBFE3D0, 0xFFEAF7EF);
      ground(330, 0xFF2F5D41);
      for (var i = 0; i < 26; i++) {
        final x = random.nextDouble() * w;
        final y = 250 + random.nextDouble() * 170;
        final s = 60 + random.nextDouble() * 70;
        shape([(x, y - s), (x + s * 0.36, y + 20), (x - s * 0.36, y + 20)],
            i.isEven ? 0xFF1F4D33 : 0xFF3C7A53);
      }
    case 'Garden.jpg':
      sky(0xFF9DD6A3, 0xFF5E9E66);
      for (var i = 0; i < 70; i++) {
        final x = random.nextDouble() * w;
        final y = 80 + random.nextDouble() * 400;
        final color = [0xFFF25F8B, 0xFFFFD23F, 0xFFFFFFFF, 0xFF9B6DD6][i % 4];
        for (var k = 0; k < 5; k++) {
          final a = k * math.pi * 2 / 5;
          disc(x + 13 * math.cos(a), y + 13 * math.sin(a), 10, color);
        }
        disc(x, y, 7, 0xFF7A4B12);
      }
    case 'Lake.jpg':
      sky(0xFFA9C9F5, 0xFFF3E9F7);
      shape([(0, 280), (170, 130), (330, 280)], 0xFF6E7FA8);
      shape([(200, 280), (440, 90), (640, 280)], 0xFF56678F);
      ground(280, 0xFF4F83B8);
      for (var y = 310.0; y < h; y += 34) {
        canvas.drawRect(
          ui.Rect.fromLTWH(80 + random.nextDouble() * 300, y, 130, 5),
          ui.Paint()..color = const ui.Color(0x66FFFFFF),
        );
      }
    case 'Mountains.jpg':
      sky(0xFF5FA8E8, 0xFFD6ECFF);
      shape([(0, 400), (190, 140), (390, 400)], 0xFF4A5A70);
      shape([(130, 400), (400, 80), (640, 400)], 0xFF34435A);
      shape([(345, 145), (400, 80), (452, 150), (418, 138), (396, 160), (374, 136)], 0xFFFFFFFF);
      ground(400, 0xFF5E8C4A);
    default: // Sunset.jpg
      sky(0xFF4B2E6F, 0xFFFFA45C);
      disc(320, 300, 80, 0xFFFFD27A);
      ground(300, 0xFF5A3355);
      for (var y = 318.0; y < 440; y += 24) {
        final half = 90 - (y - 318) / 2;
        canvas.drawRect(
          ui.Rect.fromLTWH(320 - half, y, half * 2, 7),
          ui.Paint()..color = const ui.Color(0xAAFFD27A),
        );
      }
  }

  final image = await recorder.endRecording().toImage(w.toInt(), h.toInt());
  final data = await image.toByteData(format: ui.ImageByteFormat.png);
  image.dispose();
  return data!.buffer.asUint8List();
}

/// Serves the drawn pictures as the previews of the files of the same name
/// (the fake server has no preview endpoint). Only `preview` is used.
class DemoPreviews implements CloudBackend {
  DemoPreviews(this.pictures);

  final Map<String, Uint8List> pictures;

  @override
  Future<Uint8List?> preview(
    String path, {
    bool big = false,
    int maxBytes = 4 << 20,
  }) async => pictures[path.substring(path.lastIndexOf('/') + 1)];

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

// --- FileBrowser -------------------------------------------------------------

/// One block of zeros shared by every file, so that sizes look real without
/// taking the memory.
final _zeros = Uint8List(64 * _mib);

Uint8List _sized(int bytes) => Uint8List.sublistView(_zeros, 0, bytes);

/// A family: an administrator, Alice and Bob, and the shared folder.
Future<FakeFileBrowser> startDemoServer() async {
  final server = await FakeFileBrowser.start();
  server.diskTotal = poolBytes;
  server.users.clear();
  server.addUser(adminName, adminPassword, perm: FakeUser.adminPerm);
  for (final (name, password) in [
    (memberName, memberPassword),
    ('Bob', 'demo-password-bob'),
  ]) {
    server.addUser(
      name,
      password,
      perm: {...FakeUser.memberPerm, 'share': true},
      rules: [
        for (final rule in FamilyLayout.memberRules(name))
          {'allow': rule.allow, 'path': rule.path, 'regex': false},
      ],
    );
  }

  final now = DateTime.now().toUtc();
  DateTime ago(int days, [int hours = 0]) =>
      now.subtract(Duration(days: days, hours: hours));
  void file(String path, int bytes, int days) {
    server.mkdirs(path.substring(0, path.lastIndexOf('/')));
    server.nodes[path] = FakeNode.file(_sized(bytes), ago(days, 3));
  }

  /// [gib] gibibytes, as files of 64 MiB.
  void bulk(String folder, int gib) {
    for (var i = 0; i < gib * 16; i++) {
      file('$folder/archive-${i.toString().padLeft(4, '0')}.bin', 64 * _mib, 90);
    }
  }

  void pictures(String folder) {
    for (var i = 0; i < pictureNames.length; i++) {
      file('$folder/${pictureNames[i]}', 2 * _mib + i * 310 * 1024, 4 + i * 3);
    }
  }

  const home = '/users/$adminName';
  for (final folder in ['Documents', 'Holidays', 'Projects', 'Recipes']) {
    server.mkdirs('$home/$folder');
  }
  pictures(home);
  file('$home/Budget.xlsx', 48 * 1024, 1);
  file('$home/Insurance contract.pdf', 640 * 1024, 40);
  file('$home/Shopping list.txt', 900, 0);
  file('$home/Birthday.mp4', 48 * _mib, 12);
  file('$home/Documents/Notes.txt', 2048, 8);

  const alice = '/users/$memberName';
  for (final folder in ['School', 'Music', 'Phone backup']) {
    server.mkdirs('$alice/$folder');
  }
  pictures(alice);
  file('$alice/Reading list.txt', 1200, 2);
  bulk('$alice/Phone backup', 46);
  bulk('/users/Bob/Videos', 18);
  bulk('$home/Projects', 31);

  for (final folder in ['Holidays', 'Documents', 'Recipes']) {
    server.mkdirs('${FamilyLayout.shared}/$folder');
  }
  pictures('${FamilyLayout.shared}/Holidays');
  bulk('${FamilyLayout.shared}/Holidays', 72);

  // The history of one file, as "Replace with a new version" leaves it.
  for (final (days, device, bytes) in [
    (1, 'Windows', 47 * 1024),
    (6, 'Android', 44 * 1024),
    (15, 'Windows', 39 * 1024),
  ]) {
    final at = ago(days, 5);
    final stamp = at
        .toIso8601String()
        .replaceAll(RegExp(r'[-:]'), '')
        .split('.')
        .first;
    final stored = '$home/.versions/Budget.xlsx/${stamp}_Budget.xlsx';
    file(stored, bytes, days);
    server.putFile(
      '$stored.json',
      '{"replacedAt":"${at.toIso8601String()}","device":"$device"}',
      modified: at,
    );
  }

  server.mkdirs(FamilyLayout.adminData);
  server.putFile(
    FamilyLayout.quotaBook,
    QuotaBook(
      users: {memberName: 500 * gibibyte, 'Bob': 250 * gibibyte},
      family: 2 * tebibyte,
    ).encode(),
  );
  return server;
}

// --- The NAS and the Pi over SSH ---------------------------------------------

String _two(int n) => n.toString().padLeft(2, '0');

/// As the night script writes it (the pretended Pi is on UTC).
String _stamp(DateTime t) =>
    '${t.year}-${_two(t.month)}-${_two(t.day)} '
    '${_two(t.hour)}:${_two(t.minute)}:${_two(t.second)}';

DateTime _night(int daysAgo) {
  final now = DateTime.now().toUtc();
  var night = DateTime.utc(now.year, now.month, now.day, 3, 30);
  if (night.isAfter(now.subtract(const Duration(hours: 1)))) {
    night = night.subtract(const Duration(days: 1));
  }
  return night.subtract(Duration(days: daysAgo));
}

String _syncJournal() {
  final buffer = StringBuffer();
  for (var days = 6; days >= 0; days--) {
    final start = _night(days);
    buffer.writeln('=== ${_stamp(start)} start ===');
    if (days == 4) {
      buffer.writeln('sync FAILED (server unreachable)');
    } else {
      buffer.writeln('sync OK');
      if (days == 6) buffer.writeln('scrub FAILED (1)');
      if (days == 2) buffer.writeln('scrub OK');
    }
    buffer.writeln('=== ${_stamp(start.add(const Duration(minutes: 21)))} end ===');
  }
  return buffer.toString();
}

const _snapraidConf = '''
parity /srv/dev-disk-by-uuid-parity/snapraid.parity
content /srv/dev-disk-by-uuid-data1/snapraid.content
data 1 /srv/dev-disk-by-uuid-data1/
data 2 /srv/dev-disk-by-uuid-data2/
''';

const _snapraidStatus = '''
The oldest block was scrubbed 23 days ago, the median 9, the newest 0.
12% of the array is not scrubbed.
No error detected.
''';

const _mounts = [
  ('/dev/sda2', '/', 'ext4', 240, 31),
  ('/dev/sdb1', '/srv/dev-disk-by-uuid-data1', 'ext4', 4000, 3680),
  ('/dev/sdc1', '/srv/dev-disk-by-uuid-data2', 'ext4', 4000, 1940),
  ('/dev/sdd1', '/srv/dev-disk-by-uuid-parity', 'ext4', 6000, 3710),
  ('data1:data2', '/srv/mergerfs/pool', 'fuse.mergerfs', 8000, 5620),
];

String _df(Iterable<(String, String, String, int, int)> mounts, int unit) =>
    'Filesystem 1-blocks Used Available Capacity Mounted on\n'
    '${[
      for (final (device, mount, _, total, used) in mounts)
        '$device ${total * unit} ${used * unit} ${(total - used) * unit} '
            '${(used * 100 / total).round()}% $mount',
    ].join('\n')}';

String _stats(NodeKind node) {
  final nas = node == NodeKind.nas;
  final memory = nas ? 16 : 4;
  final mounts = nas ? _mounts : [('/dev/mmcblk0p2', '/', 'ext4', 32, 6)];
  var id = 20;
  return '''
@@HOSTNAME
${nas ? 'nas' : 'pi'}
@@OS
${nas ? 'Debian GNU/Linux 12 (bookworm)' : 'Raspberry Pi OS (bookworm)'}
@@UPTIME
${nas ? 8040 : 1036800} 0
@@LOADAVG
${nas ? '0.42 0.35 0.30' : '0.05 0.03 0.01'} 1/200 4242
@@NPROC
4
@@CPU1
cpu 1000 0 1000 8000 0 0 0 0
@@CPU2
cpu ${nas ? '1060 0 1040 8900' : '1010 0 1010 8980'} 0 0 0 0
@@MEMINFO
MemTotal: ${memory * 1024 * 1024} kB
MemAvailable: ${(memory * 1024 * 1024 * (nas ? 0.68 : 0.81)).round()} kB
SwapTotal: 1048576 kB
SwapFree: 1048576 kB
@@THERMAL
cpu-thermal ${nas ? 43000 : 48200}
@@HWMON
@@DF
${_df(mounts, _gb)}
@@MOUNTINFO
${[
    for (final (device, mount, type, _, _) in mounts)
      '${id++} 1 8:${id++} / $mount rw - $type ${type == 'fuse.mergerfs' ? '/srv/dev-disk-by-uuid-data1:/srv/dev-disk-by-uuid-data2' : device} rw',
  ].join('\n')}
@@SNAPRAID
${nas ? _snapraidConf : ''}
@@END
''';
}

String _health() => '''
@@TEMP
43000
@@DF
${_df(_mounts, 1)}
@@SMART
DISK sda
SMART overall-health self-assessment test result: PASSED
DISK sdb
SMART overall-health self-assessment test result: PASSED
DISK sdc
SMART overall-health self-assessment test result: PASSED
197 Current_Pending_Sector 0x0012 100 100 000 Old_age Always - 8
DISK sdd
SMART overall-health self-assessment test result: PASSED
@@CLOUDROOT
$cloudFolder
@@SNAPRAID
$_snapraidStatus
@@END
''';

/// Answers the commands the app sends, without any connection.
class DemoSsh extends SshService {
  DemoSsh({required super.hostKeys, required super.log})
    : super(
        configOf: (node) => NodeConfig(
          host: node == NodeKind.nas ? nasHost : piHost,
          username: node == NodeKind.nas ? 'nas-user' : 'pi-user',
        ),
        secretsOf: (_) async => const NodeSecrets(),
      );

  @override
  Future<CommandResult> run(
    NodeKind node,
    String command, {
    String? stdin,
    Duration? timeout,
  }) async => CommandResult(exitCode: 0, stdout: _answer(node, command), stderr: '');

  String _answer(NodeKind node, String command) {
    if (command.contains('@@HOSTNAME')) return _stats(node);
    if (command.contains('@@SMART')) return _health();
    if (command.contains('celeau-autoshutdown.timer')) {
      return '@@CONF\nENABLED=1\nIDLE_MINUTES=20\nDRY_RUN=0\n'
          '@@TIMER\nactive\n'
          '@@STATUS\nstate=idle\nremaining_seconds=840\n@@END\n';
    }
    if (command.contains('@@EXIT')) return '$_snapraidStatus@@EXIT:0\n';
    if (command.startsWith('date +%z')) return '+0000\n';
    if (command.startsWith('date -d')) {
      return '${_night(0).millisecondsSinceEpoch ~/ 1000}\n';
    }
    if (command.startsWith('tail -n') || command.startsWith('cat -- ')) {
      return _syncJournal();
    }
    if (command == 'crontab -l') {
      return '30 3 * * * $syncScript >> $syncLog 2>&1\n';
    }
    return '';
  }
}

// --- The wake service --------------------------------------------------------

class DemoWake extends WakeService {
  DemoWake({this.up = true})
    : super(baseUrl: Uri.parse('http://$piHost:8787'), token: () async => 'x');

  final bool up;

  @override
  Future<NasState> status() async => up ? NasState.up : NasState.down;

  @override
  Future<SyncStatus> syncStatus() async => SyncStatus(
    SyncState.done,
    started: DateTime.now().subtract(const Duration(hours: 26)),
    finished: DateTime.now().subtract(const Duration(hours: 25, minutes: 48)),
    exitCode: 0,
  );
}
