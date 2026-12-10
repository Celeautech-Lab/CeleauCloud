#!/usr/bin/env bash
# CeleauCloud: powers the NAS off after a period of inactivity.
#
# Run every minute by celeau-autoshutdown.timer. The NAS is idle only when ALL
# of these hold, at every run, for IDLE_MINUTES in a row:
#   * average network traffic since the previous run under the threshold;
#   * none of the listed processes running (SnapRAID, copies, package tools);
#   * no package manager lock held;
#   * no SSH connection open;
#   * no keep-awake file;
#   * no member signals a transfer (ACTIVITY_ROOT, see below).
# A check that cannot be made counts as "busy": the NAS then stays on. The one
# exception is the transfer signal: without ACTIVITY_ROOT, or with a folder
# that cannot be read, that criterion is ignored, so that a wrong path never
# keeps the NAS on for ever.

set -u

CONF=${CELEAU_CONF:-/etc/celeau/autoshutdown.conf}
STATE_DIR=${CELEAU_STATE_DIR:-/run/celeau-autoshutdown}
KEEPAWAKE=${CELEAU_KEEPAWAKE:-/run/celeau-keepawake}
UPTIME_FILE=${CELEAU_UPTIME:-/proc/uptime}
NET_DIR=${CELEAU_NET_DIR:-/sys/class/net}
POWEROFF=${CELEAU_POWEROFF:-systemctl poweroff}
# A longer gap between two runs means nobody watched: start counting again.
MAX_GAP=300

ENABLED=1
IDLE_MINUTES=20
NET_THRESHOLD_KBPS=20
SSH_PORT=22
BUSY_PROCESSES="snapraid rsync cp mv apt apt-get aptitude dpkg"
NET_INTERFACES=""
DRY_RUN=0
# Transfers signalled by the CeleauCloud apps: each one keeps, while it runs, a
# file <ACTIVITY_ROOT>/<account>/.celeau/activity.json (no file name inside)
# and rewrites it every 30 seconds. Modified less than ACTIVITY_MAX_AGE seconds
# ago = a transfer is under way. Several folders: separate them with a colon.
ACTIVITY_ROOT=""
ACTIVITY_MAX_AGE=120

# The file is read, never executed.
read_conf() {
  local line key value
  while IFS= read -r line || [ -n "$line" ]; do
    line=${line%$'\r'}
    case $line in '' | \#*) continue ;; esac
    key=${line%%=*}
    value=${line#*=}
    value=${value#\"}
    value=${value%\"}
    case $key in
      ENABLED | IDLE_MINUTES | NET_THRESHOLD_KBPS | SSH_PORT | DRY_RUN | ACTIVITY_MAX_AGE)
        case $value in '' | *[!0-9]*) continue ;; esac
        printf -v "$key" '%d' "$((10#$value))"
        ;;
      BUSY_PROCESSES | NET_INTERFACES | ACTIVITY_ROOT) printf -v "$key" '%s' "$value" ;;
    esac
  done <"$CONF"
}

# write_status STATE REASONS REMAINING_SECONDS
write_status() {
  printf 'state=%s\nreasons=%s\nidle_minutes=%s\nremaining_seconds=%s\n' \
    "$1" "$2" "$IDLE_MINUTES" "$3" >"$STATE_DIR/status.tmp" &&
    chmod 644 "$STATE_DIR/status.tmp" &&
    mv -f "$STATE_DIR/status.tmp" "$STATE_DIR/status"
}

# Bytes received and sent by the physical interfaces (or NET_INTERFACES).
net_bytes() {
  local total=0 found=0 dir name rx tx
  for dir in "$NET_DIR"/*; do
    name=${dir##*/}
    if [ -n "$NET_INTERFACES" ]; then
      case " $NET_INTERFACES " in *" $name "*) ;; *) continue ;; esac
    else
      [ -e "$dir/device" ] || continue
    fi
    rx=$(cat "$dir/statistics/rx_bytes" 2>/dev/null) || return 1
    tx=$(cat "$dir/statistics/tx_bytes" 2>/dev/null) || return 1
    total=$((total + rx + tx))
    found=1
  done
  [ "$found" = 1 ] || return 1
  echo "$total"
}

busy_processes() {
  local list
  list=$(ps -eo comm=,args= 2>/dev/null) || return 1
  [ -n "$list" ] || return 1
  # An rsync daemon waiting for clients is not an activity.
  awk -v names="$BUSY_PROCESSES" '
    BEGIN { split(names, n, " "); for (i in n) wanted[n[i]] = 1 }
    ($1 in wanted) && !($1 == "rsync" && / --daemon/) { found[$1] = 1 }
    END { for (p in found) printf "%s ", p }
  ' <<<"$list"
}

