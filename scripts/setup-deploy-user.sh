#!/usr/bin/env bash
# Create/refresh the `deploy` user and register one CI key for it. Idempotent.
#
# Usage (as root on the server):
#   bash setup-deploy-user.sh <label> <allow-list> "<ssh-ed25519 public key>"
#     label       repo name, used as the key comment (one key per repo; re-running replaces it)
#     allow-list  comma-separated app/site names this key may deploy, or '*' (infra repo only)
#
# Every key is restricted to scripts/deploy-gate.sh (no shell, no forwarding, no PTY).
# Note: the `docker` group is root-equivalent on this host; the forced command is what keeps
# a CI key from using it freely.

set -euo pipefail
[ "$(id -u)" -eq 0 ] || { echo "run as root" >&2; exit 1; }
LABEL=${1:?label}; ALLOW=${2:?allow-list}; PUBKEY=${3:?public key}
[[ $LABEL =~ ^[a-z0-9.-]+$ ]] || { echo "bad label" >&2; exit 1; }
[[ $ALLOW == "*" || $ALLOW =~ ^[a-z0-9-]+(,[a-z0-9-]+)*$ ]] || { echo "bad allow-list" >&2; exit 1; }
read -r KTYPE KDATA _ <<< "$PUBKEY"
if [ "$KTYPE" != ssh-ed25519 ] || ! [[ $KDATA =~ ^[A-Za-z0-9+/=]+$ ]]; then
  echo "expected an ssh-ed25519 public key" >&2; exit 1
fi

INFRA=/opt/infra
GATE=$INFRA/scripts/deploy-gate.sh

id deploy >/dev/null 2>&1 || useradd --create-home --shell /bin/bash deploy
passwd -l deploy >/dev/null                       # no password login, ever
usermod -aG docker deploy

mkdir -p "$INFRA/state" /srv/sites
chown -R deploy:deploy "$INFRA" /srv/sites
chmod 600 "$INFRA/compose/.env" 2>/dev/null || true
git config --system --get-all safe.directory 2>/dev/null | grep -qx "$INFRA" \
  || git config --system --add safe.directory "$INFRA"
chmod 755 "$GATE"

AK=/home/deploy/.ssh/authorized_keys
install -d -m 700 -o deploy -g deploy /home/deploy/.ssh
touch "$AK"
# Replace this label's line (exact match on the last field). The allow-list is single-quoted
# because sshd runs the forced command through the user's shell, where '*' would glob.
{ awk -v l="$LABEL" '$NF != l' "$AK"
  printf 'command="%s --allow '\''%s'\''",restrict %s %s %s\n' "$GATE" "$ALLOW" "$KTYPE" "$KDATA" "$LABEL"; } > "$AK.new"
mv "$AK.new" "$AK"
chown deploy:deploy "$AK"; chmod 600 "$AK"

echo "deploy key '$LABEL' registered (allow: $ALLOW); $(grep -c . "$AK") key(s) total"
