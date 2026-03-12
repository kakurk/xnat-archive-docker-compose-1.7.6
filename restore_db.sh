#!/usr/bin/env bash
set -euo pipefail

# Simplified restore script (custom-format dumps only)
# Assumes backup was created with: pg_dump --no-owner --no-privileges -Fc -U <user> <dbname> > snapshot.dump

# Configuration (override via environment)
: "${BACKUP_FILE:=/backups/xnat_snapshot.dump}"
: "${PGHOST:=xnat-db}"
: "${PGPORT:=5432}"
: "${PGSUPERUSER:=postgres}"
: "${PGPASSWORD:=secret}"
: "${TARGET_DB:=xnat}"
: "${OWNER:=xnat}"
: "${OWNER_PASS:=xnat}"
: "${WIPE_EXISTING_DB:=yes}"       # yes/no
: "${UPDATE_SITEURL:=yes}"         # yes/no
: "${SITE_URL:=https://xnat-archive.bu.edu}"

export PGPASSWORD

log(){ printf '%s %s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "$*"; }

log "Starting restore (custom-format only)"
log "Backup file: ${BACKUP_FILE}"
[ -f "${BACKUP_FILE}" ] || { log "ERROR: backup file not found: ${BACKUP_FILE}"; exit 1; }

# Wait for Postgres
log "Waiting for Postgres at ${PGHOST}:${PGPORT}..."
until pg_isready -h "${PGHOST}" -p "${PGPORT}" -U "${PGSUPERUSER}" >/dev/null 2>&1; do
  sleep 1
done
log "Postgres ready"

# Ensure owner role exists
#log "Ensuring owner role '${OWNER_ROLE}' exists"
#psql -h "${PGHOST}" -p "${PGPORT}" -U "${PGSUPERUSER}" -c "CREATE USER ${OWNER} WITH PASSWORD '${OWNER_PASS}';"

# Drop & recreate database if requested
DB_EXISTS="$(PGPASSWORD="${PGPASSWORD}" psql -tA -h "${PGHOST}" -p "${PGPORT}" -U "${PGSUPERUSER}" -d postgres -c "SELECT 1 FROM pg_database WHERE datname='${TARGET_DB}'" || true)"
if [ "${DB_EXISTS}" = "1" ]; then
  log "Database ${TARGET_DB} exists"
  if [ "${WIPE_EXISTING_DB,,}" = "yes" ]; then
    log "Dropping database ${TARGET_DB}..."
    dropdb -h "${PGHOST}" -p "${PGPORT}" -U "${PGSUPERUSER}" "${TARGET_DB}"
    log "Dropped ${TARGET_DB}"
  else
    log "WIPE_EXISTING_DB=no; proceeding to restore into existing DB"
  fi
else
  log "Database ${TARGET_DB} does not exist"
fi

log "Creating database ${TARGET_DB} owned by ${OWNER} (if missing)..."
psql -v ON_ERROR_STOP=1 -h "${PGHOST}" -p "${PGPORT}" -U "${PGSUPERUSER}" -d postgres -c "CREATE DATABASE \"${TARGET_DB}\" OWNER \"${OWNER}\";"

# Prepare log
LOGDIR="/backups"
mkdir -p "${LOGDIR}"
LOGFILE="${LOGDIR}/pg_restore-$(date -u +%Y%m%dT%H%M%SZ).log"
log "Restore log: ${LOGFILE}"

# Run pg_restore with --role to assign ownership to OWNER
log "Running pg_restore --role='${OWNER}' --clean into ${TARGET_DB}"
pg_restore \
  --verbose \
  --clean \
  --role="${OWNER}" \
  --dbname="postgresql://${PGSUPERUSER}@${PGHOST}:${PGPORT}/${TARGET_DB}" \
  "${BACKUP_FILE}" 2>&1 | tee "${LOGFILE}"

log "pg_restore completed. Inspect ${LOGFILE} for errors."

# Optional: update site URL preference (if desired)
if [ "${UPDATE_SITEURL,,}" = "yes" ]; then
  log "Updating siteUrl to ${SITE_URL}"
  psql -v ON_ERROR_STOP=1 -h "${PGHOST}" -p "${PGPORT}" -U "${OWNER}" -d "${TARGET_DB}" -c "UPDATE xhbm_preference SET value='${SITE_URL}' WHERE name='siteUrl';"
  log "siteUrl updated"
fi

log "Restore script finished. Start or restart xnat-web on the host (e.g., sudo docker compose start xnat-web) and monitor logs."
