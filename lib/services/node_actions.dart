import 'dart:async';

import '../core/utils/shell.dart';
import '../data/models/app_settings.dart';
import '../data/models/log_entry.dart';
import '../data/models/node.dart';
import 'cron/crontab.dart';
import 'parity/synchro_log.dart';
import 'snapraid/snapraid_config.dart';
import 'snapraid/snapraid_status.dart';
import 'ssh/remote_command.dart';
import 'ssh/ssh_errors.dart';
import 'ssh/ssh_service.dart';

enum PowerAction {
  reboot('Reboot', 'systemctl reboot'),
  shutdown('Shutdown', 'systemctl poweroff');

  const PowerAction(this.label, this.command);
  final String label;
  final String command;
}

class ConfigurationMissing implements Exception {
  const ConfigurationMissing(this.message);
  final String message;
  @override
  String toString() => message;
}

/// Power, update and SnapRAID operations on the two nodes. Waking the NAS is
/// not here: every role uses the wake service (`services/wake`).
class NodeActions {
  NodeActions({required this.ssh, required this.settings, required this.log});

  final SshService ssh;
  final AppSettings Function() settings;
  final ActivitySink log;

  /// Runs a script whether or not it has the executable bit.
  static String scriptCommand(String path) {
    final q = shPath(path);
    return 'if [ -x $q ]; then $q; else bash $q; fi';
  }

  String _require(String value, String what) {
    if (value.trim().isEmpty) {
      throw ConfigurationMissing(
        'Set the $what first: Dashboard > menu of the Raspberry Pi > '
        'Sync script.',
      );
    }
    return value.trim();
  }

  // --- Power -----------------------------------------------------------------

  /// Reboots or shuts down [node]. The command is detached with a short delay
  /// so the SSH call returns before the network goes down.
  Future<void> power(NodeKind node, PowerAction action) async {
    final command = "nohup sh -c 'sleep 2; ${action.command}' >/dev/null 2>&1 &";
    try {
      final result = await ssh.runAsRoot(
        node,
        command,
        timeout: const Duration(seconds: 20),
      );
      if (!result.ok) throw CommandFailedError(result.exitCode, result.output);
    } catch (e) {
      log(
        LogLevel.error,
        LogCategory.power,
        '${action.label} of the ${node.label} failed: ${describeError(e)}',
      );
      rethrow;
    }
    log(LogLevel.info, LogCategory.power, '${action.label} requested on the ${node.label}');
    Timer(const Duration(seconds: 3), () => ssh.disconnect(node));
  }

  // --- Updates -------------------------------------------------------------------

  Future<LiveCommand> startUpdate(NodeKind node) {
    log(LogLevel.info, LogCategory.system, 'System update started on the ${node.label}');
    return ssh.streamAsRoot(node, settings().updateCommand);
  }

  // --- SnapRAID -------------------------------------------------------------------

  Future<LiveCommand> startExpressSync() {
    final s = settings();
    final command = snapraidCommand(
      s.expressSyncCommand.trim().isEmpty
          ? DefaultCommands.expressSync
          : s.expressSyncCommand.trim(),
      s.snapraidConfigPath,
    );
    // The command itself is user-defined: it is never written to the log.
    log(LogLevel.info, LogCategory.snapraid, 'Express sync started on the NAS');
    return _streamOnNas(command);
  }

  Future<LiveCommand> _streamOnNas(String command) {
    return settings().expressSyncUseSudo
        ? ssh.streamAsRoot(NodeKind.nas, command)
        // `sh`, whatever the login shell of the user.
        : ssh.stream(NodeKind.nas, 'sh -c ${shQuote(command)}');
  }

  /// `snapraid --force-empty sync`: only for an administrator who has read the
  /// warning of SnapRAID and checked that the data disks are mounted.
  Future<LiveCommand> startForceSync() {
    log(
      LogLevel.info,
      LogCategory.snapraid,
      'Force sync (--force-empty) started on the NAS by the administrator',
    );
    return _streamOnNas(
      snapraidCommand(forceSyncCommand, settings().snapraidConfigPath),
    );
  }

  /// A small scrub: 5% of the array, blocks not checked for 10 days at least.
  Future<LiveCommand> startScrub() {
    log(LogLevel.info, LogCategory.snapraid, 'Scrub started on the NAS');
    return _streamOnNas(
      snapraidCommand(scrubNowCommand, settings().snapraidConfigPath),
    );
  }

