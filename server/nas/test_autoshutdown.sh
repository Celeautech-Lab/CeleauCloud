#!/usr/bin/env bash
# Tests celeau-autoshutdown.sh with fake system files and commands.
# Run: bash server/nas/test_autoshutdown.sh

set -u
here=$(cd "$(dirname "$0")" && pwd)
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
mkdir -p "$tmp/bin" "$tmp/net/eth0/statistics" "$tmp/net/eth0/device" \
  "$tmp/net/lo/statistics"

cat >"$tmp/bin/ps" <<'EOF'
#!/bin/sh
echo "systemd         /sbin/init"
cat "$FAKE/ps" 2>/dev/null
exit 0
EOF
cat >"$tmp/bin/ss" <<'EOF'
#!/bin/sh
cat "$FAKE/ss" 2>/dev/null
exit 0
EOF
cat >"$tmp/bin/fuser" <<'EOF'
#!/bin/sh
test -e "$FAKE/lock"
EOF
chmod +x "$tmp/bin/"*

export FAKE=$tmp
export PATH="$tmp/bin:$PATH"
export CELEAU_CONF=$tmp/conf CELEAU_STATE_DIR=$tmp/state
export CELEAU_KEEPAWAKE=$tmp/keepawake CELEAU_UPTIME=$tmp/uptime
export CELEAU_NET_DIR=$tmp/net CELEAU_POWEROFF="touch $tmp/poweredoff"

failures=0
now=100
bytes=0
echo 0 >"$tmp/net/eth0/statistics/tx_bytes"
echo 999999999 >"$tmp/net/lo/statistics/rx_bytes"
echo 0 >"$tmp/net/lo/statistics/tx_bytes"

# tick [bytes received since the previous run]
tick() {
  now=$((now + 60))
  bytes=$((bytes + ${1:-0}))
  echo "$now.00 0.00" >"$tmp/uptime"
  echo "$bytes" >"$tmp/net/eth0/statistics/rx_bytes"
  bash "$here/celeau-autoshutdown.sh" >/dev/null
}

status() { grep "^$1=" "$tmp/state/status" | cut -d= -f2-; }

check() {
  if [ "$2" != "$3" ]; then
    echo "FAIL: $1: expected '$3', got '$2'"
    failures=$((failures + 1))
  fi
}

reset() {
  rm -rf "$tmp/state" "$tmp/ps" "$tmp/ss" "$tmp/lock" "$tmp/keepawake" \
    "$tmp/poweredoff"
  printf 'ENABLED=1\nIDLE_MINUTES=3\nNET_THRESHOLD_KBPS=20\n' >"$tmp/conf"
}

reset
tick
check "first run only samples" "$(status reasons)" "starting"
tick
check "idle starts" "$(status state)" "idle"
check "full delay left" "$(status remaining_seconds)" "180"
tick
tick
check "one minute left" "$(status remaining_seconds)" "60"
check "not yet off" "$([ -e "$tmp/poweredoff" ] && echo off || echo on)" "on"
tick
check "powers off after the delay" "$([ -e "$tmp/poweredoff" ] && echo off || echo on)" "off"

# Each blocker resets the count.
for case in network process ssh lock keepawake; do
  reset
  tick
  tick
  tick
  tick
  traffic=0
  case $case in
    network) traffic=$((60 * 30 * 1024)) ;;
    process) echo "snapraid        snapraid sync" >"$tmp/ps" ;;
    ssh) echo "0 0 100.64.0.1:22 100.64.0.2:50000" >"$tmp/ss" ;;
    lock) touch "$tmp/lock" ;;
    keepawake) touch "$tmp/keepawake" ;;
  esac
  tick "$traffic"
  check "$case keeps it on" "$(status state)" "busy"
  check "$case resets the delay" "$(status remaining_seconds)" "180"
  rm -f "$tmp/ps" "$tmp/ss" "$tmp/lock" "$tmp/keepawake"
  tick
  check "$case then idle again" "$(status remaining_seconds)" "180"
  check "$case never powered off" "$([ -e "$tmp/poweredoff" ] && echo off || echo on)" "on"
done

reset
echo "rsync           rsync --daemon --no-detach" >"$tmp/ps"
tick
tick
check "an idle rsync daemon is ignored" "$(status state)" "idle"

reset
tick
tick
now=$((now + 1000))
tick
check "a long gap starts again" "$(status reasons)" "starting"

