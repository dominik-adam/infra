#!/usr/bin/env bash
# Run on the OWNER'S LAPTOP: copy the newest nightly backup off the server and verify it.
#   bash scripts/pull-backup.sh [destination-dir] [root@host]
# Keeps one folder per backup date; safe to run repeatedly (skips dates already present and valid).
set -euo pipefail
DEST=${1:-$HOME/Documents/projects/job-hunt/backups/vps}
ROOT=${2:-root@37.27.88.70}
day=$(ssh -o BatchMode=yes "$ROOT" 'readlink /var/backups/vps/latest | xargs basename')
[[ $day =~ ^20[0-9]{2}-[0-9]{2}-[0-9]{2}$ ]] || { echo "no backup found on server" >&2; exit 1; }
mkdir -p "$DEST/$day"
if (cd "$DEST/$day" && sha256sum -c --quiet SHA256SUMS 2>/dev/null); then echo "$day already here and valid"; exit 0; fi
scp -q -o BatchMode=yes "$ROOT:/var/backups/vps/daily/$day/*" "$DEST/$day/"
(cd "$DEST/$day" && sha256sum -c --quiet SHA256SUMS)
echo "pulled $day to $DEST/$day ($(du -sh "$DEST/$day" | cut -f1)), checksums OK"
