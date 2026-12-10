import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data/models/app_settings.dart';
import '../data/models/log_entry.dart';
import '../services/logging/log_sanitizer.dart';
import '../services/ssh/ssh_service.dart';
import 'core_providers.dart';
import 'settings_provider.dart';

/// Activity log, oldest entry first.
final activityLogProvider =
    NotifierProvider<ActivityLogNotifier, List<LogEntry>>(
      ActivityLogNotifier.new,
    );

/// A plain function services can call without knowing about Riverpod.
final activitySinkProvider = Provider<ActivitySink>((ref) {
  return (level, category, message) =>
      ref.read(activityLogProvider.notifier).add(level, category, message);
});

class ActivityLogNotifier extends Notifier<List<LogEntry>> {
  int _appendsSinceRewrite = 0;

  @override
  List<LogEntry> build() {
    final store = ref.read(logFileStoreProvider);
    final settings = ref.read(settingsProvider);
    final initial = store.initialEntries;
    final pruned = _prune(initial, settings);
    if (pruned.length != initial.length) unawaited(store.rewrite(pruned));
    return pruned;
  }

  void info(LogCategory category, String message) =>
      add(LogLevel.info, category, message);

  void error(LogCategory category, String message) =>
      add(LogLevel.error, category, message);

  void add(LogLevel level, LogCategory category, String message) {
    final settings = ref.read(settingsProvider);
    if (!settings.loggingEnabled) return;
    final entry = LogEntry(
      time: DateTime.now(),
      level: level,
      category: category,
      message: LogSanitizer.clean(message),
    );
    // Deferred so that logging from inside another provider's build never
    // modifies this provider synchronously.
    scheduleMicrotask(() {
      if (!ref.mounted) return;
      state = [...state, entry];
      final store = ref.read(logFileStoreProvider);
      _appendsSinceRewrite++;
      if (state.length > settings.logMaxEntries ||
          _appendsSinceRewrite >= 100) {
        _appendsSinceRewrite = 0;
        state = _prune(state, settings);
        unawaited(store.rewrite(state));
      } else {
        unawaited(store.append(entry));
      }
    });
  }

  /// Applies the retention settings now (after they changed).
  Future<void> applyRetention() async {
    final pruned = _prune(state, ref.read(settingsProvider));
    if (pruned.length != state.length) {
      state = pruned;
      await ref.read(logFileStoreProvider).rewrite(pruned);
    }
  }

  /// Deletes the entries of one journal, or all of them.
  Future<void> clear({LogJournal? journal}) async {
    state = journal == null
        ? const []
        : [
            for (final e in state)
              if (!journal.holds(e.category)) e,
          ];
    await ref.read(logFileStoreProvider).rewrite(state);
  }

  static List<LogEntry> _prune(List<LogEntry> entries, AppSettings s) {
    var result = entries;
    if (s.logRetentionDays > 0) {
      final cutoff = DateTime.now().subtract(
        Duration(days: s.logRetentionDays),
      );
      result = result.where((e) => e.time.isAfter(cutoff)).toList();
    }
    if (s.logMaxEntries > 0 && result.length > s.logMaxEntries) {
      result = result.sublist(result.length - s.logMaxEntries);
    }
    return result;
  }
}
