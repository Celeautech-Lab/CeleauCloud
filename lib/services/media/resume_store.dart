/// Where the playback of each video was left, kept on this device only.
library;

import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

class ResumeStore {
  ResumeStore(this._prefs, {DateTime Function()? now})
    : _now = now ?? DateTime.now;

  final SharedPreferences _prefs;
  final DateTime Function() _now;

  static const storageKey = 'player.positions.v1';

  /// The oldest ones are forgotten beyond this many films.
  static const maxEntries = 200;

  /// Nothing worth coming back to before this.
  static const minPosition = Duration(seconds: 30);

  /// The film is over when this little is left: 5 %, between 30 s and 5 min
  /// (the credits).
  static Duration tail(Duration duration) {
    final share = duration * 0.05;
    if (share < const Duration(seconds: 30)) return const Duration(seconds: 30);
    if (share > const Duration(minutes: 5)) return const Duration(minutes: 5);
    return share;
  }

  /// One key per account and file.
  static String key({
    required String server,
    required String username,
    required String path,
  }) => '$server|$username|$path';

  Map<String, Object?> _read() {
    final text = _prefs.getString(storageKey);
    if (text == null) return {};
    try {
      final json = jsonDecode(text);
      return json is Map<String, Object?> ? json : {};
    } on FormatException {
      return {};
    }
  }

  /// The saved position, or null. [size] is the size of the file now: another
  /// size means another file under the same name.
  Duration? position(String key, {int? size}) {
    final entry = _read()[key];
    if (entry is! Map) return null;
    final at = entry['p'];
    if (at is! int || entry['s'] != size) return null;
    return Duration(milliseconds: at);
  }

  /// Remembers [position], or forgets the film when it has barely started or is
  /// over. Does nothing while the [duration] is unknown.
  Future<void> save(
    String key, {
    required Duration position,
    required Duration duration,
    int? size,
  }) async {
    if (duration <= Duration.zero) return;
    final entries = _read();
    if (position < minPosition || position >= duration - tail(duration)) {
      if (entries.remove(key) == null) return;
    } else {
      entries[key] = {
        'p': position.inMilliseconds,
        's': size,
        't': _now().millisecondsSinceEpoch,
      };
      if (entries.length > maxEntries) {
        int when(String k) => switch (entries[k]) {
          {'t': final int t} => t,
          _ => 0,
        };
        final oldest = entries.keys.toList()..sort((a, b) => when(a) - when(b));
        for (final k in oldest.take(entries.length - maxEntries)) {
          entries.remove(k);
        }
      }
    }
    await _prefs.setString(storageKey, jsonEncode(entries));
  }
}