  /// Whether the data disks of the SnapRAID configuration are mounted.
  Future<List<DataDiskMount>> readDataDiskMounts() async {
    final result = await ssh.runAsRoot(
      NodeKind.nas,
      dataDiskMountsScript(settings().snapraidConfigPath),
      timeout: const Duration(seconds: 30),
    );
    try {
      return parseDataDiskMounts(result.stdout);
    } on FormatException catch (e) {
      throw ConfigurationMissing(e.message);
    }
  }

  /// The scrub lines of `snapraid status`; null when SnapRAID says nothing.
  Future<ScrubStatus?> readScrubStatus() async {
    final result = await ssh.runAsRoot(
      NodeKind.nas,
      snapraidStatusScript(settings().snapraidConfigPath),
      timeout: const Duration(minutes: 2),
    );
    final out = result.stdout;
    final problem = out
        .split('\n')
        .where((l) => l.startsWith(snapraidProblemMarker))
        .firstOrNull;
    if (problem != null) {
      throw ConfigurationMissing(
        problem.substring(snapraidProblemMarker.length).trim(),
      );
    }
    if (!out.contains('@@EXIT:')) {
      throw CommandFailedError(result.exitCode, result.output);
    }
    return parseScrubStatus(out);
  }

  /// The runs of the night journal of the Pi, with the Pi's UTC offset.
  Future<({List<SynchroRun> runs, PiClock clock})> readSynchro({
    int lines = 2000,
  }) async {
    final text = await readSyncLog(lines: lines);
    final zone = await ssh.run(NodeKind.pi, 'date +%z');
    final clock = (zone.ok ? PiClock.parse(zone.stdout) : null) ??
        PiClock(DateTime.now().timeZoneOffset);
    return (runs: parseSynchroLog(text), clock: clock);
  }

  /// Starts the Pi's sync script in the background (it survives the app being
  /// closed); its output goes to the sync log.
  Future<void> runPiSyncScriptDetached() async {
    final s = settings();
    final path = _require(s.syncScriptPath, 'SnapRAID sync script path');
    final command = detached(
      scriptCommand(path),
      logFile: s.syncLogPath.trim().isEmpty ? null : s.syncLogPath,
    );
    final result = await ssh.runMaybeRoot(
      NodeKind.pi,
      command,
      asRoot: s.piScriptsUseSudo,
    );
    if (!result.ok) {
      log(LogLevel.error, LogCategory.snapraid, 'Could not start the Pi sync script');
      throw CommandFailedError(result.exitCode, result.output);
    }
    log(LogLevel.info, LogCategory.snapraid, 'Pi sync script started in the background');
  }

  /// Last [lines] lines of the sync log on the Pi.
  Future<String> readSyncLog({int? lines}) async {
    final s = settings();
    final path = _require(s.syncLogPath, 'path of synchro.log');
    final n = lines ?? s.syncLogLines;
    final q = shPath(path);
    final command = n <= 0 ? 'cat -- $q' : 'tail -n $n -- $q';
    final result = await ssh.runMaybeRoot(
      NodeKind.pi,
      command,
      asRoot: s.piScriptsUseSudo,
      timeout: const Duration(seconds: 40),
    );
    if (!result.ok) throw CommandFailedError(result.exitCode, result.output);
    return result.stdout;
  }

  // --- Crontab ---------------------------------------------------------------------

  Future<Crontab> readCrontab() async {
    final s = settings();
    final result = await ssh.runMaybeRoot(
      NodeKind.pi,
      'crontab -l',
      asRoot: s.cronUseRootCrontab,
    );
    if (!result.ok) {
      // "no crontab for <user>" is not an error: the crontab is empty.
      if (result.output.toLowerCase().contains('no crontab')) {
        return Crontab(const []);
      }
      throw CommandFailedError(result.exitCode, result.output);
    }
    return Crontab.parse(result.stdout);
  }

  Future<void> writeCrontab(Crontab crontab, {required String summary}) async {
    final s = settings();
    final text = crontab.toText();
    if (!s.cronUseRootCrontab) {
      await ssh.runChecked(NodeKind.pi, 'crontab -', stdin: text);
    } else {
      // stdin is reserved for the sudo password, so the new crontab goes
      // through a private temporary file first.
      final tmp = (await ssh.runChecked(
        NodeKind.pi,
        r'f=$(mktemp) && cat > "$f" && echo "$f"',
        stdin: text,
      )).trim();
      final q = shQuote(tmp);
      final result = await ssh.runAsRoot(
        NodeKind.pi,
        'crontab $q; rc=\$?; rm -f $q; exit \$rc',
      );
      if (!result.ok) {
        await ssh.run(NodeKind.pi, 'rm -f $q');
        throw CommandFailedError(result.exitCode, result.output);
      }
    }
    log(LogLevel.info, LogCategory.snapraid, 'Crontab updated on the Pi: $summary');
  }
}
