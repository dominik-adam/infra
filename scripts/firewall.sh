#!/usr/bin/env bash
# Host firewall: allow only SSH (22), HTTP (80) and HTTPS (443) inbound. Idempotent.
#
# Usage from a laptop:  ssh root@host 'bash -s' < scripts/firewall.sh
# Rollback:             ssh root@host 'ufw disable'
#
# Note: Docker publishes container ports through its own iptables chains, which bypass ufw.
# Containers must therefore publish only on 127.0.0.1; Caddy is the only service on 80/443.

set -euo pipefail

if [ "$(id -u)" -ne 0 ]; then echo "run as root" >&2; exit 1; fi

if ! command -v ufw >/dev/null 2>&1; then
  apt-get update -qq && apt-get install -y -qq ufw
fi

# IPv6 rules too.
sed -i 's/^IPV6=.*/IPV6=yes/' /etc/default/ufw

# Allow SSH before enabling, so the current session is never cut off.
ufw allow 22/tcp  comment 'ssh'   >/dev/null
ufw allow 80/tcp  comment 'http'  >/dev/null
ufw allow 443/tcp comment 'https' >/dev/null
ufw default deny incoming  >/dev/null
ufw default allow outgoing >/dev/null
ufw --force enable >/dev/null

ufw status verbose
