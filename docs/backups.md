# Backups

Nightly at ~03:15 UTC (systemd timer `vps-backup.timer`, [`scripts/backup.sh`](../scripts/backup.sh)).

| What | How |
|---|---|
| Cookbook database | `pg_dump -Fc`, **restored into a scratch database every night**, with exact row counts compared table by table; the backup fails on any mismatch |
| Cookbook images | `public/ingredients`, `public/images`, `public/icons` |
| Infra config and state | `compose/.env`, `state/` (deployed image tags, deploy log) |
| Docker volumes | `BACKUP_VOLUMES` (now: Caddy's certificates, cv-site's SQLite `infra_cv-site-data` and mock-market's `infra_mock-market-data`; restore each `snapshot.db` as the live db: `cv.db` or `market.db`). Add each new stateful app volume |

Kept on the server in `/var/backups/vps/`: 7 daily plus 4 weekly (Sunday) copies. `latest` points to the newest.

**Monitored:** each run reports to the status page (Gatus external endpoint `ops/backup`). It turns red when
a run fails or when no success arrives for 26 hours. Tested 2026-11-30: a forced failure showed
`backup failed, exit 2`, and the next good run turned it green again.

## Off the server

The server copy protects against mistakes and bad deploys, not against losing the server. At 0 EUR:

- **Laptop pull (in place):** `bash scripts/pull-backup.sh` copies the newest backup to
  `~/Documents/projects/job-hunt/backups/vps/<date>/` and verifies its checksums. It's safe to run any
  time, and can be scheduled with Windows Task Scheduler.
- **Possible later:** encrypted `restic` push to a free object-storage tier (Cloudflare R2 or Backblaze
  B2, 10 GB free). Needs an account, created by the owner.

## Restore

Database: see `RESTORE.md` in the first manual backup, or:

```bash
runuser -u postgres -- psql -c "create database cookbook_restored"
runuser -u postgres -- pg_restore --no-owner -d cookbook_restored < /var/backups/vps/latest/cookbook.dump
```

Images: `tar -xzf /var/backups/vps/latest/cookbook-uploads.tgz -C /var/www/cookbook/next-app`.

## Known risk in the cookbook deploy

The cookbook's own deploy (`rsync --delete` in its repo) removes server files that aren't in the repo.
Upload routes write new images into `public/ingredients` and similar folders, so **images uploaded through
the app would be deleted by the next deploy**. As of 2026-11-30 every image on the server is also in the
repo, so nothing has been lost. Fix it in the cookbook repo: exclude the upload folders from `rsync`, or
store uploads outside the app folder.