# Prints "transfer:<account>" for each account whose activity.json was modified
# less than ACTIVITY_MAX_AGE seconds ago. The date is the one the NAS gave the
# file, so the clock of the phone does not matter. A file dated in the future
# (a clock that jumped) is ignored: it could keep the NAS on for ever.
# Nothing here can make the NAS stay on if it cannot be read.
activity_accounts() {
  [ -n "$ACTIVITY_ROOT" ] || return 0
  local now roots root line stamp file dir name age
  now=${CELEAU_NOW:-$(date +%s)}
  case $now in '' | *[!0-9]*) return 0 ;; esac
  IFS=: read -ra roots <<<"$ACTIVITY_ROOT"
  for root in "${roots[@]}"; do
    [ -d "$root" ] && [ -r "$root" ] || continue
    while IFS= read -r line; do
      stamp=${line%% *}
      file=${line#* }
      stamp=${stamp%.*}
      case $stamp in '' | *[!0-9]*) continue ;; esac
      age=$((now - stamp))
      [ "$age" -le "$ACTIVITY_MAX_AGE" ] && [ "$age" -ge -60 ] || continue
      dir=${file%/.celeau/activity.json}
      name=${dir##*/}
      name=${name//[!A-Za-z0-9._-]/_}
      echo "transfer:$name"
    done < <(find "$root" -maxdepth 3 -type f -path '*/.celeau/activity.json' \
      -printf '%T@ %p\n' 2>/dev/null)
  done
}

package_lock_held() {
  command -v fuser >/dev/null 2>&1 || return 1
  fuser /var/lib/dpkg/lock-frontend /var/lib/dpkg/lock /var/lib/apt/lists/lock \
    >/dev/null 2>&1
}

main() {
  mkdir -p "$STATE_DIR" && chmod 755 "$STATE_DIR" || exit 1
  if [ ! -r "$CONF" ]; then
    rm -f "$STATE_DIR/idle_since" "$STATE_DIR/sample"
    write_status disabled "no configuration file" 0
    return 0
  fi
  read_conf
  if [ "$ENABLED" != 1 ] || [ "$IDLE_MINUTES" -lt 1 ]; then
    rm -f "$STATE_DIR/idle_since" "$STATE_DIR/sample"
    write_status disabled "" 0
    return 0
  fi

  local now bytes reasons="" delay=$((IDLE_MINUTES * 60))
  now=$(cut -d. -f1 "$UPTIME_FILE" 2>/dev/null) || exit 1
  case $now in '' | *[!0-9]*) exit 1 ;; esac

  if bytes=$(net_bytes); then
    local previous_at="" previous_bytes=""
    [ -r "$STATE_DIR/sample" ] &&
      read -r previous_at previous_bytes <"$STATE_DIR/sample"
    echo "$now $bytes" >"$STATE_DIR/sample"
    if [ -z "$previous_at" ]; then
      reasons="starting"
    else
      local seconds=$((now - previous_at))
      if [ "$seconds" -le 0 ] || [ "$seconds" -gt "$MAX_GAP" ] ||
        [ "$bytes" -lt "$previous_bytes" ]; then
        reasons="starting"
      elif [ $(((bytes - previous_bytes) / seconds)) -ge $((NET_THRESHOLD_KBPS * 1024)) ]; then
        reasons="network"
      fi
    fi
  else
    reasons="network-unreadable"
  fi

  local processes ssh
  if processes=$(busy_processes); then
    [ -n "$processes" ] && reasons="$reasons ${processes% }"
  else
    reasons="$reasons processes-unreadable"
  fi
  package_lock_held && reasons="$reasons package-lock"
  if ssh=$(ss -Htn state established "( sport = :$SSH_PORT )" 2>/dev/null); then
    [ -n "$ssh" ] && reasons="$reasons ssh"
  else
    reasons="$reasons ssh-unreadable"
  fi
  [ -e "$KEEPAWAKE" ] && reasons="$reasons keepawake"
  local transfers
  transfers=$(activity_accounts | sort -u | tr '\n' ' ')
  [ -n "${transfers% }" ] && reasons="$reasons ${transfers% }"
  reasons=${reasons# }

  if [ -n "$reasons" ]; then
    rm -f "$STATE_DIR/idle_since"
    write_status busy "$reasons" "$delay"
    return 0
  fi

  local since
  since=$(cat "$STATE_DIR/idle_since" 2>/dev/null)
  case $since in
    '' | *[!0-9]*)
      since=$now
      echo "$since" >"$STATE_DIR/idle_since"
      ;;
  esac
  local remaining=$((delay - (now - since)))
  if [ "$remaining" -gt 0 ]; then
    write_status idle "" "$remaining"
    return 0
  fi

  # Last look: the keep-awake file may have just appeared.
  [ -e "$KEEPAWAKE" ] && return 0
  rm -f "$STATE_DIR/idle_since" "$STATE_DIR/sample"
  write_status poweroff "" 0
  if [ "$DRY_RUN" = 1 ]; then
    echo "celeau-autoshutdown: idle for $IDLE_MINUTES minutes (dry run, not powering off)"
  else
    echo "celeau-autoshutdown: idle for $IDLE_MINUTES minutes, powering off"
    $POWEROFF
  fi
}

main
