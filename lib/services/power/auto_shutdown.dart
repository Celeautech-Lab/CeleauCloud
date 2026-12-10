/// The idle auto shutdown installed on the NAS (`server/nas/`). The app only
/// reads its state and changes the delay, over SSH, for administrators.
library;

const autoShutdownConfigPath = '/etc/celeau/autoshutdown.conf';

/// Readable without root: the configuration is world-readable.
const autoShutdownReadScript =
    '''
echo @@CONF; cat $autoShutdownConfigPath 2>/dev/null
echo @@TIMER; systemctl is-active celeau-autoshutdown.timer 2>/dev/null
echo @@STATUS; cat /run/celeau-autoshutdown/status 2>/dev/null
echo @@END''';

const autoShutdownMinMinutes = 5;
const autoShutdownMaxMinutes = 720;

/// Sets the delay, or turns the auto shutdown off with 0, and optionally the
/// test mode (`DRY_RUN`: log what would happen, never power off). Only the keys
/// it names are changed, every other line of the file stays. Runs as root.
String autoShutdownWriteCommand(int minutes, {bool? dryRun}) {
  if (minutes != 0 &&
      (minutes < autoShutdownMinMinutes || minutes > autoShutdownMaxMinutes)) {
    throw ArgumentError.value(minutes, 'minutes');
  }
  return _setKeys([
    if (minutes == 0) 'ENABLED=0' else 'ENABLED=1 IDLE_MINUTES=$minutes',
    if (dryRun != null) 'DRY_RUN=${dryRun ? 1 : 0}',
  ]);
}

/// Sets `KEY=value` pairs of the configuration file: the line of a key that
/// exists is replaced, a missing key is appended, every other line stays.
String _setKeys(List<String> pairs) {
  final values = pairs.join(' ');
  return 'c=$autoShutdownConfigPath; [ -f "\$c" ] || exit 3; '
      '[ -z "\$(tail -c1 "\$c")" ] || echo >> "\$c"; '
      'for kv in $values; do k=\${kv%%=*}; '
      'if grep -q "^\$k=" "\$c"; then sed -i "s/^\$k=.*/\$kv/" "\$c"; '
      'else printf "%s\\n" "\$kv" >> "\$c"; fi; done';
}

/// Turns the test mode on or off and leaves the delay and the switch alone.
String autoShutdownDryRunCommand(bool dryRun) =>
    _setKeys(['DRY_RUN=${dryRun ? 1 : 0}']);

class AutoShutdown {
  const AutoShutdown({
    required this.installed,
    this.running = false,
    this.enabled = false,
    this.minutes = 20,
    this.state = '',
    this.reasons = const [],
    this.remaining,
    this.dryRun = false,
  });

  /// The configuration file exists.
  final bool installed;

  /// The systemd timer is active.
  final bool running;
  final bool enabled;
  final int minutes;

  /// `idle`, `busy`, `disabled`, `poweroff`, or empty when unknown.
  final String state;
  final List<String> reasons;

  /// Time left, as of the last check on the NAS (at most a minute old).
  final Duration? remaining;

  /// Test mode: the script only logs what it would do.
  final bool dryRun;

  bool get active => installed && running && enabled;

  /// What members are told: the delay, or 0 when it never turns off.
  int get publishedMinutes => active ? minutes : 0;

  static const _reasonLabels = {
    'network': 'network traffic',
    'ssh': 'an open SSH session',
    'keepawake': 'the keep-awake file',
    'package-lock': 'a package operation',
    'starting': 'a recent start',
  };

  /// One line for the administrator.
  String get label => describe();

  /// [transfers] says whose transfer keeps the NAS on, by account folder
  /// (from the signals the apps leave): "Waiting: Marie is uploading".
  String describe({Map<String, String> transfers = const {}}) {
    if (!installed) return 'Auto shutdown is not installed on the NAS';
    if (!running) return 'Auto shutdown: its timer is not running';
    if (!enabled) return 'Disabled';
    final test = dryRun ? 'Test mode (dry run): ' : '';
    final left = ((remaining ?? Duration(minutes: minutes)).inSeconds / 60)
        .ceil();
    // Reading this over SSH counts as a session: say what happens after.
    if (state == 'busy' && reasons.length == 1 && reasons.single == 'ssh') {
      return '${test}auto shutdown in $minutes min once SSH sessions are '
          'closed (this app closes its own after 2 min idle)';
    }
    if (state == 'busy') {
      final transferReasons = [
        for (final r in reasons)
          if (r.startsWith('transfer:'))
            transfers[r.substring(9)] ?? 'a transfer of ${r.substring(9)}',
      ];
      final others = [
        for (final r in reasons)
          if (!r.startsWith('transfer:')) _reasonLabels[r] ?? r,
      ];
      if (transferReasons.isNotEmpty && others.isEmpty) {
        return '${test}Waiting: ${transferReasons.join(', ')}';
      }
      return '${test}Kept on by '
          '${[...transferReasons, ...others].join(', ')}';
    }
    return dryRun
        ? 'Test mode (dry run): would shut down in $left min'
        : 'Auto shutdown in $left min';
  }

  static AutoShutdown parse(String output) {
    final sections = <String, List<String>>{};
    var current = '';
    for (final raw in output.split('\n')) {
      final line = raw.trimRight();
      if (line.startsWith('@@')) {
        current = line.substring(2);
        sections[current] = [];
      } else if (line.isNotEmpty && current.isNotEmpty) {
        sections[current]!.add(line);
      }
    }
    Map<String, String> pairs(String name) => {
      for (final line in sections[name] ?? const <String>[])
        if (!line.startsWith('#') && line.contains('='))
          line.substring(0, line.indexOf('=')): line
              .substring(line.indexOf('=') + 1)
              .replaceAll('"', ''),
    };

    final conf = pairs('CONF');
    if (conf.isEmpty) return const AutoShutdown(installed: false);
    final status = pairs('STATUS');
    final minutes = int.tryParse(conf['IDLE_MINUTES'] ?? '') ?? 20;
    final seconds = int.tryParse(status['remaining_seconds'] ?? '');
    return AutoShutdown(
      installed: true,
      running: sections['TIMER']?.contains('active') ?? false,
      enabled: (conf['ENABLED'] ?? '1') == '1' && minutes > 0,
      dryRun: conf['DRY_RUN'] == '1',
      minutes: minutes,
      state: status['state'] ?? '',
      reasons: (status['reasons'] ?? '')
          .split(' ')
          .where((r) => r.isNotEmpty)
          .toList(),
      remaining: seconds == null || status['state'] == 'disabled'
          ? null
          : Duration(seconds: seconds),
    );
  }
}
