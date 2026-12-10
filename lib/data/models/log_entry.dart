import '../../core/utils/format.dart';

enum LogLevel { info, error }

enum LogCategory {
  app('App'),
  security('Security'),
  connection('Connection'),
  files('Cloud'),
  usb('USB'),
  snapraid('SnapRAID'),
  power('Power'),
  system('System'),
  terminal('Terminal');

  const LogCategory(this.label);
  final String label;
}

/// The two journals of the Logs page. The app log is about the app itself
/// (start, lock, settings, connections); the activity log is what was done on
/// the cloud and the NAS (files, USB, syncs, power, updates, consoles).
enum LogJournal {
  app('App logs', {
    LogCategory.app,
    LogCategory.security,
    LogCategory.connection,
  }),
  activity('Activity logs', {
    LogCategory.files,
    LogCategory.usb,
    LogCategory.snapraid,
    LogCategory.power,
    LogCategory.system,
    LogCategory.terminal,
  });

  const LogJournal(this.label, this.categories);

  final String label;
  final Set<LogCategory> categories;

  bool holds(LogCategory category) => categories.contains(category);

  /// The journal an entry of [category] belongs to.
  static LogJournal of(LogCategory category) =>
      values.firstWhere((j) => j.holds(category));
}

/// One line of the in-app log.
class LogEntry {
  const LogEntry({
    required this.time,
    required this.level,
    required this.category,
    required this.message,
  });

  final DateTime time;
  final LogLevel level;
  final LogCategory category;
  final String message;

  bool get isError => level == LogLevel.error;

  Map<String, Object?> toJson() => {
    't': time.toIso8601String(),
    'l': level.name,
    'c': category.name,
    'm': message,
  };

  static LogEntry? tryFromJson(Map<String, Object?> json) {
    final time = DateTime.tryParse(json['t'] as String? ?? '');
    final message = json['m'];
    if (time == null || message is! String) return null;
    return LogEntry(
      time: time,
      level: LogLevel.values.firstWhere(
        (l) => l.name == json['l'],
        orElse: () => LogLevel.info,
      ),
      category: LogCategory.values.firstWhere(
        (c) => c.name == json['c'],
        orElse: () => LogCategory.app,
      ),
      message: message,
    );
  }

  /// `[2026-12-07 11:46:02] INFO  [Files] Uploaded ...`
  String toLine() {
    final level = this.level.name.toUpperCase().padRight(5);
    return '[${formatDateTime(time)}] $level [${category.label}] $message';
  }
}
