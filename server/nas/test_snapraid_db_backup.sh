#!/usr/bin/env bash
# Tests snapraid_db_backup.sh with a fake docker and a fake snapraid.
# Run: bash server/nas/test_snapraid_db_backup.sh

set -u
here=$(cd "$(dirname "$0")" && pwd)
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
mkdir -p "$tmp/bin" "$tmp/db"

# Fake docker: state in $FAKE/running, every call appended to $FAKE/docker.log.
cat >"$tmp/bin/docker" <<'EOF'
#!/bin/sh
echo "$*" >>"$FAKE/docker.log"
case $1 in
  inspect) cat "$FAKE/running" 2>/dev/null; exit 0 ;;
  stop) [ -e "$FAKE/stop_fails" ] && exit 1; echo false >"$FAKE/running" ;;
  start) echo true >"$FAKE/running" ;;
esac
exit 0
EOF
# Fake snapraid: records its arguments and whether the database was being
# copied while the container ran; exits with $FAKE/code.
cat >"$tmp/bin/snapraid" <<'EOF'
#!/bin/sh
echo "$*" >"$FAKE/snapraid.args"
exit "$(cat "$FAKE/code" 2>/dev/null || echo 0)"
EOF
chmod +x "$tmp/bin/"*

export FAKE=$tmp
export PATH="$tmp/bin:$PATH"
export CELEAU_DB_BACKUP_CONF=$tmp/conf

cat >"$tmp/conf" <<EOF
DB_FILE="$tmp/db/filebrowser.db"
BACKUP_DIR="$tmp/backup"
CONTAINER="filebrowser"
KEEP=3
SNAPRAID_BIN="$tmp/bin/snapraid"
EOF
echo data >"$tmp/db/filebrowser.db"

failures=0
check() {
  if [ "$2" != "$3" ]; then
    echo "FAIL: $1: expected '$3', got '$2'"
    failures=$((failures + 1))
  fi
}

reset() {
  rm -rf "$tmp/backup" "$tmp/docker.log" "$tmp/snapraid.args" "$tmp/stop_fails" "$tmp/code"
  echo true >"$tmp/running"
}

run() { bash "$here/snapraid_db_backup.sh" "$@" >"$tmp/out" 2>&1; echo $? >"$tmp/rc"; }
copies() { ls "$tmp/backup" 2>/dev/null | wc -l | tr -d ' '; }

# 1. sync: stop, copy, start, then snapraid with the same arguments.
reset
run -c /etc/snapraid.conf sync
check "sync: one copy" "$(copies)" 1
check "sync: copy content" "$(cat "$tmp"/backup/filebrowser-*.db)" data
check "sync: docker calls" "$(cut -d' ' -f1 "$tmp/docker.log" | tr '\n' ' ')" "inspect stop start "
check "sync: container running again" "$(cat "$tmp/running")" true
check "sync: snapraid args" "$(cat "$tmp/snapraid.args")" "-c /etc/snapraid.conf sync"
check "sync: exit code" "$(cat "$tmp/rc")" 0
grep -q '^db backup done: ' "$tmp/out" || { echo "FAIL: sync: no done line"; failures=$((failures + 1)); }

# 2. scrub: no copy, no docker call.
reset
run -c /etc/snapraid.conf scrub -p 5 -o 10
check "scrub: no copy" "$(copies)" 0
check "scrub: no docker call" "$(cat "$tmp/docker.log" 2>/dev/null)" ""
check "scrub: snapraid args" "$(cat "$tmp/snapraid.args")" "-c /etc/snapraid.conf scrub -p 5 -o 10"

# 3. The exit code of snapraid is passed on.
reset
echo 2 >"$tmp/code"
run -c /etc/snapraid.conf sync
check "exit code passed on" "$(cat "$tmp/rc")" 2

# 4. Container not running: copy, and do not start it.
reset
echo false >"$tmp/running"
run sync
check "stopped: one copy" "$(copies)" 1
check "stopped: still stopped" "$(cat "$tmp/running")" false
check "stopped: no start" "$(grep -c '^start' "$tmp/docker.log")" 0

# 5. The container does not stop: no copy, snapraid still runs.
reset
touch "$tmp/stop_fails"
run sync
check "stop fails: no copy" "$(copies)" 0
check "stop fails: snapraid ran" "$(cat "$tmp/snapraid.args")" sync
grep -q 'db backup ERROR (container filebrowser did not stop)' "$tmp/out" ||
  { echo "FAIL: stop fails: no error line"; failures=$((failures + 1)); }

# 6. Only KEEP copies are kept, the most recent ones (by name).
reset
mkdir -p "$tmp/backup"
for d in 2001-01-01_000000 2001-01-02_000000 2001-01-03_000000 2001-01-04_000000; do
  echo old >"$tmp/backup/filebrowser-$d.db"
done
touch "$tmp/backup/other.txt"
run sync
check "keep: count" "$(ls "$tmp"/backup/filebrowser-*.db | wc -l | tr -d ' ')" 3
[ -e "$tmp/backup/filebrowser-2001-01-01_000000.db" ] &&
  { echo "FAIL: keep: oldest copy not removed"; failures=$((failures + 1)); }
[ -e "$tmp/backup/filebrowser-2001-01-04_000000.db" ] ||
  { echo "FAIL: keep: a recent copy was removed"; failures=$((failures + 1)); }
[ -e "$tmp/backup/other.txt" ] ||
  { echo "FAIL: keep: removed a file that is not a copy"; failures=$((failures + 1)); }

# 7. No configuration: error line, snapraid still runs.
reset
CELEAU_DB_BACKUP_CONF=$tmp/missing bash "$here/snapraid_db_backup.sh" sync >"$tmp/out" 2>&1
grep -q 'db backup ERROR (cannot read' "$tmp/out" ||
  { echo "FAIL: no conf: no error line"; failures=$((failures + 1)); }

# 8. Missing database: error line, snapraid still runs.
reset
mv "$tmp/db/filebrowser.db" "$tmp/db/moved"
run sync
check "no db: snapraid ran" "$(cat "$tmp/snapraid.args")" sync
grep -q 'db backup ERROR (no file' "$tmp/out" ||
  { echo "FAIL: no db: no error line"; failures=$((failures + 1)); }
mv "$tmp/db/moved" "$tmp/db/filebrowser.db"

# 9. Nothing printed may look like a result line of the night journal.
reset
run sync
touch "$tmp/stop_fails"
bash "$here/snapraid_db_backup.sh" sync >>"$tmp/out" 2>&1
if grep -qE '\b(sync|scrub) (OK|FAILED)\b' "$tmp/out"; then
  echo "FAIL: output contains a journal result word"
  failures=$((failures + 1))
fi

if [ "$failures" -ne 0 ]; then
  echo "$failures failure(s)"
  exit 1
fi
echo "All snapraid_db_backup tests passed"
