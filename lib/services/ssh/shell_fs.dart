import 'package:path/path.dart' as p;

import '../../core/utils/shell.dart';
import '../../data/models/remote_entry.dart';

/// Minimal directory listing over SSH (GNU `find`), used for USB drives. The
/// Cloud tab uses FileBrowser; no SFTP is involved.
abstract final class ShellFs {
  /// `%y` type, `%Y` target type (links), size, mtime, name — NUL separated.
  static String listCommand(String path) =>
      'find ${shQuote(path)} -mindepth 1 -maxdepth 1 -printf '
      r"'%y\t%Y\t%s\t%T@\t%f\0'";

  static List<RemoteEntry> parse(String folder, String output, {bool showHidden = false}) {
    final entries = <RemoteEntry>[];
    for (final record in output.split('\u0000')) {
      if (record.isEmpty) continue;
      final f = record.split('\t');
      if (f.length < 5) continue;
      final name = f.sublist(4).join('\t');
      if (name.isEmpty || (!showHidden && name.startsWith('.'))) continue;
      final isLink = f[0] == 'l';
      final isDir = f[0] == 'd' || (isLink && f[1] == 'd');
      final seconds = double.tryParse(f[3]);
      entries.add(
        RemoteEntry(
          name: name,
          path: p.posix.join(folder, name),
          isDirectory: isDir,
          isSymlink: isLink,
          size: int.tryParse(f[2]),
          modified: seconds == null
              ? null
              : DateTime.fromMillisecondsSinceEpoch((seconds * 1000).round()),
        ),
      );
    }
    entries.sort((a, b) {
      if (a.isDirectory != b.isDirectory) return a.isDirectory ? -1 : 1;
      return a.name.toLowerCase().compareTo(b.name.toLowerCase());
    });
    return entries;
  }
}
