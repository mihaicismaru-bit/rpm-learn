#!/bin/sh
# Decrypts a backup and restores it into a throwaway database. It never touches Supabase.
# Usage: rpm-restore-check.sh config.env [backup-file]
set -eu
umask 077
. "${1:?Usage: rpm-restore-check.sh config.env [backup-file]}"
: "${RPM_BACKUP_DIR:?}" "${RPM_PASSPHRASE_FILE:?}"
file="${2:-$(ls -1 "$RPM_BACKUP_DIR"/rpm-*.dump.enc | sort | tail -n 1)}"
[ -f "$file" ] || { echo "No backup found" >&2; exit 2; }
(cd "$(dirname "$file")" && sha256sum -c "$(basename "$file").sha256" >/dev/null) || { echo "RPM_BACKUP_CHECKSUM_FAILED" >&2; exit 1; }
work="$(mktemp -d)"; box="rpm-restore-$$"
COUNTS="SELECT 'tenants=' || (SELECT count(*) FROM rpm.tenants) || ' learners=' || (SELECT count(*) FROM rpm.learners) || ' events=' || (SELECT count(*) FROM rpm.lesson_events) || ' reviews=' || (SELECT count(*) FROM rpm.review_records)"
cleanup() { rm -rf "$work"; if [ "${RPM_PG_MODE:-docker}" = local ]; then dropdb --if-exists "rpm_restore_$$"; else docker rm -f "$box" >/dev/null 2>&1 || true; fi; }
trap cleanup EXIT INT TERM
openssl enc -d -aes-256-cbc -pbkdf2 -iter 600000 -in "$file" -out "$work/rpm.dump" -pass "file:$RPM_PASSPHRASE_FILE"
# Policies in the dump name this role, which a fresh server does not have.
ROLE="CREATE ROLE rpm_runtime NOLOGIN"
if [ "${RPM_PG_MODE:-docker}" = local ]; then
  createdb "rpm_restore_$$"
  psql -Atqc "SELECT 1 FROM pg_roles WHERE rolname='rpm_runtime'" -d "rpm_restore_$$" | grep -q 1 || psql -qc "$ROLE" -d "rpm_restore_$$"
  pg_restore --exit-on-error --no-owner --no-acl -d "rpm_restore_$$" "$work/rpm.dump"
  counts="$(psql -v ON_ERROR_STOP=1 -Atqc "$COUNTS" -d "rpm_restore_$$")"
else
  docker run -d --name "$box" --network none -e POSTGRES_HOST_AUTH_METHOD=trust "${RPM_PG_IMAGE:-postgres:17-alpine}" >/dev/null
  i=0; until docker exec "$box" psql -h 127.0.0.1 -U postgres -qc 'SELECT 1' >/dev/null 2>&1; do i=$((i+1)); [ "$i" -lt 60 ] || { echo "Test database did not start" >&2; exit 1; }; sleep 1; done
  docker exec "$box" psql -U postgres -qc "$ROLE"
  docker exec -i "$box" pg_restore -U postgres --exit-on-error --no-owner --no-acl -d postgres < "$work/rpm.dump"
  counts="$(docker exec "$box" psql -U postgres -v ON_ERROR_STOP=1 -Atqc "$COUNTS")"
fi
echo "RPM_RESTORE_CHECK_PASS $(basename "$file") $counts"
