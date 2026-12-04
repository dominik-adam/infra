#!/usr/bin/env bash
# Nightly backup of everything stateful on the VPS, restore-tested every run.
# Installed as a systemd timer by scripts/install-backup.sh. Run manually: bash scripts/backup.sh
#
#   /var/backups/vps/daily/<YYYY-MM-DD>/   7 newest kept
#   /var/backups/vps/weekly/<YYYY-MM-DD>/  Sunday copies, 4 newest kept
#
# Contents: cookbook PostgreSQL dump (restore-tested), cookbook uploaded images, infra config/state,
# Docker volumes listed in BACKUP_VOLUMES. A result is pushed to Gatus (external endpoint "backup")
# when GATUS_BACKUP_TOKEN is set, so a missed or failed night shows on status.dominikadam.sk.
#
# This protects against mistakes and broken deploys, NOT against losing the server: copies also need
# to leave the machine (scripts/pull-backup.sh on the laptop, see docs/backups.md).

set -euo pipefail
umask 077

ROOT=${BACKUP_ROOT:-/var/backups/vps}
INFRA=${INFRA_DIR:-/opt/infra}
COOKBOOK_DIR=${COOKBOOK_DIR:-/var/www/cookbook/next-app}
VOLUMES=${BACKUP_VOLUMES:-infra_caddy_data infra_cv-site-data infra_mock-market-data}
KEEP_DAILY=7 KEEP_WEEKLY=4
DAY=$(date -u +%F)
OUT=$ROOT/daily/$DAY
[ -f "$INFRA/compose/.env" ] && GATUS_BACKUP_TOKEN=${GATUS_BACKUP_TOKEN:-$(grep -E '^GATUS_BACKUP_TOKEN=' "$INFRA/compose/.env" | cut -d= -f2- || true)}

log() { echo "$(date -u +%T) $*"; }
report() { # report <success:true|false> <error message>
  [ -n "${GATUS_BACKUP_TOKEN:-}" ] || return 0
  curl -fsS -m 10 -X POST -H "Authorization: Bearer $GATUS_BACKUP_TOKEN" \
    "http://127.0.0.1:8081/api/v1/endpoints/ops_backup/external?success=$1&error=$(printf %s "$2" | jq -sRr @uri 2>/dev/null || echo failed)" \
    >/dev/null || log "warning: could not report to Gatus"
}
on_exit() {
  local rc=$?
  if [ "$rc" -ne 0 ]; then log "BACKUP FAILED (exit $rc)"; report false "backup failed, exit $rc"; fi
}
trap on_exit EXIT

pg() { runuser -u postgres -- psql -X -v ON_ERROR_STOP=1 "$@"; }
row_counts() {
  local db=$1 t
  for t in $(pg -d "$db" -At -c "select table_name from information_schema.tables where table_schema='public' and table_type='BASE TABLE' order by 1"); do
    printf '%s|%s\n' "$t" "$(pg -d "$db" -At -c "select count(*) from public.\"$t\"")"
  done
}

rm -rf "$OUT.partial"; mkdir -p "$OUT.partial" "$ROOT/weekly"
cd "$OUT.partial"

log "cookbook database"
runuser -u postgres -- pg_dump -d cookbook -Fc -Z 6 > cookbook.dump
row_counts cookbook > row-counts.txt
[ -s row-counts.txt ] || { log "no tables counted"; exit 1; }

log "restore test"
pg -d postgres -qc "drop database if exists backup_restore_test" 2>/dev/null
pg -d postgres -qc "create database backup_restore_test"
runuser -u postgres -- pg_restore --no-owner --exit-on-error -d backup_restore_test < cookbook.dump
row_counts backup_restore_test > restored-counts.txt
pg -d postgres -qc "drop database backup_restore_test"
if ! diff -q row-counts.txt restored-counts.txt >/dev/null; then
  diff row-counts.txt restored-counts.txt || true; log "restore test MISMATCH"; exit 1
fi
rm restored-counts.txt
ROWS=$(awk -F'|' '{s+=$2} END {print s}' row-counts.txt)
log "restore test ok: $(wc -l < row-counts.txt) tables, $ROWS rows"

log "cookbook uploads"
dirs=(); for d in ingredients images icons; do [ -d "$COOKBOOK_DIR/public/$d" ] && dirs+=("public/$d"); done
tar -czf cookbook-uploads.tgz -C "$COOKBOOK_DIR" "${dirs[@]}"

log "infra config and state"
tar -czf infra-state.tgz -C "$INFRA" compose/.env state

for v in $VOLUMES; do
  log "volume $v"
  docker run --rm -v "$v":/v:ro -v "$PWD":/out busybox:1.37 tar -czf "/out/volume-$v.tgz" -C /v .
done

sha256sum ./* > SHA256SUMS
rm -rf "$OUT"; mv "$OUT.partial" "$OUT"
[ "$(date -u +%u)" = 7 ] && { rm -rf "$ROOT/weekly/$DAY"; cp -al "$OUT" "$ROOT/weekly/$DAY"; }

prune() { find "$1" -mindepth 1 -maxdepth 1 -type d -name '20*' | sort -r | tail -n +$(($2 + 1)) | xargs -r rm -rf; }
prune "$ROOT/daily" "$KEEP_DAILY"; prune "$ROOT/weekly" "$KEEP_WEEKLY"

ln -sfn "daily/$DAY" "$ROOT/latest"
log "done: $OUT ($(du -sh "$OUT" | cut -f1)), $(find "$ROOT/daily" -mindepth 1 -maxdepth 1 -type d | wc -l) daily, $(find "$ROOT/weekly" -mindepth 1 -maxdepth 1 -type d | wc -l) weekly"
report true ""
