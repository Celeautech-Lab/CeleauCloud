#!/usr/bin/env bash
# Tests night_sync.sh with a fake ssh, wakeonlan, sleep and flock.
# Run: bash server/pi/test_night_sync.sh

set -u
here=$(cd "$(dirname "$0")" && pwd)
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
mkdir -p "$tmp/bin"

# ssh: the last argument is the command run on the NAS. "exit" is the probe:
# it fails the first FAKE_DOWN_TRIES times, then answers.
cat >"$tmp/bin/ssh" <<'EOF'
#!/bin/sh
for last; do :; done
echo "ssh $*" >>"$FAKE/calls"
case "$last" in
  exit)
    n=$(cat "$FAKE/probes" 2>/dev/null || echo 0)
    n=$((n + 1))
    echo "$n" >"$FAKE/probes"
    [ "$n" -gt "${FAKE_DOWN_TRIES:-0}" ]
    exit $?
    ;;
  *"df -P"*) cat "$FAKE/df" 2>/dev/null; exit 0 ;;
  *smartctl*)
    # 127: not installed, nothing but an error. Other codes are flags.
    if [ "${FAKE_SMART_CODE:-0}" = 127 ]; then echo "smartctl: command not found" >&2; exit 127; fi
    cat "$FAKE/smart" 2>/dev/null; exit "${FAKE_SMART_CODE:-0}" ;;
  *scrub*) echo "Scrubbing..."; exit "${FAKE_SCRUB_CODE:-0}" ;;
  *sync*) echo "Syncing..."; exit "${FAKE_SYNC_CODE:-0}" ;;
  *poweroff*) echo "poweroff" >>"$FAKE/power"; exit 0 ;;
esac
exit 0
EOF
cat >"$tmp/bin/wakeonlan" <<'EOF'
#!/bin/sh
echo "$*" >>"$FAKE/wake"
EOF
cat >"$tmp/bin/sleep" <<'EOF'
#!/bin/sh
exit 0
EOF
# flock: FAKE_LOCKED=1 means another run holds the lock.
cat >"$tmp/bin/flock" <<'EOF'
#!/bin/sh
[ "${FAKE_LOCKED:-0}" != 1 ]
EOF
chmod +x "$tmp/bin/"*

export FAKE=$tmp
export PATH="$tmp/bin:$PATH"
export CELEAU_SYNC_CONF=$tmp/night_sync.conf

failures=0
check() {
  if [ "$2" != "$3" ]; then
    echo "FAIL: $1: expected '$3', got '$2'"
    failures=$((failures + 1))
  fi
}

today=$(date +%u)
other=$((today % 7 + 1))

# reset [extra config lines...]
reset() {
  rm -f "$tmp/calls" "$tmp/probes" "$tmp/wake" "$tmp/power" "$tmp/log" "$tmp/df" "$tmp/smart"
  unset FAKE_DOWN_TRIES FAKE_SYNC_CODE FAKE_SCRUB_CODE FAKE_LOCKED FAKE_SMART_CODE
  {
    echo 'NAS_SSH="nas-user@100.64.0.1"'
    echo 'NAS_MAC="AA:BB:CC:DD:EE:FF"'
    echo "LOG_FILE=\"$tmp/log\""
    echo "LOCK_FILE=\"$tmp/lock\""
    echo "SCRUB_DAY=$other"
    echo 'WAKE_WAIT_MAX=9'
    echo 'WAKE_POLL=3'
    for line in "$@"; do echo "$line"; done
  } >"$tmp/night_sync.conf"
  rmdir "$tmp/lock.d" 2>/dev/null
}

run() { bash "$here/night_sync.sh" >"$tmp/stdout" 2>"$tmp/stderr"; echo $?; }
log() { cat "$tmp/log" 2>/dev/null; }
count() {
  [ -f "$tmp/${2:-calls}" ] || { echo 0; return; }
  grep -c "$1" "$tmp/${2:-calls}" || true
}
has() { log | grep -q "$1" && echo yes || echo no; }

# The block of a run: only the lines the app reads, in order.
lines() { log | grep -E '^(=== |sync |scrub |smart |disk )' | sed -E 's/[0-9]{4}-[0-9]{2}-[0-9]{2} [0-9]{2}:[0-9]{2}:[0-9]{2}/DATE/'; }

