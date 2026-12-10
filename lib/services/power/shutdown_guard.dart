/// Before an administrator shuts the NAS down by hand: who is transferring?
library;

import '../activity/transfer_activity.dart';

/// Network traffic above this, with no signal from any app, is worth a
/// warning (the web interface of FileBrowser, a copy from another machine…).
const heavyNetworkBytesPerSecond = 1 << 20;

/// How long nothing may be transferring before "shut down when transfers
/// finish" goes ahead.
const shutdownQuietPeriod = Duration(minutes: 2);

/// Bytes per second received and sent by the physical interfaces of the NAS,
/// measured over two seconds. Read only, no root.
const networkRateScript = r'''
total() {
  t=0
  for d in /sys/class/net/*; do
    [ -e "$d/device" ] || continue
    r=$(cat "$d/statistics/rx_bytes" 2>/dev/null) || continue
    x=$(cat "$d/statistics/tx_bytes" 2>/dev/null) || continue
    t=$((t + r + x))
  done
  echo "$t"
}
a=$(total); sleep 2; b=$(total)
echo "@@RATE $(( (b - a) / 2 ))"
''';

/// The rate printed by [networkRateScript], or null when it could not be read.
int? parseNetworkRate(String output) {
  final m = RegExp(r'^@@RATE (-?\d+)\s*$', multiLine: true).firstMatch(output);
  if (m == null) return null;
  final rate = int.parse(m[1]!);
  return rate < 0 ? null : rate;
}

/// What the administrator is told before powering the NAS off.
class ShutdownCheck {
  const ShutdownCheck({
    this.transfers = const [],
    this.bytesPerSecond,
    this.problem,
  });

  /// Transfers the apps signalled.
  final List<ActiveTransfer> transfers;

  /// Null when the traffic could not be measured.
  final int? bytesPerSecond;

  /// What could not be checked, in words, or null.
  final String? problem;

  bool get hasSignals => transfers.isNotEmpty;

  /// Heavy traffic nobody signalled.
  bool get unknownTraffic =>
      !hasSignals && (bytesPerSecond ?? 0) >= heavyNetworkBytesPerSecond;

  bool get busy => hasSignals || unknownTraffic;

  /// One sentence per signalled transfer, or about the unexplained traffic.
  List<String> messages({
    required String Function(num bytes) formatBytes,
  }) => [
    for (final t in transfers) t.activity.describe(formatBytes: formatBytes),
    if (unknownTraffic)
      'Heavy network activity (${formatBytes(bytesPerSecond!)}/s) from an '
          'unknown source (web interface?).',
  ];
}

/// Decides, scan after scan, when the NAS has been quiet for long enough.
class QuietTracker {
  QuietTracker({this.quiet = shutdownQuietPeriod});

  final Duration quiet;
  DateTime? _since;

  /// Feeds one scan. Returns the time left before the NAS counts as quiet, or
  /// null while something is still transferring (which also restarts the
  /// count).
  Duration? scan({required bool busy, required DateTime now}) {
    if (busy) {
      _since = null;
      return null;
    }
    _since ??= now;
    final left = quiet - now.difference(_since!);
    return left.isNegative ? Duration.zero : left;
  }
}
