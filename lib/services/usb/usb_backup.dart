/// Backup of the cloud folder to a USB drive plugged into the NAS: the script
/// that runs there and the rules around it. Pure: nothing here runs a command.
library;

import '../../core/utils/shell.dart';
import '../health/health.dart';

/// The only folder of the drive the backup ever writes to.
const usbBackupFolder = 'CeleauCloud-backup';

/// Written in [usbBackupFolder] after a complete backup.
const usbBackupMarker = '.last-backup';

/// Unit that stands for the files lying directly at the top of the cloud
/// folder (the folders are units of their own).
const usbBackupTopFiles = '.';

/// Exit codes of the script.
const usbBackupNoRsync = 13;
const usbBackupNoSpace = 14;

/// The largest file a FAT32 (`vfat`) drive can hold: 4 GiB minus one byte.
const usbFat32MaxFileBytes = 4294967295;

/// Days after which a backup is called stale, unless the user changes it.
const usbBackupDefaultMaxAgeDays = 30;

/// Names that belong to the app and are never a unit of their own.
bool _appName(String segment) =>
    segment == '.trash' ||
    segment == '.versions' ||
    segment.startsWith('.celeau');

/// Whether [unit] is `.` or a relative folder without `..`, empty or hidden
/// application segments. The script refuses anything else too.
bool validBackupUnit(String unit) {
  if (unit == usbBackupTopFiles) return true;
  if (unit.isEmpty ||
      unit.startsWith('/') ||
      unit.contains('\n') ||
      unit.contains('\t')) {
    return false;
  }
  for (final segment in unit.split('/')) {
    if (segment.isEmpty || segment == '.' || segment == '..') return false;
    if (_appName(segment)) return false;
  }
  return true;
}

/// Script run on the NAS (as root when transfers are). Copies each of [units]
/// (folders of [cloudRoot], relative) into `<mount>/CeleauCloud-backup/<unit>`:
///
/// * incremental (`rsync`: size and time), never writes outside that folder;
/// * **never deletes** unless [mirrorDeletions]; then only inside it, only after
///   the copy of the unit, and never from a source that is empty or no longer a
///   folder (an unmounted disk looks like that);
/// * `.trash`, `.versions` and the app's own folders are left out unless
///   [includeTrash] (the app's own folders never go);
/// * checks the free space of the drive before copying anything;
/// * on a [fat32] drive, leaves out the files over [usbFat32MaxFileBytes], says
///   how many, and then counts the backup as incomplete;
/// * prints totals per unit, **never a file name** (error lines are reduced to
///   their cause);
/// * stops, and removes its temporary files, when [stopFlag] appears.
String usbBackupScript({
  required String cloudRoot,
  required String mount,
  required List<String> units,
  required String job,
  required String stopFlag,
  bool mirrorDeletions = false,
  bool includeTrash = false,
  bool fat32 = false,
}) {
  _checkUnits(units);
  return [
    ': ${shQuote(job)}', // Does nothing: names the run for who reads it.
    'stop=${shQuote(stopFlag)}',
    'mirror=${mirrorDeletions ? 1 : 0}',
    'trash=${includeTrash ? 1 : 0}',
    'fat=${fat32 ? 1 : 0}',
    'backup_name=${shQuote(usbBackupFolder)}',
    'marker=${shQuote(usbBackupMarker)}',
    'mountpoint -q ${shQuote(mount)} || { echo "The USB drive is no longer mounted" >&2; exit 12; }',
    'root=\$(realpath -e -- ${shQuote(cloudRoot)}) || exit 10',
    'usb=\$(realpath -e -- ${shQuote(mount)}) || exit 10',
    'set --',
    for (final unit in units) 'set -- "\$@" ${shQuote(unit)}',
    _rsyncFunctions,
    _backupBody,
  ].join('\n');
}

void _checkUnits(List<String> units) {
  if (units.isEmpty) throw ArgumentError('Nothing to back up.');
  for (final unit in units) {
    if (!validBackupUnit(unit)) throw ArgumentError('Invalid folder: $unit');
  }
}

/// Script counting the files of [units] that a FAT32 drive cannot hold, with
/// the rules of [usbBackupScript]. Run before the backup, to warn: it only reads
/// the cloud folder and prints a number (see [parseBigFiles]).
String usbBigFilesScript({
  required String cloudRoot,
  required List<String> units,
  bool includeTrash = false,
}) {
  _checkUnits(units);
  return [
    'mirror=0',
    'trash=${includeTrash ? 1 : 0}',
    'fat=1',
    'marker=${shQuote(usbBackupMarker)}',
    'root=\$(realpath -e -- ${shQuote(cloudRoot)}) || exit 10',
    'set --',
    for (final unit in units) 'set -- "\$@" ${shQuote(unit)}',
    _rsyncFunctions,
    _bigFilesBody,
  ].join('\n');
}

/// The count printed by [usbBigFilesScript]; null when it is not there.
int? parseBigFiles(String output) {
  final line = RegExp(r'^FAT32-BIG (\d+)\s*$', multiLine: true).firstMatch(output);
  return line == null ? null : int.parse(line.group(1)!);
}

