import 'package:celeau_cloud/services/cron/crontab.dart';
import 'package:flutter_test/flutter_test.dart';

const _crontab = '''
# Edit this file to introduce tasks to be run by cron.
# m h  dom mon dow   command
SHELL=/bin/bash
MAILTO=""
30 3 * * * /home/pi/scripts/snapraid_sync.sh >> /home/pi/scripts/night_sync.log 2>&1
#0 12 * * 0 /home/pi/scripts/snapraid_sync.sh
@reboot /home/pi/scripts/boot.sh
''';

void main() {
  group('CronSchedule', () {
    test('parses fields and macros', () {
      expect(CronSchedule.tryParse('30 3 * * *')!.expression, '30 3 * * *');
      expect(CronSchedule.tryParse('@daily')!.expression, '0 0 * * *');
      expect(CronSchedule.tryParse('30 3 * *'), isNull);
      expect(CronSchedule.tryParse('30 3 * * * *'), isNull);
      expect(CronSchedule.tryParse('a;b 3 * * *'), isNull);
    });

    test('detects presets and describes them', () {
      expect(CronSchedule.daily(3, 30).frequency, CronFrequency.daily);
      expect(CronSchedule.daily(3, 30).describe(), 'Every day at 03:30');
      expect(CronSchedule.weekly(0, 2, 5).describe(), 'Every Sunday at 02:05');
      expect(CronSchedule.weekly(7, 2, 5).weekdayValue, 0);
      expect(CronSchedule.everyNHours(6, 15).expression, '15 */6 * * *');
      expect(CronSchedule.everyNHours(6, 15).describe(), 'Every 6 hours at minute 15');
      expect(CronSchedule.monthly(1, 4, 0).describe(), 'On day 1 of every month at 04:00');
      expect(CronSchedule.tryParse('0 3 1-5 * 1')!.frequency, CronFrequency.custom);
    });
  });

  group('Crontab', () {
    test('finds enabled and disabled jobs of the sync script', () {
      final tab = Crontab.parse(_crontab);
      final jobs = tab.jobsMatching('/home/pi/scripts/snapraid_sync.sh');
      expect(jobs.length, 2);
      expect(jobs[0].enabled, isTrue);
      expect(jobs[0].schedule.describe(), 'Every day at 03:30');
      expect(jobs[1].enabled, isFalse);
      expect(jobs[1].schedule.frequency, CronFrequency.weekly);
      expect(tab.jobsMatching(''), isEmpty);
    });

    test('replaces a job in place and keeps everything else', () {
      final tab = Crontab.parse(_crontab);
      final job = tab.jobsMatching('snapraid_sync.sh').first;
      final updated = tab.withJob(
        CronJob(
          lineIndex: job.lineIndex,
          enabled: true,
          schedule: CronSchedule.daily(4, 45),
          command: job.command,
        ),
        existing: job,
      );
      final text = updated.toText();
      expect(text, contains('45 4 * * * /home/pi/scripts/snapraid_sync.sh >> /home/pi/scripts/night_sync.log 2>&1'));
      expect(text, isNot(contains('30 3 * * *')));
      expect(text, contains('MAILTO=""'));
      expect(text, contains('@reboot /home/pi/scripts/boot.sh'));
      expect(text.endsWith('\n'), isTrue);
      expect(updated.lines.length, tab.lines.length);
    });

    test('appends a new job and can disable one', () {
      final tab = Crontab.parse('');
      final added = tab.withJob(
        CronJob(lineIndex: -1, enabled: false, schedule: CronSchedule.daily(1, 0), command: '/x.sh'),
      );
      expect(added.toText(), '# 0 1 * * * /x.sh\n');
      final job = added.jobsMatching('/x.sh').single;
      expect(job.enabled, isFalse);
      expect(added.without(job).toText(), '');
    });
  });
}
