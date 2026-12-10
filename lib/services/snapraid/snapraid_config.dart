/// Which SnapRAID configuration file the NAS uses. OpenMediaVault does not
/// write `/etc/snapraid.conf`, so every SnapRAID command of the app passes
/// `-c <file>`.
library;

import '../../core/utils/shell.dart';

const snapraidNotConfigured = 'SnapRAID is not configured on the NAS';

/// Marks, in the output of a script, why no configuration can be used.
const snapraidProblemMarker = 'SNAPRAID_PROBLEM';

/// Sets `$snapraid_conf` to [configured] (the choice of the administrator), or
/// else `/etc/snapraid.conf`, or else the file of `/etc/snapraid/*.conf`. When
/// none applies it stays empty and `$snapraid_problem` says why.
///
/// A link and its target are one file (OpenMediaVault writes
/// `omv-snapraid-<id>.conf` and links `array1.conf` to it): files are compared
/// by their real path. If several real files remain, the only
/// `omv-snapraid-*.conf` is preferred; otherwise the administrator chooses.
/// `/etc/snapraid-diff.conf` is not a SnapRAID configuration and is never read.
String snapraidResolveScript(String configured, {String etc = '/etc'}) {
  final own = configured.trim();
  return '''
snapraid_conf=''
snapraid_problem=${shQuote(snapraidNotConfigured)}
configured=${shQuote(own)}
etc=${shQuote(etc)}
if [ -n "\$configured" ]; then
  if [ -f "\$configured" ]; then
    snapraid_conf=\$configured
  else
    snapraid_problem="$snapraidNotConfigured: there is no file \$configured"
  fi
elif [ -f "\$etc/snapraid.conf" ]; then
  snapraid_conf=\$etc/snapraid.conf
else
  snapraid_keys=''
  set --
  for snapraid_pass in file link; do
    for snapraid_f in "\$etc"/snapraid/*.conf; do
      [ -f "\$snapraid_f" ] || continue
      if [ -L "\$snapraid_f" ]; then
        [ "\$snapraid_pass" = link ] || continue
      else
        [ "\$snapraid_pass" = file ] || continue
      fi
      snapraid_key=\$(readlink -f -- "\$snapraid_f" 2>/dev/null) || snapraid_key=''
      [ -n "\$snapraid_key" ] || snapraid_key=\$snapraid_f
      case "
\$snapraid_keys
" in
        *"
\$snapraid_key
"*) continue ;;
      esac
      snapraid_keys="\$snapraid_keys
\$snapraid_key"
      set -- "\$@" "\$snapraid_f"
    done
  done
  if [ "\$#" -eq 1 ]; then
    snapraid_conf=\$1
  elif [ "\$#" -gt 1 ]; then
    snapraid_omv=''
    snapraid_n=0
    for snapraid_f in "\$@"; do
      case "\${snapraid_f##*/}" in
        omv-snapraid-*.conf) snapraid_omv=\$snapraid_f; snapraid_n=\$((snapraid_n + 1)) ;;
      esac
    done
    if [ "\$snapraid_n" -eq 1 ]; then
      snapraid_conf=\$snapraid_omv
    else
      snapraid_problem="Several SnapRAID configurations in \$etc/snapraid: choose one on the SnapRAID page"
    fi
  fi
fi
''';
}

/// `snapraid` invoked as a command of its own: not a path, not a part of
/// another name.
final _invocation = RegExp(r'(^|[;&|(]\s*)snapraid(\s|$)', multiLine: true);
final _explicitConfig = RegExp(r'(^|\s)(-c|--conf)(\s|=|$)');

/// The command of the administrator, with the configuration passed to every
/// `snapraid` it invokes. A command that does not invoke it by name (a script),
/// or that already chooses a configuration, runs unchanged.
String snapraidCommand(
  String command,
  String configured, {
  String etc = '/etc',
}) {
  if (!_invocation.hasMatch(command) || _explicitConfig.hasMatch(command)) {
    return command;
  }
  return '''
${snapraidResolveScript(configured, etc: etc)}if [ -z "\$snapraid_conf" ]; then
  echo "\$snapraid_problem" >&2
  exit 78
fi
snapraid() { command snapraid -c "\$snapraid_conf" "\$@"; }
$command''';
}

/// Prints the file that would be used, or the problem.
String snapraidDetectScript(String configured, {String etc = '/etc'}) =>
    '''
${snapraidResolveScript(configured, etc: etc)}if [ -n "\$snapraid_conf" ]; then
  echo "\$snapraid_conf"
else
  echo "$snapraidProblemMarker \$snapraid_problem"
fi
''';
