import 'dart:io';

import 'package:celeau_cloud/data/models/app_settings.dart';
import 'package:celeau_cloud/services/health/health.dart';
import 'package:celeau_cloud/services/snapraid/snapraid_config.dart';
import 'package:celeau_cloud/services/usb/usb_scanner.dart';
import 'package:flutter_test/flutter_test.dart';

bool _hasShell() {
  try {
    return Process.runSync('sh', ['-c', 'true']).exitCode == 0;
  } on ProcessException {
    return false;
  }
}

void main() {
  test('leaves alone what does not call snapraid or already chooses', () {
    for (final command in [
      '/usr/local/bin/my-sync.sh',
      'omv-snapraid sync',
      '/usr/bin/snapraid sync',
      'snapraid -c /etc/other.conf sync',
      'snapraid --conf=/etc/other.conf sync',
    ]) {
      expect(snapraidCommand(command, ''), command, reason: command);
    }
    for (final command in [
      'snapraid sync',
      'snapraid diff; snapraid sync',
      'echo start && snapraid sync',
    ]) {
      expect(snapraidCommand(command, ''), isNot(command), reason: command);
    }
  });

  test('every SnapRAID call of the health check passes the file', () {
    expect(healthScript(), contains(r'snapraid -c "$snapraid_conf" status'));
    expect(
      healthScript(snapraidConfig: "/srv/example/it's.conf"),
      contains(r"configured='/srv/example/it'\''s.conf'"),
    );
  });

  test('a missing configuration is said as such', () {
    final alerts = parseHealth(
      '@@TEMP\n@@DF\n@@SMART\nNOSMARTCTL\n@@SNAPRAID\n'
      '$snapraidProblemMarker $snapraidNotConfigured\n@@END\n',
    );
    final alert = alerts.singleWhere((a) => a.message.contains('SnapRAID'));
    expect(alert.message, '$snapraidNotConfigured.');
    expect(alert.critical, isFalse);
  });

  test('the chosen file is kept with the settings', () {
    final settings = const AppSettings().copyWith(
      snapraidConfigPath: '/etc/snapraid/example.conf',
    );
    expect(
      AppSettings.fromJson(settings.toJson()).snapraidConfigPath,
      '/etc/snapraid/example.conf',
    );
    expect(AppSettings.fromJson(const {}).snapraidConfigPath, '');
  });

  group('run by a real shell', () {
    late Directory temp;
    late String etc;

    setUp(() async {
      temp = await Directory.systemTemp.createTemp('celeau_snapraid');
      etc = temp.path.replaceAll(r'\', '/');
      await Directory('$etc/snapraid').create();
    });

    tearDown(() => temp.delete(recursive: true));

    Future<void> file(String name) => File('$etc/$name').writeAsString('x');

    Future<String> detect([String configured = '']) async {
      final result = await Process.run('sh', [
        '-c',
        snapraidDetectScript(configured, etc: etc),
      ]);
      expect(result.exitCode, 0, reason: '${result.stderr}');
      return '${result.stdout}'.trim();
    }

    test('nothing configured', () async {
      expect(await detect(), '$snapraidProblemMarker $snapraidNotConfigured');
    });

    test('the only file written by OpenMediaVault', () async {
      await file('snapraid/omv-snapraid-example.conf');
      expect(await detect(), '$etc/snapraid/omv-snapraid-example.conf');
    });

    test('the usual file comes first', () async {
      await file('snapraid/omv-snapraid-example.conf');
      await file('snapraid.conf');
      expect(await detect(), '$etc/snapraid.conf');
    });

    test('several files: the administrator chooses', () async {
      await file('snapraid/one.conf');
      await file('snapraid/two.conf');
      expect(await detect(), contains('Several SnapRAID configurations'));
      expect(await detect('$etc/snapraid/two.conf'), '$etc/snapraid/two.conf');
    });

    /// `ln -s` by the shell; false where it makes a copy (Windows) so the test
    /// can say it did not run.
    Future<bool> link(String target, String name) async {
      final result = await Process.run('sh', [
        '-c',
        'ln -s "$etc/$target" "$etc/$name" && [ -L "$etc/$name" ]',
      ], environment: {'MSYS': 'winsymlinks:nativestrict'});
      return result.exitCode == 0;
    }

    test('a link and its target are one file (the OpenMediaVault layout)', () async {
      // Exactly the NAS: the plugin's file, a link to it, and the unrelated
      // /etc/snapraid-diff.conf.
      await file('snapraid/omv-snapraid-example.conf');
      if (!await link('snapraid/omv-snapraid-example.conf', 'snapraid/array1.conf')) {
        markTestSkipped('this shell cannot make symbolic links');
        return;
      }
      await file('snapraid-diff.conf');
      expect(await detect(), '$etc/snapraid/omv-snapraid-example.conf');
    });

    test('a lone link is used', () async {
      await file('real-target.conf');
      if (!await link('real-target.conf', 'snapraid/array1.conf')) {
        markTestSkipped('this shell cannot make symbolic links');
        return;
      }
      expect(await detect(), '$etc/snapraid/array1.conf');
    });

    test('snapraid-diff.conf is not a configuration', () async {
      await file('snapraid-diff.conf');
      expect(await detect(), '$snapraidProblemMarker $snapraidNotConfigured');
    });

    test('several real files: the only omv-snapraid file wins', () async {
      await file('snapraid/omv-snapraid-example.conf');
      await file('snapraid/old.conf');
      expect(await detect(), '$etc/snapraid/omv-snapraid-example.conf');
    });

    test('several omv-snapraid files: the administrator chooses', () async {
      await file('snapraid/omv-snapraid-one.conf');
      await file('snapraid/omv-snapraid-two.conf');
      expect(await detect(), contains('Several SnapRAID configurations'));
    });

    test('the USB scan reads the same files, never snapraid-diff.conf', () async {
      await File('$etc/snapraid/omv-snapraid-example.conf')
          .writeAsString('data d1 /srv/dev-disk-by-uuid-real/\n');
      await File('$etc/snapraid-diff.conf')
          .writeAsString('data d9 /srv/dev-disk-by-uuid-decoy/\n');
      final result = await Process.run('sh', ['-c', usbScanScript(etc: etc)]);
      final out = '${result.stdout}';
      expect(out, contains('@@END'));
      expect(out, contains('dev-disk-by-uuid-real'));
      expect(out, isNot(contains('dev-disk-by-uuid-decoy')));
    });

    test('a chosen file that is gone is not replaced by another', () async {
      await file('snapraid.conf');
      expect(await detect('$etc/gone.conf'), contains('there is no file'));
    });

    test('the command of the administrator receives -c', () async {
      await file('snapraid.conf');
      // A program, as `command snapraid` skips shell functions.
      final bin = Directory('$etc/bin');
      await bin.create();
      final program = File('${bin.path}/snapraid');
      await program.writeAsString('#!/bin/sh\necho "\$@"\n');
      if (!Platform.isWindows) {
        await Process.run('chmod', ['+x', program.path]);
      }
      final result = await Process.run('sh', [
        '-c',
        'PATH="\$(cd \'$etc/bin\' && pwd):\$PATH"\n'
            '${snapraidCommand('snapraid diff; snapraid sync', '', etc: etc)}',
      ]);
      expect(result.exitCode, 0, reason: '${result.stderr}');
      expect('${result.stdout}'.trim().split('\n'), [
        '-c $etc/snapraid.conf diff',
        '-c $etc/snapraid.conf sync',
      ]);
    });

    test('without configuration the command does not run', () async {
      final result = await Process.run('sh', [
        '-c',
        snapraidCommand('snapraid sync', '', etc: etc),
      ]);
      expect(result.exitCode, 78);
      expect('${result.stderr}', contains(snapraidNotConfigured));
    });
  }, skip: _hasShell() ? false : 'no POSIX shell here');
}
