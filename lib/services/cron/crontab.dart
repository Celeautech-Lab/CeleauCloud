/// Pure-Dart crontab model used by the SnapRAID schedule editor.
library;

import '../../core/utils/format.dart';

const weekdayNames = [
  'Sunday',
  'Monday',
  'Tuesday',
  'Wednesday',
  'Thursday',
  'Friday',
  'Saturday',
];

enum CronFrequency {
  daily('Every day'),
  weekly('Every week'),
  everyNHours('Every N hours'),
  monthly('Every month'),
  custom('Custom expression');

  const CronFrequency(this.label);
  final String label;
}

/// The 5 time fields of a crontab line.
class CronSchedule {
  const CronSchedule(
    this.minute,
    this.hour,
    this.dayOfMonth,
    this.month,
    this.dayOfWeek,
  );

  final String minute;
  final String hour;
  final String dayOfMonth;
  final String month;
  final String dayOfWeek;

  static const _macros = {
    '@yearly': CronSchedule('0', '0', '1', '1', '*'),
    '@annually': CronSchedule('0', '0', '1', '1', '*'),
    '@monthly': CronSchedule('0', '0', '1', '*', '*'),
    '@weekly': CronSchedule('0', '0', '*', '*', '0'),
    '@daily': CronSchedule('0', '0', '*', '*', '*'),
    '@midnight': CronSchedule('0', '0', '*', '*', '*'),
    '@hourly': CronSchedule('0', '*', '*', '*', '*'),
  };

  static final _field = RegExp(r'^[0-9A-Za-z*/,\-]+$');

  factory CronSchedule.daily(int hour, int minute) =>
      CronSchedule('$minute', '$hour', '*', '*', '*');

  factory CronSchedule.weekly(int weekday, int hour, int minute) =>
      CronSchedule('$minute', '$hour', '*', '*', '$weekday');

  factory CronSchedule.everyNHours(int hours, int minute) =>
      CronSchedule('$minute', hours <= 1 ? '*' : '*/$hours', '*', '*', '*');

  factory CronSchedule.monthly(int day, int hour, int minute) =>
      CronSchedule('$minute', '$hour', '$day', '*', '*');

  /// Parses "30 3 * * *" or a macro such as "@daily". Returns null when the
  /// expression is not valid.
  static CronSchedule? tryParse(String expression) {
    final text = expression.trim();
    if (_macros.containsKey(text)) return _macros[text];
    final parts = text.split(RegExp(r'\s+'));
    if (parts.length != 5 || !parts.every(_field.hasMatch)) return null;
    return CronSchedule(parts[0], parts[1], parts[2], parts[3], parts[4]);
  }

  String get expression => '$minute $hour $dayOfMonth $month $dayOfWeek';

  int? get _minute => int.tryParse(minute);
  int? get _hour => int.tryParse(hour);

  /// Which preset of the editor matches this schedule.
  CronFrequency get frequency {
    final m = _minute;
    final h = _hour;
    if (m != null && month == '*') {
      if (h != null && dayOfMonth == '*' && dayOfWeek == '*') {
        return CronFrequency.daily;
      }
      if (h != null && dayOfMonth == '*' && int.tryParse(dayOfWeek) != null) {
        return CronFrequency.weekly;
      }
      if (h != null && int.tryParse(dayOfMonth) != null && dayOfWeek == '*') {
        return CronFrequency.monthly;
      }
      if (dayOfMonth == '*' && dayOfWeek == '*' &&
          (hour == '*' || RegExp(r'^\*/\d+$').hasMatch(hour))) {
        return CronFrequency.everyNHours;
      }
    }
    return CronFrequency.custom;
  }

  int get hourValue => _hour ?? 0;
  int get minuteValue => _minute ?? 0;
  int get weekdayValue => (int.tryParse(dayOfWeek) ?? 0) % 7;
  int get dayOfMonthValue => int.tryParse(dayOfMonth) ?? 1;
  int get everyHoursValue =>
      hour == '*' ? 1 : int.tryParse(hour.replaceFirst('*/', '')) ?? 1;

