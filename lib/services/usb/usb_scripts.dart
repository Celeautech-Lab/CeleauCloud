/// The shell scripts (POSIX `sh`) run on the NAS for USB drives. Every value
/// goes through [shQuote].
library;

import '../../core/utils/shell.dart';
import 'usb_scanner.dart';

/// A folder name for the mount point of [volume].
String usbMountName(UsbVolume volume) {
  for (final raw in [
    volume.label,
    volume.uuid,
    volume.device.split('/').last,
  ]) {
    final name = (raw ?? '')
        .replaceAll(RegExp('[^A-Za-z0-9._-]+'), '_')
        .replaceAll(RegExp(r'^[._-]+|[._-]+$'), '');
    if (name.isNotEmpty) return name.length > 40 ? name.substring(0, 40) : name;
  }
  return 'drive';
}

/// One mount or cleanup at a time, whichever device of the family asks.
const _lockScript = r'''
if command -v flock >/dev/null 2>&1 && (: >>/run/celeau-usb.lock) 2>/dev/null; then
  exec 9>>/run/celeau-usb.lock
  flock -w 30 9 || { echo "Another USB operation is running on the NAS" >&2; exit 13; }
fi
''';

/// Shell functions reading the mounts. `device_id` prints the major:minor of a
/// block device, nothing when it is gone. `mounted` prints one line per mount:
/// major:minor, root inside the file system, folder, source.
String _mountFunctions(String mountInfo) =>
    '''
device_id() { lsblk -ndo MAJ:MIN -- "\$1" 2>/dev/null | head -n 1 | tr -d ' '; }
mounted() {
  awk '{ for (i = 7; i <= NF; i++) if (\$i == "-") { print \$3, \$4, \$5, \$(i+2); break } }' ${shQuote(mountInfo)}
}
''';

/// Removes the mounts the app made twice, and those left by a drive unplugged
/// without being ejected. Only folders under [base] are ever touched, and a
/// mount in use stays. Run as root.
String usbCleanupBody({
  String base = usbMountBase,
  String mountInfo = '/proc/self/mountinfo',
}) =>
    '''
${_mountFunctions(mountInfo)}
cleanup() {
  base=${shQuote(base)}
  # Without lsblk every drive would look gone.
  command -v lsblk >/dev/null 2>&1 || return 0
  all=\$(mounted)
  elsewhere=' '
  while read -r id root target source; do
    case "\$target" in "\$base"/*) continue ;; esac
    case "\$source" in /dev/*) ;; *) continue ;; esac
    [ "\$root" = / ] || continue
    dev=\$(device_id "\$source")
    [ -n "\$dev" ] && elsewhere="\$elsewhere\$dev "
  done <<MOUNTS
\$all
MOUNTS
  kept=' '
  ours=\$(printf '%s\\n' "\$all" | awk -v base="\$base/" 'index(\$3, base) == 1' | sort -k3,3)
  while read -r id root target source; do
    [ -n "\$target" ] || continue
    dev=\$(device_id "\$source")
    if [ -z "\$dev" ] || { [ "\${id%%:*}" != 0 ] && [ "\$id" != "\$dev" ]; }; then
      # The drive behind this folder is gone.
      umount -l -- "\$target" 2>/dev/null
      continue
    fi
    case "\$elsewhere\$kept" in
      *" \$dev "*) umount -- "\$target" 2>/dev/null ;;
      *) kept="\$kept\$dev " ;;
    esac
  done <<OURS
\$ours
OURS
  for dir in "\$base"/*; do
    [ -d "\$dir" ] || continue
    mountpoint -q "\$dir" || rmdir -- "\$dir" 2>/dev/null
  done
  return 0
}
cleanup
''';

/// [usbCleanupBody] on its own.
String usbCleanupScript() => '$_lockScript${usbCleanupBody()}';

