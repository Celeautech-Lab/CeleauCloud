/// What the app reads from `snapraid status`, and the checks around a forced
/// sync.
library;

import 'snapraid_config.dart';

/// The scrub lines of `snapraid status` (SnapRAID 11 and 12):
///
/// ```
/// The oldest block was scrubbed 79 days ago, the median 20, the newest 0.
/// 5% of the array is not scrubbed.            (or: The full array was
///                                              scrubbed at least one time.)
/// ```
///
/// "Oldest" and "newest" count the last **scrub or sync** of each block: a
/// sync resets the age of the blocks it just wrote. They tell how old the
/// least checked block is, not when the last scrub ran (that is in
/// `synchro.log`, see [summarizeSynchro]).
class ScrubStatus {
  const ScrubStatus({
    this.unscrubbedPercent,
    this.oldestDays,
    this.medianDays,
    this.newestDays,
  });

  /// Part of the array that has never been scrubbed. Null if not reported.
  final int? unscrubbedPercent;

  /// Age in days of the least recently checked block.
  final int? oldestDays;
  final int? medianDays;
  final int? newestDays;

  bool get known => unscrubbedPercent != null || oldestDays != null;
}

/// The scrub part of the output of `snapraid status`, or null when SnapRAID
/// says nothing about it (empty array, error, unknown format).
ScrubStatus? parseScrubStatus(String output) {
  final age = RegExp(
    r'The oldest block was scrubbed (\d+) days? ago, the median (\d+), the newest (\d+)',
  ).firstMatch(output);
  final part = RegExp(r'(\d+)% of the array is not scrubbed').firstMatch(output);
  final full = output.contains('The full array was scrubbed at least one time');
  if (age == null && part == null && !full) return null;
  return ScrubStatus(
    unscrubbedPercent: part != null ? int.parse(part[1]!) : (full ? 0 : null),
    oldestDays: age == null ? null : int.parse(age[1]!),
    medianDays: age == null ? null : int.parse(age[2]!),
    newestDays: age == null ? null : int.parse(age[3]!),
  );
}

/// `snapraid status` run on the NAS with the right configuration file.
String snapraidStatusScript(String configured, {String etc = '/etc'}) =>
    '''
export LC_ALL=C
${snapraidResolveScript(configured, etc: etc)}if [ -z "\$snapraid_conf" ]; then
  echo "$snapraidProblemMarker \$snapraid_problem"
  exit 0
fi
snapraid -c "\$snapraid_conf" status 2>&1
echo @@EXIT:\$?
''';

/// The commands of the buttons. Both go through [snapraidCommand], which adds
/// `-c <configuration>`.
const forceSyncCommand = 'snapraid --force-empty sync';
const scrubNowCommand = 'snapraid scrub -p 5 -o 10';

/// SnapRAID refuses to sync when every file of a data disk has vanished (most
/// often a disk that is not mounted) and says how to go on anyway:
/// `use 'snapraid --force-empty sync'`.
bool mentionsForceEmpty(String? text) =>
    text != null &&
    (text.contains('--force-empty') ||
        RegExp(r'files previously present in disk').hasMatch(text));

/// What SnapRAID says in that case, to show before a forced sync.
const forceEmptyWarning =
    'SnapRAID stopped because all the files previously present in a data '
    'disk are now missing or have been rewritten. Forcing the sync makes '
    'SnapRAID accept that, and the parity is rewritten to match: if a disk '
    'is simply not mounted, the parity of its files is lost.';

/// One data disk of the SnapRAID configuration and whether it is mounted.
class DataDiskMount {
  const DataDiskMount({
    required this.name,
    required this.path,
    required this.state,
    this.detail = '',
  });

  final String name;
  final String path;
  final MountState state;

  /// `findmnt` source and file system, when mounted.
  final String detail;

  bool get mounted => state == MountState.mounted;
}

enum MountState { mounted, notMounted, missing }

/// Lists the `data` disks of the configuration and asks `findmnt` whether each
/// folder is a mount point. Read only.
String dataDiskMountsScript(String configured, {String etc = '/etc'}) =>
    '''
export LC_ALL=C
${snapraidResolveScript(configured, etc: etc)}if [ -z "\$snapraid_conf" ]; then
  echo "$snapraidProblemMarker \$snapraid_problem"
  exit 0
fi
grep -E '^[[:space:]]*(data|disk)[[:space:]]' "\$snapraid_conf" | while read -r key name path; do
  [ -n "\$path" ] || continue
  dir=\${path%/}
  [ -n "\$dir" ] || dir=/
  if [ ! -d "\$dir" ]; then
    echo "@@DISK|\$name|\$path|missing|"
  elif info=\$(findmnt -n -o SOURCE,FSTYPE --mountpoint "\$dir" 2>/dev/null) && [ -n "\$info" ]; then
    echo "@@DISK|\$name|\$path|mounted|\$info"
  else
    echo "@@DISK|\$name|\$path|notmounted|"
  fi
done
echo @@END
''';

/// Parses [dataDiskMountsScript]. Throws a [FormatException] with the problem
/// when the NAS has no usable configuration or the answer is incomplete.
List<DataDiskMount> parseDataDiskMounts(String output) {
  final problem = output
      .split('\n')
      .where((l) => l.startsWith(snapraidProblemMarker))
      .firstOrNull;
  if (problem != null) {
    throw FormatException(problem.substring(snapraidProblemMarker.length).trim());
  }
  if (!output.contains('@@END')) {
    throw const FormatException('The check of the disks did not finish.');
  }
  return [
    for (final line in output.replaceAll('\r', '').split('\n'))
      if (line.startsWith('@@DISK|'))
        if (line.split('|') case [_, final name, final path, final state, ...final rest])
          DataDiskMount(
            name: name,
            path: path,
            state: switch (state) {
              'mounted' => MountState.mounted,
              'missing' => MountState.missing,
              _ => MountState.notMounted,
            },
            detail: rest.join('|').trim(),
          ),
  ];
}
