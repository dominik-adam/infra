#!/usr/bin/env bash
# Read-only server audit for the infra cutover (milestone M1).
#
# It only READS state: no installs, no restarts, no file writes outside stdout.
# `sudo -n` is used where root helps; if sudo would prompt, that check is skipped.
#
# Usage on the server:   bash audit.sh > audit.txt
# Usage from a laptop:   ssh user@host 'bash -s' < scripts/audit.sh > audit.txt
# Pass --raw to disable the IP / e-mail masking.

# SC2016: many checks are passed to `sh -c` in single quotes on purpose, so they expand in that shell.
# shellcheck disable=SC2016

set -u
export LC_ALL=C

REDACT=1
[ "${1:-}" = "--raw" ] && REDACT=0

have() { command -v "$1" >/dev/null 2>&1; }

# Run as root if possible without a password prompt, else as the current user.
asroot() {
  if [ "$(id -u)" -eq 0 ]; then "$@"
  elif have sudo && sudo -n true 2>/dev/null; then sudo -n "$@"
  else "$@"
  fi
}

section() { printf '\n## %s\n\n' "$1"; }
run() {
  # run "<label>" cmd args...
  local label=$1; shift
  printf '### %s\n```\n' "$label"
  "$@" 2>&1 | head -n 300
  printf '```\n\n'
}

mask() {
  if [ "$REDACT" -eq 1 ]; then
    sed -E \
      -e '/(^|[^0-9])(127\.0\.0\.1|0\.0\.0\.0)([^0-9]|$)/!s/([0-9]{1,3}\.){3}[0-9]{1,3}/x.x.x.x/g' \
      -e 's/@([A-Za-z0-9._-]+\.(service|socket|timer|target|mount|slice))/__UNIT_AT__\1/g' \
      -e 's/[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}/<email>/g' \
      -e 's/__UNIT_AT__/@/g'
  else
    cat
  fi
}

