#!/usr/bin/env bash
# CeleauCloud night sync, run on the Raspberry Pi (cron, or the app's "Run the
# Pi script" button).
#
# Wakes the NAS if it is off, runs `snapraid sync` on it over SSH, once a week
# a small `snapraid scrub`, and writes one block per run to the journal the app
# reads (see "Format of the sync log" in docs/guide/02-raspberry-pi.md):
#
#   === 2030-01-02 03:00:01 start ===
#   sync OK                          or: sync FAILED (<code>)
#   scrub OK                         or: scrub FAILED (<code>)   (weekly)
#   === 2030-01-02 03:42:11 end ===
#
# and, for the disks of the config, "disk FULL", "smart WARNING" or, when one
# of them cannot be read, "disk UNREADABLE" / "smart UNREADABLE" lines.
#
# Every value comes from a config file (see night_sync.conf.example); nothing
# about your network is written here. The file is $CELEAU_SYNC_CONF when set,
# otherwise /etc/celeau/night_sync.conf, otherwise (a Pi set up with
# CeleauCloud 3.0) /etc/celeau/synchro.conf.
#
# The name of this script does not matter: a copy installed under its 3.0 name
# works the same.
#
# The NAS is powered off at the end only when this script woke it AND the NAS
# has no auto shutdown of its own (AUTOSHUTDOWN_INSTALLED=no). The auto
# shutdown looks at the transfers of the family: prefer it.

set -u

# Names used by CeleauCloud 3.0, still read so that nothing has to be changed.
OLD_CONF=/etc/celeau/synchro.conf
OLD_LOG=$HOME/synchro.log

CONF=${CELEAU_SYNC_CONF:-}
if [ -z "$CONF" ]; then
  CONF=/etc/celeau/night_sync.conf
  if [ ! -e "$CONF" ] && [ -e "$OLD_CONF" ]; then CONF=$OLD_CONF; fi
fi
if [ ! -r "$CONF" ]; then
  echo "night_sync: cannot read $CONF" >&2
  exit 2
fi
# shellcheck source=/dev/null
. "$CONF"

for key in NAS_SSH NAS_MAC; do
  if [ -z "${!key:-}" ]; then
    echo "night_sync: $key is not set in $CONF" >&2
    exit 2
  fi
done

SNAPRAID_CONF=${SNAPRAID_CONF:-/etc/snapraid.conf}
SNAPRAID_CMD=${SNAPRAID_CMD:-sudo -n snapraid}
# Without LOG_FILE, a Pi that already has the 3.0 journal keeps writing to it:
# that is the file the app was told to read.
if [ -z "${LOG_FILE:-}" ]; then
  LOG_FILE=$HOME/night_sync.log
  if [ -e "$OLD_LOG" ] || [ "$CONF" = "$OLD_CONF" ]; then LOG_FILE=$OLD_LOG; fi
fi
# Same lock as the 3.0 script: the old and the new copy never run together.
LOCK_FILE=${LOCK_FILE:-${TMPDIR:-/tmp}/celeau-synchro.lock}
SSH_OPTS=${SSH_OPTS:--o BatchMode=yes -o ConnectTimeout=5}
SSH_KEY=${SSH_KEY:-}
WAKE_WAIT_MAX=${WAKE_WAIT_MAX:-900}   # seconds, 15 minutes
WAKE_POLL=${WAKE_POLL:-3}             # seconds between two tries
AUTOSHUTDOWN_INSTALLED=${AUTOSHUTDOWN_INSTALLED:-yes}
NAS_POWEROFF_CMD=${NAS_POWEROFF_CMD:-sudo -n systemctl poweroff}
SCRUB_DAY=${SCRUB_DAY:-7}             # 1 = Monday ... 7 = Sunday; 0 = never
SCRUB_ARGS=${SCRUB_ARGS:--p 5 -o 10}
DISK_MOUNTS=${DISK_MOUNTS:-}          # mount points on the NAS to watch (no spaces)
DISK_FULL_PERCENT=${DISK_FULL_PERCENT:-90}
SMART_DISKS=${SMART_DISKS:-}          # device names on the NAS: "sda sdb"
LOCK_METHOD=${LOCK_METHOD:-auto}      # auto: flock when there is one, else a folder

# One run at a time: a second one (cron while the first is still going) leaves.
if [ "$LOCK_METHOD" != dir ] && command -v flock >/dev/null 2>&1; then
  exec 9>"$LOCK_FILE"
  if ! flock -n 9; then
    echo "night_sync: already running" >&2
    exit 0
  fi
