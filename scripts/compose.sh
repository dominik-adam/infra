#!/usr/bin/env bash
# Manual helper on the server: docker compose with the base stack, all apps and deployed image tags.
#   /opt/infra/scripts/compose.sh ps
#   /opt/infra/scripts/compose.sh logs -f caddy
set -euo pipefail
INFRA=${INFRA_DIR:-/opt/infra}
files=(-f "$INFRA/compose/docker-compose.yml")
for f in "$INFRA"/compose/apps/*.yml; do [ -e "$f" ] && files+=(-f "$f"); done
touch "$INFRA/state/images.env"
exec docker compose --project-directory "$INFRA/compose" \
  --env-file "$INFRA/compose/.env" --env-file "$INFRA/state/images.env" "${files[@]}" "$@"
