#!/bin/bash
# Wrapper around snapraid: before a `sync`, copies the FileBrowser database
# (container stopped for a few seconds), then runs snapraid with the same
# arguments. Any other snapraid command goes straight through.
#
# Why: the database changes all the time, so it is excluded from SnapRAID
# (docs/guide/01-nas.md, "The FileBrowser database and SnapRAID"). The dated
# copies written here do not change once written: the sync that follows
# protects them with the parity.
#
# Install as /usr/local/sbin/celeau-snapraid and set, on the Pi,
# SNAPRAID_CMD in night_sync.conf to run it (as root, or through sudo -n).
#
# Configuration: /etc/celeau/db_backup.conf (CELEAU_DB_BACKUP_CONF to use
# another file). It is read as a shell file by root: keep it owned by root
# and not writable by anyone else.
#
# Never print "sync OK", "sync FAILED", "scrub OK" or "scrub FAILED" here:
# the night journal is parsed for those words. Problems are written as ERROR.

conf=${CELEAU_DB_BACKUP_CONF:-/etc/celeau/db_backup.conf}

DB_FILE=
BACKUP_DIR=
CONTAINER=filebrowser
KEEP=14
SNAPRAID_BIN=/usr/bin/snapraid
STOP_TIMEOUT=30

conf_ok=0
if [ -r "$conf" ]; then
  # shellcheck disable=SC1090
  . "$conf"
  conf_ok=1
fi

is_sync=0
for arg in "$@"; do
  if [ "$arg" = sync ]; then is_sync=1; fi
done

backup() {
  if [ "$conf_ok" != 1 ]; then
    echo "db backup ERROR (cannot read $conf)"
    return
  fi
  if [ -z "$DB_FILE" ] || [ -z "$BACKUP_DIR" ]; then
    echo "db backup ERROR (DB_FILE or BACKUP_DIR not set)"
    return
  fi
  if [ ! -f "$DB_FILE" ]; then
    echo "db backup ERROR (no file $DB_FILE)"
    return
  fi
  if ! mkdir -p "$BACKUP_DIR"; then
    echo "db backup ERROR (cannot create $BACKUP_DIR)"
    return
  fi

  local name out running
  name=$(basename "$DB_FILE")
  out="$BACKUP_DIR/${name%.*}-$(date +%Y-%m-%d_%H%M%S).${name##*.}"

  running=$(docker inspect -f '{{.State.Running}}' "$CONTAINER" 2>/dev/null)
  if [ "$running" = true ]; then
    if ! docker stop -t "$STOP_TIMEOUT" "$CONTAINER" >/dev/null; then
      echo "db backup ERROR (container $CONTAINER did not stop)"
      return
    fi
    if cp -p "$DB_FILE" "$out"; then
      echo "db backup done: $out"
    else
      echo "db backup ERROR (copy to $out)"
      rm -f "$out"
    fi
    docker start "$CONTAINER" >/dev/null ||
      echo "db backup ERROR (container $CONTAINER did not start again)"
  else
    # Container not running: nothing writes to the file, copy it as it is.
    # It is not started: whoever stopped it had a reason.
    if cp -p "$DB_FILE" "$out"; then
      echo "db backup done (container not running): $out"
    else
      echo "db backup ERROR (copy to $out)"
      rm -f "$out"
    fi
  fi

  # Keep the KEEP most recent copies of this database.
  case $KEEP in
    '' | *[!0-9]* | 0) return ;;
  esac
  local prefix=${name%.*}- old
  # Sorted by name, not by time: cp -p keeps the time of the database, and
  # the date stamp in the name sorts in order.
  # shellcheck disable=SC2012
  ls -1 "$BACKUP_DIR/$prefix"*."${name##*.}" 2>/dev/null |
    sort -r |
    tail -n +$((KEEP + 1)) |
    while IFS= read -r old; do rm -f -- "$old"; done
}

if [ "$is_sync" = 1 ]; then
  backup
fi

exec "$SNAPRAID_BIN" "$@"