/// Alert for a backup that is [maxDays] days old or more ([lastBackup], an
/// instant; empty or unreadable = never). Nothing before the first backup (the
/// feature is optional), and nothing when [maxDays] is 0.
List<HealthAlert> usbBackupAlerts({
  required String lastBackup,
  required DateTime now,
  int maxDays = usbBackupDefaultMaxAgeDays,
}) {
  final last = DateTime.tryParse(lastBackup);
  if (last == null || maxDays <= 0) return const [];
  final age = now.toUtc().difference(last.toUtc());
  if (age < Duration(days: maxDays)) return const [];
  return [
    HealthAlert(
      'The last USB backup was ${age.inDays} days ago (limit: $maxDays). '
      'Plug the backup drive into the NAS and run Backup to a USB drive.',
    ),
  ];
}

/// Shared by the backup and the count of too large files, so that both agree on
/// what would be copied.
const _rsyncFunctions = r'''
export LC_ALL=C
set -f
command -v rsync >/dev/null 2>&1 || { echo "rsync is not installed on the NAS: sudo apt install rsync" >&2; exit 13; }
# The smallest size FAT32 cannot hold: 4 GiB.
big=4294967296
# One rsync run for unit $2: "plan" and "big" (the files too large for FAT32)
# write nothing, "copy" copies. Meant to be run in the background: exec, so that
# stopping it stops rsync itself.
# shellcheck disable=SC2317  # called through "stoppable" or a subshell
run_rsync() {
  mode=$1
  unit=$2
  case $mode in
    plan) set -- -n --stats ;;
    big) set -- -n --stats "--min-size=$big" ;;
    *) set -- --info=progress2 ;;
  esac
  if [ "$fat" = 1 ] && [ "$mode" != big ]; then set -- "$@" "--max-size=$((big - 1))"; fi
  set -- "$@" -t --modify-window=1 "--temp-dir=$tmpdir" --exclude=.celeau '--exclude=.celeau-*' "--exclude=$marker"
  if [ "$unit" = . ]; then set -- "$@" -d '--exclude=*/'; else set -- "$@" -r; fi
  if [ "$trash" != 1 ]; then set -- "$@" --exclude=.trash --exclude=.versions; fi
  if [ "$mirror" = 1 ]; then set -- "$@" --delete-after; fi
  if [ "$unit" = . ]; then src=$root/; dst=$dest/; else src=$root/$unit/; dst=$dest/$unit/; fi
  exec rsync "$@" -- "$src" "$dst"
}
# The number of files in the statistics of rsync written in $1.
transferred() {
  awk -F': ' '/^Number of (regular )?files transferred/ { gsub(/,/, "", $2); print $2 }' "$1"
}
usable() {
  [ "$1" = . ] && return 0
  if [ -L "$root/$1" ] || [ ! -d "$root/$1" ]; then
    echo "[$1] is not a folder (any more): skipped" >&2
    return 1
  fi
  # An empty source is also what a disk that is not mounted looks like.
  if [ "$mirror" = 1 ] && [ -z "$(ls -A -- "$root/$1" 2>/dev/null)" ]; then
    echo "[$1] is empty: skipped, so that nothing is deleted from the backup" >&2
    return 1
  fi
  return 0
}
''';

const _bigFilesBody = r'''
work=$(mktemp -d) || exit 10
trap 'rm -rf -- "$work"' EXIT
trap 'exit 99' HUP INT TERM PIPE
dest=$work/empty
tmpdir=$work
n=0
for unit in "$@"; do
  usable "$unit" 2>/dev/null || continue
  mkdir -p -- "$dest/$unit" || exit 10
  (run_rsync big "$unit") >"$work/big" 2>/dev/null
  found=$(transferred "$work/big")
  n=$((n + ${found:-0}))
done
echo "FAT32-BIG $n"''';