/// Mounts [volume] under [usbMountBase] and prints the folder; a volume already
/// mounted anywhere is reused instead. Run as root. Programs on the drive can
/// never run (`nosuid,nodev,noexec`).
String usbMountScript(
  UsbVolume volume, {
  String base = usbMountBase,
  String mountInfo = '/proc/self/mountinfo',
}) {
  if (!volume.supported) {
    throw UnsupportedError(
      'The ${volume.fsType ?? 'unknown'} file system is not supported. Use '
      'FAT32, exFAT, NTFS or ext4.',
    );
  }
  const safe = 'rw,nosuid,nodev,noexec';
  // These file systems have no owners: the SSH user gets them.
  const owned = '$safe,uid=\$uid,gid=\$gid,umask=022';
  String mount(String type, String options) =>
      'mount -t $type -o "$options" ${shQuote(volume.device)} "\$dir"';
  final command = switch (volume.fsType) {
    'vfat' || 'exfat' => mount(volume.fsType!, owned),
    'ntfs' =>
      '{ ${mount('ntfs3', owned)} 2>/dev/null || ${mount('ntfs-3g', owned)}; }',
    final type => mount(type!, safe),
  };
  final uuid = volume.uuid;
  return '''
$_lockScript${usbCleanupBody(base: base, mountInfo: mountInfo)}
want=\$(device_id ${shQuote(volume.device)})
[ -n "\$want" ] || { echo "The USB drive is no longer there" >&2; exit 1; }
${uuid == null ? '' : '''
# Another drive may have taken the name of this one.
found=\$(lsblk -ndo UUID -- ${shQuote(volume.device)} 2>/dev/null | head -n 1)
[ -z "\$found" ] || [ "\$found" = ${shQuote(uuid)} ] || { echo "Another drive is now at ${volume.device}" >&2; exit 1; }
'''}
while read -r id root target source; do
  case "\$source" in /dev/*) ;; *) continue ;; esac
  [ "\$root" = / ] || continue
  if [ "\$(device_id "\$source")" = "\$want" ]; then
    printf '%b\\n' "\$target"
    exit 0
  fi
done <<MOUNTS
\$(mounted)
MOUNTS
uid=\$(id -u "\${SUDO_USER:-root}"); gid=\$(id -g "\${SUDO_USER:-root}")
mkdir -p ${shQuote(base)} || exit 1
folder=${shQuote('$base/${usbMountName(volume)}')}
dir=\$folder; i=2
while mountpoint -q "\$dir"; do dir=\$folder-\$i; i=\$((i+1)); done
mkdir -p "\$dir" || exit 1
if $command; then printf '%s\\n' "\$dir"; else rmdir "\$dir"; exit 1; fi
''';
}

/// A readable reason for a failed mount.
String usbMountError(String output, String? fsType) {
  final text = output.toLowerCase();
  if (text.contains('unknown filesystem type') ||
      (fsType != 'ext4' && text.contains('no such device'))) {
    final package = switch (fsType) {
      'exfat' => 'exfatprogs',
      'ntfs' => 'ntfs-3g',
      'vfat' => 'dosfstools',
      _ => null,
    };
    return 'The NAS has no driver for $fsType drives.'
        '${package == null ? '' : ' Install it on the NAS: sudo apt install $package'}';
  }
  return 'The drive could not be mounted: ${output.trim()}';
}

/// Writes pending data and unmounts what the app mounted: other folders of
/// [mountPoints] are left alone. Run as root.
String usbEjectScript(List<String> mountPoints) => [
  'sync',
  for (final m in mountPoints)
    if (m.startsWith('$usbMountBase/')) ...[
      'umount -- ${shQuote(m)} || exit 1',
      'rmdir -- ${shQuote(m)} 2>/dev/null',
    ],
  'exit 0',
].join('\n');

/// One item to copy, and the name it takes at the destination.
typedef UsbItem = ({String source, String name});

/// Exit code of an import stopped on request.
const usbStoppedExitCode = 99;

/// Folder whose existence asks the import [job] to stop. A folder, because
/// creating one never follows a link planted at that name.
String usbStopFlag(String job) => '/tmp/celeau-usb-stop-$job';

/// Asks the import watching [flag] to stop.
String usbStopCommand(String flag) =>
    'mkdir -- ${shQuote(flag)} 2>/dev/null; [ -d ${shQuote(flag)} ]';

