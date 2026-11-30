#!/usr/bin/env bash
# Run on the OWNER'S LAPTOP to give a repo its own deploy key. Needs: gh (logged in), ssh access as root.
#   bash scripts/onboard-repo.sh <repo> <allow-list> [root@host]
# Generates a fresh key, stores it plus the pinned host key as GitHub secrets on the repo,
# registers the public key on the server with the allow-list, and deletes the private key locally.
set -euo pipefail
REPO=${1:?repo name, e.g. race-control}; ALLOW=${2:?allow-list, e.g. race-control}; ROOT=${3:-root@37.27.88.70}
HOST=${ROOT#*@}
tmp=$(mktemp -d); trap 'rm -rf "$tmp"' EXIT
ssh-keygen -q -t ed25519 -N '' -C "$REPO" -f "$tmp/key"
# Host keys fetched over the already-trusted root connection, not via ssh-keyscan.
ssh -o BatchMode=yes "$ROOT" 'cat /etc/ssh/ssh_host_ed25519_key.pub /etc/ssh/ssh_host_ecdsa_key.pub /etc/ssh/ssh_host_rsa_key.pub 2>/dev/null' \
  | awk -v h="$HOST" '{print h, $1, $2}' > "$tmp/known_hosts"
ssh -o BatchMode=yes "$ROOT" "bash /opt/infra/scripts/setup-deploy-user.sh '$REPO' '$ALLOW' '$(cat "$tmp/key.pub")'"
gh secret set DEPLOY_HOST        -R "dominik-adam/$REPO" -b "$HOST"
gh secret set DEPLOY_KNOWN_HOSTS -R "dominik-adam/$REPO" < "$tmp/known_hosts"
gh secret set DEPLOY_SSH_KEY     -R "dominik-adam/$REPO" < "$tmp/key"
ssh -o BatchMode=yes -o IdentitiesOnly=yes -i "$tmp/key" -o UserKnownHostsFile="$tmp/known_hosts" "deploy@$HOST" ping
echo "onboarded $REPO (allow: $ALLOW); private key exists only as a GitHub secret now"