const _backupBody = r'''
case "$root/" in "$usb"/*) echo "The cloud folder is on the backup drive" >&2; exit 10 ;; esac
case "$usb/" in "$root"/*) echo "The backup drive is inside the cloud folder" >&2; exit 10 ;; esac
dest=$usb/$backup_name
[ -L "$dest" ] && { echo "$backup_name is a link: not used" >&2; exit 10; }
mkdir -p -- "$dest" || { echo "The drive cannot be written to" >&2; exit 10; }
dest=$(realpath -e -- "$dest") || exit 10
[ "$dest" = "$usb/$backup_name" ] || { echo "Unexpected backup folder" >&2; exit 10; }
work=$(mktemp -d) || exit 10
tmpdir=$dest/.celeau-tmp
job=
guard=
cleanup() { rm -rf -- "$work" "$tmpdir"; }
trap '[ -n "$job" ] && kill "$job" 2>/dev/null; cleanup; echo "Stopped. What was already copied stays."; exit 99' HUP INT TERM PIPE
stoppable() {
  "$@" &
  job=$!
  (
    while kill -0 "$job"; do
      if [ -d "$stop" ]; then kill "$job"; break; fi
      sleep 1
    done
  ) </dev/null >/dev/null 2>&1 &
  guard=$!
  wait "$job"
  code=$?
  kill "$guard" 2>/dev/null
  wait "$guard" 2>/dev/null
  job=
  return $code
}
stopped() {
  [ -d "$stop" ] || return 0
  rmdir -- "$stop" 2>/dev/null
  cleanup
  echo "Stopped. What was already copied stays."
  exit 99
}
human() {
  awk -v b="$1" 'BEGIN {
    split("B KiB MiB GiB TiB", u, " "); i = 1
    while (b >= 1024 && i < 5) { b /= 1024; i++ }
    if (i == 1) printf "%d %s", b, u[i]; else printf "%.1f %s", b, u[i]
  }'
}
# Causes of the errors in $1, never the names of the files they are about.
causes() {
  [ -s "$1" ] || return 0
  lines=$(wc -l <"$1" | tr -d ' ')
  sed -n 's/^.*: \([A-Za-z][^:"]* ([0-9][0-9]*)\)$/\1/p' "$1" | sort | uniq -c | sed 's/^ *\([0-9]*\) \(.*\)$/  \1 x \2/'
  echo "  ($lines line(s) of rsync output; not shown, they can name files)"
}

printf '%s\n' "$@" >"$work/todo"
mkdir -p -- "$tmpdir"
failed=0
need=0
toobig=0
: >"$work/units"
echo "Checking what has to be copied..."
while IFS= read -r unit <&3; do
  stopped
  usable "$unit" || { failed=1; continue; }
  [ "$unit" = . ] || mkdir -p -- "$dest/$unit"
  stoppable run_rsync plan "$unit" >"$work/plan" 2>"$work/err"
  code=$?
  stopped
  if [ $code -ne 0 ] && [ $code -ne 24 ]; then
    echo "[$unit] could not be checked (rsync exit code $code)"
    causes "$work/err"
    failed=1
    continue
  fi
  files=$(transferred "$work/plan")
  bytes=$(awk -F': ' '/^Total transferred file size/ { split($2, a, " "); gsub(/,/, "", a[1]); print a[1] }' "$work/plan")
  removed=$(awk -F': ' '/^Number of deleted files/ { split($2, a, " "); gsub(/,/, "", a[1]); print a[1] }' "$work/plan")
  files=${files:-0}; bytes=${bytes:-0}; removed=${removed:-0}
  printf '%s\t%s\t%s\t%s\n' "$unit" "$files" "$bytes" "$removed" >>"$work/units"
  need=$((need + bytes))
  echo "[$unit] to copy: $files file(s), $(human "$bytes")"
  if [ "$mirror" = 1 ] && [ "$removed" -gt 0 ]; then
    echo "[$unit] to remove from the backup: $removed item(s)"
  fi
  if [ "$fat" = 1 ]; then
    stoppable run_rsync big "$unit" >"$work/big" 2>/dev/null
    stopped
    found=$(transferred "$work/big")
    if [ "${found:-0}" -gt 0 ]; then
      toobig=$((toobig + found))
      echo "[$unit] over 4 GiB, cannot be copied to a FAT32 drive: $found file(s)"
    fi
  fi
done 3<"$work/todo"
free=$(df -P -B1 -- "$dest" | awk 'NR == 2 { print $4 }')
margin=$((need / 50 + 1048576))
if [ -n "$free" ] && [ "$free" -lt $((need + margin)) ]; then
  echo "Not enough space on the drive: $(human "$need") to copy, $(human "$free") free" >&2
  cleanup
  exit 14
fi
echo "Space needed: $(human "$need"); free on the drive: $(human "${free:-0}")"

n=0
count=$(wc -l <"$work/units" | tr -d ' ')
tab=$(printf '\t')
while IFS="$tab" read -r unit files bytes removed <&3; do
  n=$((n + 1))
  stopped
  echo "[$n/$count] $unit"
  stoppable run_rsync copy "$unit" 2>"$work/err"
  code=$?
  stopped
  if [ $code -eq 0 ] || [ $code -eq 24 ]; then
    echo "[$unit] done: $files file(s), $(human "$bytes") copied"
  else
    echo "[$unit] FAILED (rsync exit code $code)"
    causes "$work/err"
    failed=1
  fi
done 3<"$work/units"

sync
cleanup
if [ "$toobig" -gt 0 ]; then
  echo "$toobig file(s) over 4 GiB were not copied: this drive is FAT32. Use a drive formatted in exFAT, NTFS or ext4."
  failed=1
fi
if [ "$failed" -ne 0 ]; then
  echo "The backup is incomplete: see above. The date of the last backup is not updated."
  exit 1
fi
date -u '+%Y-%m-%dT%H:%M:%SZ' >"$dest/$marker" 2>/dev/null
echo "Backup complete. Eject the drive before unplugging it."
exit 0''';