else
  # No flock (not a Pi): a folder is the lock.
  if ! mkdir "$LOCK_FILE.d" 2>/dev/null; then
    echo "night_sync: already running" >&2
    exit 0
  fi
  trap 'rmdir "$LOCK_FILE.d" 2>/dev/null' EXIT
fi

# Everything below goes to the journal.
exec >>"$LOG_FILE" 2>&1

stamp() { date '+%F %T'; }

# SSH_OPTS is a list of options; the command is meant to be expanded here.
# shellcheck disable=SC2086,SC2029
nas() {
  if [ -n "$SSH_KEY" ]; then
    ssh -i "$SSH_KEY" $SSH_OPTS "$NAS_SSH" "$@"
  else
    ssh $SSH_OPTS "$NAS_SSH" "$@"
  fi
}

echo "=== $(stamp) start ==="

woke=0
result=0
up=0

if nas exit >/dev/null 2>&1; then
  up=1
  echo "NAS already on: not woken"
else
  echo "NAS off: waking it"
  woke=1
  wakeonlan "$NAS_MAC" || echo "wakeonlan failed (is it installed?)"
  tries=$(( WAKE_WAIT_MAX / (WAKE_POLL > 0 ? WAKE_POLL : 1) ))
  [ "$tries" -ge 1 ] || tries=1
  up=0
  i=0
  while [ "$i" -lt "$tries" ]; do
    if nas exit >/dev/null 2>&1; then
      up=1
      break
    fi
    sleep "$WAKE_POLL"
    i=$((i + 1))
  done
  if [ "$up" -eq 0 ]; then
    echo "sync FAILED (server unreachable)"
    result=1
  fi
fi

if [ "$result" -eq 0 ]; then
  # shellcheck disable=SC2086
  nas "$SNAPRAID_CMD -c $SNAPRAID_CONF sync"
  code=$?
  if [ "$code" -eq 0 ]; then
    echo "sync OK"
    # Once a week, after a good sync: a small scrub.
    if [ "$SCRUB_DAY" != 0 ] && [ "$(date +%u)" = "$SCRUB_DAY" ]; then
      # shellcheck disable=SC2086
      nas "$SNAPRAID_CMD -c $SNAPRAID_CONF scrub $SCRUB_ARGS"
      code=$?
      if [ "$code" -eq 0 ]; then echo "scrub OK"; else echo "scrub FAILED ($code)"; result=1; fi
    fi
  else
    echo "sync FAILED ($code)"
    result=1
  fi
fi

# Warnings for the Alerts tab of the app, one line each: a disk of the NAS
# that is nearly full, and the SMART verdict and the worrying attributes (5,
# 197, 198) of the disks listed in SMART_DISKS. Only when the NAS answers.
# A disk that cannot be read is said so: silence means "all is well".
if [ "$up" -eq 1 ]; then
  for m in $DISK_MOUNTS; do
    pct=$(nas "df -P $m" 2>/dev/null | awk 'NR == 2 { gsub("%", "", $5); print $5 }')
    case $pct in
      ""|*[!0-9]*) echo "disk UNREADABLE $m" ;;
      *) [ "$pct" -ge "$DISK_FULL_PERCENT" ] && echo "disk FULL $m $pct" ;;
    esac
  done
  for d in $SMART_DISKS; do
    # The exit code of smartctl is a set of flags: only what it says counts.
    out=$(nas "sudo -n smartctl -H -A /dev/$d" 2>/dev/null) || true
    # "overall-health" (SATA, NVMe) or "SMART Health Status" (SAS).
    verdict=$(printf '%s\n' "$out" | grep -iE 'overall-health|SMART Health Status:')
    if [ -z "$verdict" ]; then
      echo "smart UNREADABLE $d"
    elif printf '%s\n' "$verdict" | grep -qviE 'PASSED|SMART Health Status: *OK'; then
      echo "smart WARNING $d health check failed"
    fi
    printf '%s\n' "$out" | awk -v d="$d" '($1 == 5 || $1 == 197 || $1 == 198) && $10 + 0 > 0 { print "smart WARNING " d " " $1 " " $2 " = " $10 }'
  done
fi

# Off again only what this script woke, and only without an auto shutdown.
if [ "$woke" -eq 1 ] && [ "$up" -eq 1 ]; then
  if [ "$AUTOSHUTDOWN_INSTALLED" = no ]; then
    echo "powering the NAS off"
    # shellcheck disable=SC2086
    nas "$NAS_POWEROFF_CMD" || echo "power off failed"
  else
    echo "NAS left on: the auto shutdown turns it off"
  fi
fi

echo "=== $(stamp) end ==="
exit "$result"
