#!/usr/bin/env bash
# Install the nightly backup as a systemd timer (03:15 UTC, with up to 15 min random delay). Idempotent.
#   ssh root@host 'bash -s' < scripts/install-backup.sh
set -euo pipefail
[ "$(id -u)" -eq 0 ] || { echo "run as root" >&2; exit 1; }
command -v jq >/dev/null || { apt-get install -y -qq jq >/dev/null; }

cat > /etc/systemd/system/vps-backup.service <<'EOF'
[Unit]
Description=Nightly VPS backup (restore-tested)
After=postgresql.service docker.service
Wants=postgresql.service

[Service]
Type=oneshot
ExecStart=/bin/bash /opt/infra/scripts/backup.sh
Nice=10
IOSchedulingClass=idle
EOF

cat > /etc/systemd/system/vps-backup.timer <<'EOF'
[Unit]
Description=Run the VPS backup nightly

[Timer]
OnCalendar=*-*-* 03:15:00 UTC
RandomizedDelaySec=15min
Persistent=true

[Install]
WantedBy=timers.target
EOF

systemctl daemon-reload
systemctl enable --now vps-backup.timer
systemctl list-timers vps-backup.timer --no-pager --no-legend
