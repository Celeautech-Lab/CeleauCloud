/// Small, dependency-free formatting helpers.
library;

const _units = ['B', 'KB', 'MB', 'GB', 'TB', 'PB'];

/// 1536 -> "1.5 KB" (binary multiples, the way `df -h` and `free -h` show them).
String formatBytes(num? bytes, {int decimals = 1}) {
  if (bytes == null || bytes < 0) return '—';
  var value = bytes.toDouble();
  var unit = 0;
  while (value >= 1024 && unit < _units.length - 1) {
    value /= 1024;
    unit++;
  }
  final digits = unit == 0 ? 0 : decimals;
  return '${value.toStringAsFixed(digits)} ${_units[unit]}';
}

/// 93784 s -> "1d 2h 3m".
String formatUptime(Duration d) {
  final days = d.inDays;
  final hours = d.inHours % 24;
  final minutes = d.inMinutes % 60;
  if (days > 0) return '${days}d ${hours}h ${minutes}m';
  if (hours > 0) return '${hours}h ${minutes}m';
  return '${minutes}m';
}

String formatPercent(double? value, {int decimals = 0}) =>
    value == null ? '—' : '${value.toStringAsFixed(decimals)}%';

String _two(int v) => v.toString().padLeft(2, '0');

/// 2026-12-07 11:46:02
String formatDateTime(DateTime t, {bool seconds = true}) {
  final date = '${t.year}-${_two(t.month)}-${_two(t.day)}';
  final time = seconds
      ? '${_two(t.hour)}:${_two(t.minute)}:${_two(t.second)}'
      : '${_two(t.hour)}:${_two(t.minute)}';
  return '$date $time';
}

/// 11:46:02
String formatTime(DateTime t) =>
    '${_two(t.hour)}:${_two(t.minute)}:${_two(t.second)}';

/// "just now", "5 min ago", "2 h ago", or a date.
String formatRelative(DateTime t, {DateTime? now}) {
  final diff = (now ?? DateTime.now()).difference(t);
  if (diff.inSeconds < 10) return 'just now';
  if (diff.inMinutes < 1) return '${diff.inSeconds} s ago';
  if (diff.inHours < 1) return '${diff.inMinutes} min ago';
  if (diff.inDays < 1) return '${diff.inHours} h ago';
  return formatDateTime(t, seconds: false);
}

/// 20261207-114602, safe in file names.
String fileStamp(DateTime t) =>
    '${t.year}${_two(t.month)}${_two(t.day)}-${_two(t.hour)}${_two(t.minute)}${_two(t.second)}';

String formatHourMinute(int hour, int minute) => '${_two(hour)}:${_two(minute)}';
