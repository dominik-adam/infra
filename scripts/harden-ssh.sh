#!/usr/bin/env bash
# SSH hardening: keys only, root by key only, rate-limited port 22. Idempotent.
#
# Usage from a laptop:  ssh root@host 'bash -s' < scripts/harden-ssh.sh
# Rollback:             rm /etc/ssh/sshd_config.d/01-hardening.conf && systemctl reload ssh
#
# Recovery without any SSH key: Hetzner Cloud Console (Rescue -> Reset root password, then the web
# console), which does not go through SSH. See docs/access.md.

set -euo pipefail
[ "$(id -u)" -eq 0 ] || { echo "run as root" >&2; exit 1; }

conf=/etc/ssh/sshd_config.d/01-hardening.conf   # 01-: sshd uses the FIRST value it reads
cat > "$conf" <<'EOF'
# Managed by github.com/dominik-adam/infra (scripts/harden-ssh.sh)
PasswordAuthentication no
KbdInteractiveAuthentication no
PermitRootLogin prohibit-password
PermitEmptyPasswords no
MaxAuthTries 3
LoginGraceTime 30
X11Forwarding no
EOF
chmod 644 "$conf"

sshd -t                      # refuse to continue on a config error
systemctl reload ssh

# Throttle new SSH connections per source IP (ufw: deny after 6 attempts in 30 s).
ufw limit 22/tcp comment 'ssh (rate limited)' >/dev/null

sshd -T | grep -E '^(passwordauthentication|kbdinteractiveauthentication|permitrootlogin|maxauthtries) '
ufw status | grep -E '^22/tcp'