reset
printf 'ENABLED=0\n' >"$tmp/conf"
tick
check "disabled" "$(status state)" "disabled"

reset
rm "$tmp/conf"
tick
check "no configuration means disabled" "$(status state)" "disabled"

reset
# The $(...) must reach the file as text.
# shellcheck disable=SC2016
printf 'ENABLED=1\r\nIDLE_MINUTES=1\r\nDRY_RUN=1\r\nSSH_PORT=$(touch %s/pwned)\n' "$tmp" >"$tmp/conf"
tick
tick
tick
check "dry run never powers off" "$([ -e "$tmp/poweredoff" ] && echo off || echo on)" "on"
check "dry run reports it" "$(status state)" "poweroff"
check "the configuration is not executed" "$([ -e "$tmp/pwned" ] && echo yes || echo no)" "no"

# --- Transfers signalled by the apps (ACTIVITY_ROOT) -------------------------
export CELEAU_NOW=1900000000
users=$tmp/users
signal() { # signal ACCOUNT SECONDS_AGO
  mkdir -p "$users/$1/.celeau"
  echo '{"user":"x","kind":"upload"}' >"$users/$1/.celeau/activity.json"
  touch -d "@$((CELEAU_NOW - $2))" "$users/$1/.celeau/activity.json"
}
with_activity() {
  reset
  printf 'ENABLED=1\nIDLE_MINUTES=3\nNET_THRESHOLD_KBPS=20\nACTIVITY_ROOT="%s"\n' \
    "$users" >"$tmp/conf"
  [ -z "${1:-}" ] || printf '%s\n' "$1" >>"$tmp/conf"
}
rm -rf "$users"

with_activity
signal marie 30
tick
tick
tick
check "a fresh signal keeps it on" "$(status state)" "busy"
check "the reason names the account" "$(status reasons)" "transfer:marie"
check "it resets the delay" "$(status remaining_seconds)" "180"

with_activity
rm -rf "$users"
signal marie 600
tick
tick
check "a stale signal is ignored" "$(status state)" "idle"
check "a stale signal leaves no reason" "$(status reasons)" ""

with_activity
rm -rf "$users"
signal marie 30
signal paul 10
signal old 900
tick
tick
check "several accounts, stale ones left out" "$(status reasons)" "transfer:marie transfer:paul"

with_activity
rm -rf "$users"
signal marie -3600
tick
tick
check "a signal dated in the future is ignored" "$(status state)" "idle"

with_activity
rm -rf "$users"
signal "we ird" 5
tick
tick
check "an odd account name cannot break the status file" "$(status reasons)" "transfer:we_ird"

with_activity
rm -rf "$users"
tick
tick
check "an absent folder is ignored" "$(status state)" "idle"

reset
printf 'ENABLED=1\nIDLE_MINUTES=3\nACTIVITY_ROOT=""\n' >"$tmp/conf"
signal marie 5
tick
tick
check "an empty key is ignored" "$(status state)" "idle"

reset
signal marie 5
tick
tick
check "an absent key is ignored" "$(status state)" "idle"

with_activity 'ACTIVITY_MAX_AGE=10'
rm -rf "$users"
signal marie 30
tick
tick
check "the age limit is configurable" "$(status state)" "idle"

# The folder of the Family space has its own .celeau, two folders are allowed.
with_activity
printf 'ACTIVITY_ROOT="%s/nothing:%s/Family"\n' "$tmp" "$tmp" >>"$tmp/conf"
rm -rf "$users" "$tmp/Family"
mkdir -p "$tmp/Family/.celeau"
echo '{}' >"$tmp/Family/.celeau/activity.json"
touch -d "@$((CELEAU_NOW - 20))" "$tmp/Family/.celeau/activity.json"
tick
tick
check "a second folder is read, a missing one skipped" "$(status reasons)" "transfer:Family"

# The transfer must be over for the NAS to go off.
with_activity
rm -rf "$users"
signal marie 30
tick
tick
rm -rf "$users"
tick
tick
tick
tick
check "once the signal is gone it powers off" "$([ -e "$tmp/poweredoff" ] && echo off || echo on)" "off"
unset CELEAU_NOW

if [ "$failures" = 0 ]; then
  echo "All auto shutdown tests passed."
else
  echo "$failures failure(s)."
  exit 1
fi
