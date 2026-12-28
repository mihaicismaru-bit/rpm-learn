#!/bin/sh
# RPM LEARN — encrypted backup of the `rpm` schema, for Synology Task Scheduler (daily).
# Covers course data and memberships. Logins live in Supabase Auth and are NOT included.
# Usage: rpm-backup.sh /path/to/rpm-backup.env
set -eu
umask 077
. "${1:?Usage: rpm-backup.sh config.env}"
: "${RPM_DB_URL:?}" "${RPM_BACKUP_DIR:?}" "${RPM_PASSPHRASE_FILE:?}"
KEEP="${RPM_KEEP_DAYS:-30}"
IMAGE="${RPM_PG_IMAGE:-postgres:17-alpine}"
case "$KEEP" in ''|*[!0-9]*) echo "RPM_KEEP_DAYS must be a number" >&2; exit 2;; esac
[ -s "$RPM_PASSPHRASE_FILE" ] || { echo "Passphrase file is missing or empty" >&2; exit 2; }
mkdir -p "$RPM_BACKUP_DIR"
work="$(mktemp -d "$RPM_BACKUP_DIR/.work.XXXXXX")"
trap 'rm -rf "$work"' EXIT INT TERM
export PGDATABASE="$RPM_DB_URL"   # passed by environment so that the password is not in the process list
if [ "${RPM_PG_MODE:-docker}" = local ]; then
  pg_dump -d "$PGDATABASE" -Fc --no-owner --no-acl -n rpm -f "$work/rpm.dump"
else
  docker run --rm -e PGDATABASE "$IMAGE" sh -c 'pg_dump -d "$PGDATABASE" -Fc --no-owner --no-acl -n rpm' > "$work/rpm.dump"
fi
[ -s "$work/rpm.dump" ] || { echo "RPM_BACKUP_EMPTY" >&2; exit 1; }
openssl enc -aes-256-cbc -pbkdf2 -iter 600000 -salt -in "$work/rpm.dump" -out "$work/rpm.enc" -pass "file:$RPM_PASSPHRASE_FILE"
name="rpm-$(date -u +%Y%m%dT%H%M%SZ).dump.enc"
mv "$work/rpm.enc" "$RPM_BACKUP_DIR/$name"
(cd "$RPM_BACKUP_DIR" && sha256sum "$name" > "$name.sha256")
# Old files are removed only after a new backup exists.
find "$RPM_BACKUP_DIR" -maxdepth 1 -type f -name 'rpm-*.dump.enc*' -mtime "+$KEEP" -exec rm -f {} +
echo "RPM_BACKUP_PASS $name"