{
printf '# Server audit\n\nGenerated: %s (UTC)\nRedacted: %s\n' "$(date -u '+%Y-%m-%d %H:%M')" "$([ $REDACT -eq 1 ] && echo yes || echo no)"
root_mode() {
  if [ "$(id -u)" -eq 0 ]; then echo root
  elif have sudo && sudo -n true 2>/dev/null; then echo 'sudo -n'
  else echo 'none (some checks limited)'
  fi
}
printf 'Root access for checks: %s\n' "$(root_mode)"

section "System"
run "OS" sh -c 'cat /etc/os-release 2>/dev/null | grep -E "^(PRETTY_NAME|VERSION_ID)="; uname -srm'
run "Uptime and load" uptime
run "CPU" sh -c 'nproc; grep -m1 "model name" /proc/cpuinfo'
run "Virtualisation" sh -c 'systemd-detect-virt 2>/dev/null || echo unknown'

section "Resources"
run "Memory" free -m
run "Swap" sh -c 'swapon --show 2>/dev/null || cat /proc/swaps'
run "Disk" df -hT -x tmpfs -x devtmpfs -x squashfs -x overlay
run "Top memory processes" sh -c 'ps -eo pid,user,rss,comm --sort=-rss | head -n 15'

section "Network"
run "Listening TCP ports" asroot ss -tlnp
run "Firewall (ufw)" sh -c 'command -v ufw >/dev/null && '"$(declare -f asroot have); asroot"' ufw status verbose || echo "ufw not installed"'
run "Firewall (nftables / iptables rule counts)" sh -c '
  if command -v nft >/dev/null; then echo "nft rules: $(nft list ruleset 2>/dev/null | grep -c . )"; fi
  if command -v iptables >/dev/null; then echo "iptables rules: $(iptables -S 2>/dev/null | wc -l)"; fi'

section "Web server and certificates"
run "nginx version and status" sh -c 'command -v nginx >/dev/null && { nginx -v; systemctl is-active nginx; } || echo "nginx not installed"'
run "nginx enabled sites" sh -c 'ls -l /etc/nginx/sites-enabled/ /etc/nginx/conf.d/ 2>/dev/null'
run "nginx server_name / listen / proxy_pass / root" sh -c "$(declare -f asroot have); asroot nginx -T 2>/dev/null | grep -nE '^# configuration file|server_name|listen|proxy_pass|^\s*root |return 30|ssl_certificate ' || echo 'nginx -T not available'"
run "Let's Encrypt certificates" sh -c "$(declare -f asroot have); asroot certbot certificates 2>/dev/null || asroot ls -l /etc/letsencrypt/live/ 2>/dev/null || echo 'certbot data not readable'"
run "certbot renewal timers" sh -c 'systemctl list-timers --all 2>/dev/null | grep -iE "certbot|letsencrypt" || echo none'
run "Other web servers" sh -c 'for s in apache2 httpd caddy traefik; do systemctl is-active $s 2>/dev/null | sed "s/^/$s: /"; done'

section "Applications"
run "pm2 processes (safe fields only, no env)" sh -c '
  if command -v pm2 >/dev/null; then
    pm2 jlist 2>/dev/null | python3 -c "
import json,sys
try: procs=json.load(sys.stdin)
except Exception: print(\"could not parse pm2 jlist\"); sys.exit()
for p in procs:
    e=p.get(\"pm2_env\",{}); m=p.get(\"monit\",{})
    print(p.get(\"name\"), \"| status:\", e.get(\"status\"), \"| cwd:\", e.get(\"pm_cwd\"), \"| script:\", e.get(\"pm_exec_path\"), \"| restarts:\", e.get(\"restart_time\"), \"| mem MB:\", round(m.get(\"memory\",0)/1048576))
" 2>/dev/null || pm2 ls
  else echo "pm2 not found for user $(id -un)"; fi'
run "pm2 startup service" sh -c 'systemctl list-unit-files 2>/dev/null | grep -i pm2 || echo none'
run "Node / npm" sh -c 'node -v 2>/dev/null; npm -v 2>/dev/null; command -v node || echo "node not on PATH"'
run "Docker" sh -c "$(declare -f asroot have); if command -v docker >/dev/null; then docker --version; docker compose version 2>/dev/null; asroot docker ps --format '{{.Names}}\t{{.Image}}\t{{.Status}}\t{{.Ports}}' 2>/dev/null; else echo 'docker not installed'; fi"
run "Web roots" sh -c 'ls -la /var/www 2>/dev/null; ls -la /srv 2>/dev/null'

section "Databases and caches"
run "Database services" sh -c 'systemctl list-units --type=service --all 2>/dev/null | grep -iE "postgres|mysql|mariadb|redis|mongo|qdrant" || echo none'
run "PostgreSQL databases (names and sizes only)" sh -c "$(declare -f asroot have); command -v psql >/dev/null && asroot runuser -u postgres -- psql -Atc \"select datname, pg_size_pretty(pg_database_size(datname)) from pg_database where not datistemplate\" 2>/dev/null || echo 'psql not available or not permitted'"
run "PostgreSQL listen_addresses" sh -c "$(declare -f asroot have); command -v psql >/dev/null && asroot runuser -u postgres -- psql -Atc 'show listen_addresses' 2>/dev/null || echo 'n/a'"

section "Scheduled jobs"
run "User crontab" sh -c 'crontab -l 2>/dev/null || echo none'
run "Root crontab" sh -c "$(declare -f asroot have); asroot crontab -l 2>/dev/null || echo 'none or not readable'"
run "/etc/cron.d" sh -c 'ls -l /etc/cron.d 2>/dev/null'
run "systemd timers" sh -c 'systemctl list-timers --all --no-pager 2>/dev/null | head -n 40'

section "Security and maintenance"
run "SSH daemon settings" sh -c "$(declare -f asroot have); asroot sshd -T 2>/dev/null | grep -E '^(port|permitrootlogin|passwordauthentication|pubkeyauthentication) ' || echo 'sshd -T not permitted'"
run "Unattended upgrades" sh -c 'dpkg -l unattended-upgrades 2>/dev/null | tail -n1; cat /etc/apt/apt.conf.d/20auto-upgrades 2>/dev/null'
run "Pending updates" sh -c 'apt list --upgradable 2>/dev/null | tail -n +2 | wc -l'
run "fail2ban" sh -c 'systemctl is-active fail2ban 2>/dev/null || echo "not installed"'
run "Reboot required" sh -c '[ -f /var/run/reboot-required ] && echo yes || echo no'
} | mask