  /// Human readable description, e.g. "Every day at 03:30".
  String describe() {
    final time = formatHourMinute(hourValue, minuteValue);
    return switch (frequency) {
      CronFrequency.daily => 'Every day at $time',
      CronFrequency.weekly => 'Every ${weekdayNames[weekdayValue]} at $time',
      CronFrequency.monthly => 'On day $dayOfMonthValue of every month at $time',
      CronFrequency.everyNHours =>
        everyHoursValue == 1
            ? 'Every hour at minute $minuteValue'
            : 'Every $everyHoursValue hours at minute $minuteValue',
      CronFrequency.custom => 'Custom schedule ($expression)',
    };
  }

  @override
  bool operator ==(Object other) =>
      other is CronSchedule && other.expression == expression;

  @override
  int get hashCode => expression.hashCode;
}

/// A job line of a crontab, possibly commented out (disabled).
class CronJob {
  const CronJob({
    required this.lineIndex,
    required this.enabled,
    required this.schedule,
    required this.command,
  });

  final int lineIndex;
  final bool enabled;
  final CronSchedule schedule;
  final String command;

  String toLine() =>
      '${enabled ? '' : '# '}${schedule.expression} $command';

  /// Parses a crontab line; [allowDisabled] also accepts `# m h dom mon dow cmd`.
  static CronJob? tryParse(String line, int index, {bool allowDisabled = true}) {
    var text = line.trim();
    var enabled = true;
    if (text.startsWith('#')) {
      if (!allowDisabled) return null;
      enabled = false;
      text = text.replaceFirst(RegExp(r'^#+\s*'), '');
    }
    if (text.isEmpty) return null;
    if (text.startsWith('@')) {
      final m = RegExp(r'^(@\w+)\s+(.+)$').firstMatch(text);
      final schedule = m == null ? null : CronSchedule.tryParse(m[1]!);
      if (schedule == null) return null;
      return CronJob(
        lineIndex: index,
        enabled: enabled,
        schedule: schedule,
        command: m![2]!.trim(),
      );
    }
    final m = RegExp(r'^(\S+)\s+(\S+)\s+(\S+)\s+(\S+)\s+(\S+)\s+(.+)$')
        .firstMatch(text);
    if (m == null) return null;
    final schedule = CronSchedule.tryParse(
      '${m[1]} ${m[2]} ${m[3]} ${m[4]} ${m[5]}',
    );
    if (schedule == null) return null;
    return CronJob(
      lineIndex: index,
      enabled: enabled,
      schedule: schedule,
      command: m[6]!.trim(),
    );
  }
}

/// A whole crontab, edited line by line so comments and environment
/// variables are preserved exactly.
class Crontab {
  Crontab(List<String> lines) : lines = List.unmodifiable(lines);

  factory Crontab.parse(String text) {
    final normalized = text.replaceAll('\r\n', '\n');
    final lines = normalized.split('\n');
    while (lines.isNotEmpty && lines.last.trim().isEmpty) {
      lines.removeLast();
    }
    return Crontab(lines);
  }

  final List<String> lines;

  /// Jobs (enabled or disabled) whose command mentions [needle], typically
  /// the path of the sync script.
  List<CronJob> jobsMatching(String needle) {
    final n = needle.trim();
    if (n.isEmpty) return const [];
    final result = <CronJob>[];
    for (var i = 0; i < lines.length; i++) {
      final job = CronJob.tryParse(lines[i], i);
      if (job != null && job.command.contains(n)) result.add(job);
    }
    return result;
  }

  /// Returns a new crontab where [existing] is replaced by [job] (or [job]
  /// is appended when [existing] is null).
  Crontab withJob(CronJob job, {CronJob? existing}) {
    final copy = [...lines];
    if (existing != null && existing.lineIndex < copy.length) {
      copy[existing.lineIndex] = job.toLine();
    } else {
      copy.add(job.toLine());
    }
    return Crontab(copy);
  }

  Crontab without(CronJob job) {
    final copy = [...lines]..removeAt(job.lineIndex);
    return Crontab(copy);
  }

  /// Crontab text, always ending with a newline (cron ignores a last line
  /// without one).
  String toText() => lines.isEmpty ? '' : '${lines.join('\n')}\n';
}