reset
check "the NAS is on and the sync works: exit code" "$(run)" "0"
check "journal of a good night" "$(lines)" "=== DATE start ===
sync OK
=== DATE end ==="
check "a NAS that is on is not woken" "$(count . wake)" "0"
check "one probe only" "$(cat "$tmp/probes")" "1"
check "snapraid sync with the configured file" "$(count 'sudo -n snapraid -c /etc/snapraid.conf sync')" "1"
check "no scrub on another day" "$(count scrub)" "0"
check "nothing powered off" "$(count . power)" "0"
check "the timestamps are YYYY-MM-DD HH:MM:SS" "$(log | grep -cE '^=== [0-9]{4}-[0-9]{2}-[0-9]{2} [0-9]{2}:[0-9]{2}:[0-9]{2} (start|end) ===$')" "2"

# Each run adds its block.
run >/dev/null
check "two runs, two blocks" "$(log | grep -c ' start ===')" "2"

reset 'AUTOSHUTDOWN_INSTALLED="yes"'
export FAKE_DOWN_TRIES=2
check "a sleeping NAS: exit code" "$(run)" "0"
check "wakeonlan with the MAC of the config" "$(cat "$tmp/wake")" "AA:BB:CC:DD:EE:FF"
check "it waited, then synced" "$(count 'snapraid.* sync')" "1"
check "probes: the first, then two more before it answers" "$(cat "$tmp/probes")" "3"
check "with an auto shutdown the NAS is left on" "$(count . power)" "0"
check "a woken NAS: the journal" "$(lines)" "=== DATE start ===
sync OK
=== DATE end ==="

reset 'AUTOSHUTDOWN_INSTALLED="no"'
export FAKE_DOWN_TRIES=1
check "no auto shutdown, NAS woken: exit code" "$(run)" "0"
check "the script powers off what it woke" "$(count poweroff power)" "1"
check "it asked ssh to do it" "$(count 'systemctl poweroff')" "1"
check "the power off comes before the end" "$(log | grep -n -E 'powering|end ===' | cut -d: -f2- | sed -E 's/ [0-9-]+ [0-9:]+//' | tr '\n' '|')" "powering the NAS off|=== end ===|"

reset 'AUTOSHUTDOWN_INSTALLED="no"'
check "no auto shutdown, NAS already on: exit code" "$(run)" "0"
check "what was already on is not powered off" "$(count . power)" "0"

reset 'AUTOSHUTDOWN_INSTALLED="no"'
export FAKE_DOWN_TRIES=1 FAKE_SYNC_CODE=2
check "a failed sync still powers off what it woke: exit code" "$(run)" "1"
check "…once, and says so" "$(count . power)" "1"

reset
export FAKE_DOWN_TRIES=9999
check "an unreachable NAS: exit code" "$(run)" "1"
check "journal of an unreachable NAS" "$(lines)" "=== DATE start ===
sync FAILED (server unreachable)
=== DATE end ==="
check "it woke it" "$(cat "$tmp/wake")" "AA:BB:CC:DD:EE:FF"
check "WAKE_WAIT_MAX / WAKE_POLL = 3 tries, plus the first probe" "$(cat "$tmp/probes")" "4"
check "no sync attempted" "$(count 'snapraid.* sync')" "0"
check "nothing powered off" "$(count . power)" "0"

reset
export FAKE_SYNC_CODE=3
check "a failed sync: exit code" "$(run)" "1"
check "its code is in the journal" "$(lines)" "=== DATE start ===
sync FAILED (3)
=== DATE end ==="

reset "SCRUB_DAY=$today"
check "scrub day: exit code" "$(run)" "0"
check "the weekly scrub follows a good sync" "$(lines)" "=== DATE start ===
sync OK
scrub OK
=== DATE end ==="
check "scrub -p 5 -o 10" "$(count 'scrub -p 5 -o 10')" "1"

reset "SCRUB_DAY=$today"
export FAKE_SCRUB_CODE=4
check "a failed scrub: exit code" "$(run)" "1"
check "its code is in the journal" "$(lines)" "=== DATE start ===
sync OK
scrub FAILED (4)
=== DATE end ==="

reset "SCRUB_DAY=$today"
export FAKE_SYNC_CODE=1
run >/dev/null
check "no scrub after a failed sync" "$(count scrub)" "0"

reset "SCRUB_DAY=0"
run >/dev/null
check "SCRUB_DAY=0: never" "$(count scrub)" "0"