const _importHelpers = r'''
inside() {
  case "$1/" in "$2"/*) return 0 ;; esac
  return 1
}
stage=
job=
guard=
discard() {
  [ -n "$stage" ] && rm -rf -- "$stage"
  stage=
}
trap '[ -n "$job" ] && kill "$job" 2>/dev/null; discard; exit 99' HUP INT TERM PIPE
# Runs a command, ending it as soon as a stop is asked.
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
copy() {
  if command -v rsync >/dev/null 2>&1; then
    if [ -d "$1" ]; then
      stoppable rsync -rt --modify-window=1 --info=progress2 --exclude=.trash --exclude=.celeau -- "$1/" "$2/"
    else
      stoppable rsync -t --modify-window=1 --info=progress2 -- "$1" "$2"
    fi
  else
    stoppable cp -rP --preserve=timestamps -- "$1" "$2"
  fi
}
import_item() {
  [ -d "$stop" ] && return
  case "$2" in
    ''|.|..|*/*|.trash|.celeau|.celeau-*) echo "This name is not allowed: $2" >&2; failed=1; return ;;
  esac
  if [ -L "$1" ] || { [ ! -f "$1" ] && [ ! -d "$1" ]; }; then
    echo "Not a file or a folder, not copied: $1" >&2
    failed=1; return
  fi
  from=$(realpath -e -- "$(dirname -- "$1")") && inside "$from" "$usb" || { echo "Not on the USB drive: $1" >&2; failed=1; return; }
  to=$dest/$2
  if [ -e "$to" ] || [ -L "$to" ]; then
    echo "Already there, not overwritten: $2" >&2
    failed=1; return
  fi
  echo "[$3/$total] $2"
  # Copied under a hidden name: an unfinished item never looks like a file.
  stage=$dest/.celeau-import-$id-$3
  if ! copy "$1" "$stage"; then
    [ -d "$stop" ] || echo "Not copied: $2" >&2
    discard; failed=1; return
  fi
  if [ -d "$stop" ]; then discard; return; fi
  find "$stage" -depth \( -name .trash -o -name .celeau \) -exec rm -rf -- {} \;
  find "$stage" ! -type f ! -type d -delete
  chown -R -h "$uid:$gid" -- "$stage" 2>/dev/null
  chmod -R "$perms" -- "$stage" 2>/dev/null
  find "$stage" -type f -perm /6000 -exec chmod u-s,g-s -- {} \; 2>/dev/null
  wrong=$(find "$stage" \( ! -user "$uid" -o ! -group "$gid" -o ! -perm -600 -o -type d ! -perm -100 \) -print 2>&1 | head -n 1)
  if [ -n "$wrong" ]; then
    echo "Removed again: FileBrowser could not have used $2, its owner or permissions could not be set." >&2
    echo "Turn on 'USB transfers as root' (Settings > Server storage, or the NAS menu > Commands & folders) and copy again." >&2
    discard; failed=1; return
  fi
  mv -nT -- "$stage" "$to"
  if [ -e "$stage" ]; then
    echo "Already there, not overwritten: $2" >&2
    discard; failed=1; return
  fi
  stage=
}
''';

/// Copies [items] of the drive mounted at [mount] into [folder] of the cloud,
/// on the NAS. The drive is only read.
///
/// Nothing is overwritten. The copies get the owner, group and rights of the
/// destination folder, so that FileBrowser can read, change and delete them; a
/// copy for which this fails is removed. When [stopFlag] appears, the item
/// being copied is removed and the script ends with [usbStoppedExitCode].
String usbImportScript({
  required String cloudRoot,
  required String folder,
  required String mount,
  required List<UsbItem> items,
  required String job,
  required String stopFlag,
}) => [
  'id=${shQuote(job)}',
  'stop=${shQuote(stopFlag)}',
  _importHelpers,
  'mountpoint -q ${shQuote(mount)} || { echo "The USB drive is no longer mounted" >&2; exit 12; }',
  'root=\$(realpath -e -- ${shQuote(cloudRoot)}) || exit 10',
  'dest=\$(realpath -e -- ${shQuote(folder)}) || exit 10',
  'usb=\$(realpath -e -- ${shQuote(mount)}) || exit 10',
  'inside "\$dest" "\$root" || { echo "The destination is outside the cloud folder" >&2; exit 11; }',
  r'''
uid=$(stat -c %u -- "$dest") && gid=$(stat -c %g -- "$dest") && mode=$(stat -c %a -- "$dest") || exit 10
# What the destination grants to its group and to others, the copies grant too.
perms=u+rwX,g+rX
case "$mode" in *[2367]?) perms=$perms,g+w ;; esac
case "$mode" in *[2367]) perms=$perms,o+rwX ;; esac
failed=0''',
  'total=${items.length}',
  for (final (i, item) in items.indexed)
    'import_item ${shQuote(item.source)} ${shQuote(item.name)} ${i + 1}',
  r'''
if [ -d "$stop" ]; then
  rmdir -- "$stop" 2>/dev/null
  echo "Stopped. What was already copied stays; any unfinished item was removed."
  exit 99
fi
exit $failed''',
].join('\n');

/// Total size in bytes of [paths], as one number.
String usbSizeCommand(List<String> paths) =>
    'du -sbc -- ${paths.map(shQuote).join(' ')} | tail -n 1 | cut -f1';

/// Free bytes where [path] is stored.
String usbFreeCommand(String path) =>
    "df -P -B1 -- ${shQuote(path)} | awk 'NR == 2 { print \$4 }'";

/// Host folders mounted as the root of a FileBrowser container. Run as root.
/// The folders of the NAS that running FileBrowser containers have as their
/// `/srv` (the source of the bind mount), one per line. Nothing when Docker is
/// missing. Run as root.
const detectCloudRootScript = r'''
command -v docker >/dev/null 2>&1 || exit 0
docker ps --format '{{.ID}} {{.Image}} {{.Names}}' | awk 'tolower($0) ~ /filebrowser/ {print $1}' | while read -r id; do
  docker inspect -f '{{range .Mounts}}{{if eq .Destination "/srv"}}{{println .Source}}{{end}}{{end}}' "$id"
done
''';
