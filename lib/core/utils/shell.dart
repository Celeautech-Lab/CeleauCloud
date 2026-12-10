/// Helpers to build POSIX shell command lines safely.
///
/// Every value that comes from the user or from the remote file system (paths,
/// file names, script locations) must go through [shQuote] / [shPath] before
/// being placed in a command line.
library;

/// Single-quotes [value] for `sh`: `it's` -> `'it'\''s'`.
String shQuote(String value) => "'${value.replaceAll("'", r"'\''")}'";

/// Quotes a path but keeps a leading `~/` working (tilde expansion does not
/// happen inside quotes, so it is rewritten to `"$HOME"/...`).
String shPath(String path) {
  final trimmed = path.trim();
  if (trimmed == '~') return r'"$HOME"';
  if (trimmed.startsWith('~/')) {
    return r'"$HOME"/' + shQuote(trimmed.substring(2));
  }
  return shQuote(trimmed);
}

/// Joins already-quoted words.
String shJoin(Iterable<String> quotedWords) => quotedWords.join(' ');

/// Wraps [command] so that it runs as root through sudo.
///
/// * [withPassword] true: `sudo -S` reads the password from stdin. The caller
///   writes `password\n` to stdin first. The wrapped script starts with
///   `exec </dev/null` so the remaining stdin (an unread password line when
///   sudo did not need it) can never leak into the real command.
/// * [withPassword] false: `sudo -n` fails immediately instead of hanging when
///   a password would be required (NOPASSWD rule expected).
String sudoWrap(String command, {required bool withPassword}) {
  final script = shQuote('exec </dev/null; $command');
  return withPassword
      ? "sudo -S -p '' sh -c $script"
      : 'sudo -n sh -c $script';
}

/// Runs [command] fully detached from the SSH session (survives disconnects),
/// appending its output to [logFile] when given.
String detached(String command, {String? logFile}) {
  final target = (logFile == null || logFile.trim().isEmpty)
      ? '/dev/null'
      : shPath(logFile);
  return 'nohup sh -c ${shQuote(command)} >> $target 2>&1 < /dev/null &';
}