reset "SCRUB_DAY=$today" 'SCRUB_ARGS="-p 1 -o 3"'
run >/dev/null
check "the scrub options are the config's" "$(count 'scrub -p 1 -o 3')" "1"

reset 'SSH_KEY="/home/example/.ssh/key"'
run >/dev/null
check "the private key is passed to ssh" "$(grep -c -- '-i /home/example/.ssh/key' "$tmp/calls")" "2"

reset
export FAKE_LOCKED=1
check "a second run leaves quietly" "$(run)" "0"
check "…writes nothing in the journal" "$(log | wc -l | tr -d ' ')" "0"
check "…and touches nothing" "$(count . calls)" "0"

# Without flock (or with LOCK_METHOD=dir) the lock is a folder.
reset LOCK_METHOD=dir
mkdir "$tmp/lock.d"
check "a held folder lock: exit code" "$(run)" "0"
check "…leaves the journal alone" "$(log | wc -l | tr -d ' ')" "0"
check "…and the lock stays its owner's" "$([ -d "$tmp/lock.d" ] && echo held)" "held"
rmdir "$tmp/lock.d"
check "a free folder lock: exit code" "$(run)" "0"
check "…runs" "$(has 'sync OK')" "yes"
check "…and is released" "$([ -d "$tmp/lock.d" ] && echo held || echo free)" "free"

reset 'DISK_MOUNTS="/srv/pool"' 'SMART_DISKS="sda sdb"'
printf 'Filesystem 1024-blocks Used Available Capacity Mounted on\n/dev/x 100 93 7 93%% /srv/pool\n' >"$tmp/df"
cat >"$tmp/smart" <<'SM'
SMART overall-health self-assessment test result: PASSED
  5 Reallocated_Sector_Ct   0x0033   100   100   036    Pre-fail  Always       -       0
197 Current_Pending_Sector  0x0012   100   100   000    Old_age   Always       -       2
198 Offline_Uncorrectable   0x0010   100   100   000    Old_age   Offline      -       0
SM
check "warnings: exit code" "$(run)" "0"
check "disk and SMART warnings, before the end line" "$(lines)" "=== DATE start ===
sync OK
disk FULL /srv/pool 93
smart WARNING sda 197 Current_Pending_Sector = 2
smart WARNING sdb 197 Current_Pending_Sector = 2
=== DATE end ==="

reset 'DISK_MOUNTS="/srv/pool"' 'DISK_FULL_PERCENT=95' 'SMART_DISKS="sda"'
printf 'h\n/dev/x 100 93 7 93%% /srv/pool\n' >"$tmp/df"
printf 'SMART overall-health self-assessment test result: FAILED!\n' >"$tmp/smart"
run >/dev/null
check "under the limit: no disk line; a failed SMART verdict is reported" "$(lines)" "=== DATE start ===
sync OK
smart WARNING sda health check failed
=== DATE end ==="

reset
printf 'h\n/dev/x 100 99 1 99%% /srv/pool\n' >"$tmp/df"
run >/dev/null
check "nothing configured: nothing checked" "$(count df)" "0"

# A disk that cannot be read never passes for a healthy one.
reset 'DISK_MOUNTS="/srv/pool"' 'SMART_DISKS="sda sdb"'
export FAKE_SMART_CODE=127
check "no smartctl, no df: exit code" "$(run)" "0"
check "both are said unreadable" "$(lines)" "=== DATE start ===
sync OK
disk UNREADABLE /srv/pool
smart UNREADABLE sda
smart UNREADABLE sdb
=== DATE end ==="

reset 'SMART_DISKS="sdz"'
printf 'smartctl 7.3\nSmartctl open device: /dev/sdz failed: No such device\n' >"$tmp/smart"
run >/dev/null
check "an answer without a verdict is unreadable" "$(log | grep '^smart ')" "smart UNREADABLE sdz"

reset 'SMART_DISKS="sda"'
printf 'SMART Health Status: OK\n' >"$tmp/smart"
run >/dev/null
check "a healthy SAS disk: nothing" "$(log | grep -c '^smart ')" "0"

reset 'SMART_DISKS="sda"'
printf 'SMART Health Status: FAILURE PREDICTION THRESHOLD EXCEEDED [asc=5d, ascq=0]\n' >"$tmp/smart"
run >/dev/null
check "a failing SAS disk is reported" "$(log | grep '^smart ')" "smart WARNING sda health check failed"

