import 'dart:convert';
import 'dart:io';

import 'package:celeau_cloud/data/models/app_settings.dart';
import 'package:celeau_cloud/services/family/quota.dart';
import 'package:celeau_cloud/services/power/auto_shutdown.dart';
import 'package:flutter_test/flutter_test.dart';

String _output({
  String conf = 'ENABLED=1\nIDLE_MINUTES=20\n',
  String timer = 'active',
  String status = 'state=idle\nreasons=\nremaining_seconds=610\n',
}) => '@@CONF\n$conf@@TIMER\n$timer\n@@STATUS\n$status@@END\n';

void main() {
  test('not installed without a configuration file', () {
    final status = AutoShutdown.parse(_output(conf: '', timer: 'inactive'));
    expect(status.installed, isFalse);
    expect(status.publishedMinutes, 0);
    expect(status.label, contains('not installed'));
  });

  test('counts down while idle', () {
    final status = AutoShutdown.parse(_output());
    expect(status.label, 'Auto shutdown in 11 min');
    expect(status.publishedMinutes, 20);
  });

  test('says what keeps the NAS on', () {
    final busy = AutoShutdown.parse(
      _output(status: 'state=busy\nreasons=snapraid ssh\nremaining_seconds=1200\n'),
    );
    expect(busy.label, 'Kept on by snapraid, an open SSH session');
    // Reading the state is itself an SSH session.
    final own = AutoShutdown.parse(
      _output(status: 'state=busy\nreasons=ssh\nremaining_seconds=1200\n'),
    );
    expect(own.label, contains('in 20 min once SSH sessions are closed'));
  });

  test('disabled, or with a stopped timer, publishes 0', () {
    final off = AutoShutdown.parse(_output(conf: 'ENABLED=0\nIDLE_MINUTES=20\n'));
    expect(off.label, 'Disabled');
    expect(off.publishedMinutes, 0);
    final stopped = AutoShutdown.parse(_output(timer: 'inactive'));
    expect(stopped.publishedMinutes, 0);
  });

  test('the write command only takes sensible delays', () {
    expect(autoShutdownWriteCommand(30), contains('ENABLED=1 IDLE_MINUTES=30'));
    expect(autoShutdownWriteCommand(0), contains('ENABLED=0'));
    expect(() => autoShutdownWriteCommand(2), throwsArgumentError);
    expect(() => autoShutdownWriteCommand(100000), throwsArgumentError);
  });

  test('members read the delay from their file', () {
    final bytes = const MemberFile(autoShutdownMinutes: 25).encode();
    expect(MemberFile.decode(bytes).autoShutdownMinutes, 25);
    expect(
      MemberFile.decode(utf8.encode('{"version":1}')).autoShutdownMinutes,
      isNull,
    );
  });

  test('old settings with a Wake-on-LAN script are read, then forgotten', () {
    final settings = AppSettings.fromJson({
      'wolScriptPath': '~/scripts/old.sh',
      'syncScriptPath': '~/scripts/sync.sh',
    });
    expect(settings.syncScriptPath, '~/scripts/sync.sh');
    expect(settings.toJson().containsKey('wolScriptPath'), isFalse);
  });

  test(
    'the NAS script passes its own tests',
    () async {
      final result = await Process.run('bash', [
        'server/nas/test_autoshutdown.sh',
      ]);
      expect(result.exitCode, 0, reason: '${result.stdout}${result.stderr}');
    },
    // The script runs on the NAS (Linux).
    skip: !Platform.isLinux,
    timeout: const Timeout(Duration(minutes: 3)),
  );
}