reset 'SMART_DISKS="sda"'
printf 'SMART overall-health self-assessment test result: PASSED\n' >"$tmp/smart"
export FAKE_SMART_CODE=4
run >/dev/null
check "a verdict counts, whatever the exit code of smartctl" "$(log | grep -c '^smart ')" "0"

# A bad config is an error, not a silent night.
reset
rm "$tmp/night_sync.conf"
check "no config file" "$(run)" "2"
check "…and says so" "$(grep -c 'cannot read' "$tmp/stderr")" "1"
reset
sed -i '/NAS_MAC/d' "$tmp/night_sync.conf"
check "no MAC address" "$(run)" "2"
check "…and says which key" "$(grep -c 'NAS_MAC' "$tmp/stderr")" "1"

# Where the settings come from. A copy of the script reads them under $tmp
# instead of /etc/celeau, installed under the name CeleauCloud 3.0 used: the
# name of the file must not matter.
mkdir -p "$tmp/etc" "$tmp/home"
sed "s#/etc/celeau#$tmp/etc#g" "$here/night_sync.sh" >"$tmp/synchro_nuit.sh"
# Settings of one run; $1 is the file, the other arguments are extra lines.
conf() {
  file=$1
  shift
  {
    echo 'NAS_SSH="nas-user@100.64.0.1"'
    echo 'NAS_MAC="AA:BB:CC:DD:EE:FF"'
    echo "LOCK_FILE=\"$tmp/lock\""
    echo "SCRUB_DAY=$other"
    for line in "$@"; do echo "$line"; done
  } >"$file"
}
installed() {
  (
    unset CELEAU_SYNC_CONF
    HOME=$tmp/home bash "$tmp/synchro_nuit.sh" >"$tmp/stdout" 2>"$tmp/stderr"
    echo $?
  )
}
clean() {
  reset
  rm -f "${tmp:?}/etc/"* "${tmp:?}/home/"* "$tmp/new.log" "$tmp/old.log" "$tmp/env.log"
}
written() { [ -e "$1" ] && echo yes || echo no; }

clean
conf "$tmp/etc/night_sync.conf" "LOG_FILE=\"$tmp/new.log\""
check "the new config path is read" "$(installed)" "0"
check "…its journal is written" "$(written "$tmp/new.log")" "yes"

clean
conf "$tmp/etc/synchro.conf" "LOG_FILE=\"$tmp/old.log\""
check "a 3.0 config is still read" "$(installed)" "0"
check "…its journal is written" "$(written "$tmp/old.log")" "yes"

clean
conf "$tmp/etc/night_sync.conf" "LOG_FILE=\"$tmp/new.log\""
conf "$tmp/etc/synchro.conf" "LOG_FILE=\"$tmp/old.log\""
installed >/dev/null
check "the new config wins over the old one" "$(written "$tmp/new.log")$(written "$tmp/old.log")" "yesno"

clean
conf "$tmp/etc/night_sync.conf" "LOG_FILE=\"$tmp/new.log\""
conf "$tmp/env.conf" "LOG_FILE=\"$tmp/env.log\""
(
  export CELEAU_SYNC_CONF=$tmp/env.conf
  HOME=$tmp/home bash "$tmp/synchro_nuit.sh" >/dev/null 2>&1
)
check "CELEAU_SYNC_CONF wins over both" "$(written "$tmp/env.log")$(written "$tmp/new.log")" "yesno"

clean
check "no config at all" "$(installed)" "2"
check "…names the new path" "$(grep -c 'night_sync\.conf' "$tmp/stderr")" "1"

# The journal when the config does not name one.
clean
conf "$tmp/etc/night_sync.conf"
installed >/dev/null
check "default journal of a new install" "$(written "$tmp/home/night_sync.log")$(written "$tmp/home/synchro.log")" "yesno"

clean
conf "$tmp/etc/night_sync.conf"
echo "from 3.0" >"$tmp/home/synchro.log"
installed >/dev/null
check "an existing 3.0 journal goes on" "$(written "$tmp/home/night_sync.log")" "no"
check "…appended to" "$(grep -c 'start ===' "$tmp/home/synchro.log")" "1"

clean
conf "$tmp/etc/synchro.conf"
installed >/dev/null
check "a 3.0 config keeps the 3.0 journal name" "$(written "$tmp/home/night_sync.log")$(written "$tmp/home/synchro.log")" "noyes"


if [ "$failures" = 0 ]; then
  echo "All night sync tests passed."
else
  echo "$failures failure(s)."
  exit 1
fi
