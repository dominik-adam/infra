#!/usr/bin/env bash
# Forced command for the `deploy` user's CI key (see docs/decisions/0002-deploy-gate.md).
#
# The key in ~deploy/.ssh/authorized_keys is restricted to this script, so CI can only run:
#
#   ping
#   app <name> <image>         stdin: optional registry token (one line) for pulling the image
#   rollback <name>            back to the previously deployed image
#   static <site> <release>    stdin: gzip'd tar of the built site
#   sync                       git pull infra, reload Caddy, (re)create base services
#
# Everything is validated strictly; anything else is refused. Each call is logged.
#
# Each CI key has its own line in authorized_keys with an allow-list set by the server, e.g.
#   command="/opt/infra/scripts/deploy-gate.sh --allow 'race-control'",restrict ssh-ed25519 AAAA... race-control
# `--allow '*'` (the infra repo's key) may deploy anything and is the only key allowed to `sync`.

set -euo pipefail
umask 027

INFRA=${INFRA_DIR:-/opt/infra}
STATE=${STATE_DIR:-$INFRA/state}
SITES=${SITES_DIR:-/srv/sites}
IMAGE_RE='^ghcr\.io/dominik-adam/[a-z0-9._-]+(:[A-Za-z0-9._-]{1,128}|@sha256:[a-f0-9]{64})$'
NAME_RE='^[a-z0-9][a-z0-9-]{0,39}$'
RELEASE_RE='^[A-Za-z0-9._-]{1,64}$'
MAX_STATIC_BYTES=$((300 * 1024 * 1024))
KEEP_RELEASES=5

mkdir -p "$STATE"
CLEANUP=()
trap 'rm -rf "${CLEANUP[@]}"' EXIT
log() { printf '%s %s\n' "$(date -u +%FT%TZ)" "$*" | tee -a "$STATE/deploy.log" >&2; }
die() { log "REFUSED: $*"; exit 2; }

compose() {
  # Base stack + every app file, with deployed image tags from state/images.env.
  local files=(-f "$INFRA/compose/docker-compose.yml")
  local f
  for f in "$INFRA"/compose/apps/*.yml; do [ -e "$f" ] && files+=(-f "$f"); done
  touch "$STATE/images.env"
  docker compose --project-directory "$INFRA/compose" \
    --env-file "$INFRA/compose/.env" --env-file "$STATE/images.env" "${files[@]}" "$@"
}

var_for() { printf 'IMAGE_%s' "$(printf '%s' "$1" | tr 'a-z-' 'A-Z_')"; }

get_image() { grep -E "^$(var_for "$1")=" "$STATE/images.env" 2>/dev/null | tail -n1 | cut -d= -f2- || true; }

set_image() {
  local var; var=$(var_for "$1")
  touch "$STATE/images.env"
  { grep -vE "^$var=" "$STATE/images.env" || true; printf '%s=%s\n' "$var" "$2"; } > "$STATE/images.env.new"
  mv "$STATE/images.env.new" "$STATE/images.env"
}

wait_healthy() {
  # Healthy (if the image has a healthcheck) or running for 10 s; 90 s overall timeout.
  local app=$1 cid status health i
  cid=$(compose ps -q "$app")
  [ -n "$cid" ] || return 1
  for i in $(seq 1 45); do
    status=$(docker inspect -f '{{.State.Status}}' "$cid")
    health=$(docker inspect -f '{{if .State.Health}}{{.State.Health.Status}}{{else}}none{{end}}' "$cid")
    case "$status/$health" in
      running/healthy) return 0 ;;
      running/none) [ "$i" -ge 5 ] && return 0 ;;
      exited/*|dead/*|*/unhealthy) return 1 ;;
    esac
    sleep 2
  done
  return 1
}

deploy_app() {
  local app=$1 image=$2 prev token tmpcfg
  [[ $app =~ $NAME_RE ]] || die "bad app name"
  [ -f "$INFRA/compose/apps/$app.yml" ] || die "unknown app '$app' (no compose/apps/$app.yml)"
  [[ $image =~ $IMAGE_RE ]] || die "image must be ghcr.io/dominik-adam/<name>:<tag> or @sha256 digest"

  prev=$(get_image "$app")
  token=$(head -c 4096 || true); token=${token//[$'\r\n ']/}

  tmpcfg=$(mktemp -d); CLEANUP+=("$tmpcfg")
  if [ -n "$token" ]; then
    printf '%s' "$token" | DOCKER_CONFIG=$tmpcfg docker login ghcr.io -u ci --password-stdin >/dev/null 2>&1 \
      || die "registry login failed"
  fi

  log "app $app: ${prev:-<none>} -> $image"
  set_image "$app" "$image"
  if ! DOCKER_CONFIG=$tmpcfg compose pull -q "$app"; then
    [ -n "$prev" ] && set_image "$app" "$prev"
    die "pull failed for $image"
  fi
  compose up -d --no-deps "$app"

  if wait_healthy "$app"; then
    log "app $app: healthy on $image"
    docker image prune -f >/dev/null 2>&1 || true
    [ -n "$prev" ] && printf '%s\n' "$prev" > "$STATE/$app.previous"
    return 0
  fi

  log "app $app: NOT healthy, rolling back to ${prev:-<none>}"
  compose logs --tail 30 "$app" >&2 || true
  if [ -n "$prev" ]; then
    set_image "$app" "$prev"
    compose up -d --no-deps "$app"
  else
    compose stop "$app"
  fi
  exit 1
}

rollback_app() {
  local app=$1 prev
  [[ $app =~ $NAME_RE ]] || die "bad app name"
  [ -f "$STATE/$app.previous" ] || die "no previous image recorded for $app"
  prev=$(cat "$STATE/$app.previous")
  [[ $prev =~ $IMAGE_RE ]] || die "recorded previous image is invalid"
  log "rollback $app -> $prev"
  set_image "$app" "$prev"
  compose up -d --no-deps "$app"
  wait_healthy "$app" || { log "rollback $app: not healthy"; exit 1; }
}

deploy_static() {
  local site=$1 release=$2 root tmp
  [[ $site =~ $NAME_RE ]] || die "bad site name"
  [[ $release =~ $RELEASE_RE ]] || die "bad release id"
  grep -qsE "import static $site\$" "$INFRA"/caddy/sites/* || die "no Caddy site uses 'import static $site'"

  root="$SITES/$site"
  mkdir -p "$root/releases"
  [ -e "$root/releases/$release" ] && die "release $release already exists"
  tmp=$(mktemp -d "$root/.incoming.XXXXXX"); CLEANUP+=("$tmp")

  head -c $((MAX_STATIC_BYTES + 1)) > "$tmp/site.tgz"
  [ "$(stat -c %s "$tmp/site.tgz")" -le "$MAX_STATIC_BYTES" ] || die "archive larger than $MAX_STATIC_BYTES bytes"

  # Only regular files and directories, no absolute paths, no '..'.
  tar -tvzf "$tmp/site.tgz" > "$tmp/list" || die "not a gzip'd tar"
  if grep -vqE '^[d-]' "$tmp/list"; then die "archive contains links or special files"; fi
  if tar -tzf "$tmp/site.tgz" | grep -qE '(^/|(^|/)\.\.(/|$))'; then die "archive contains unsafe paths"; fi

  mkdir "$tmp/out"
  tar -xzf "$tmp/site.tgz" -C "$tmp/out" --no-same-owner --no-same-permissions
  [ -f "$tmp/out/index.html" ] || die "archive has no index.html at its root"
  chmod -R u=rwX,g=rX,o=rX "$tmp/out"

  mv "$tmp/out" "$root/releases/$release"
  ln -sfn "releases/$release" "$root/current.new"
  mv -T "$root/current.new" "$root/current"
  log "static $site: now serving release $release"

  # Keep the newest releases only.
  find "$root/releases" -mindepth 1 -maxdepth 1 -type d -printf '%T@ %f\n' | sort -rn \
    | tail -n +$((KEEP_RELEASES + 1)) | cut -d' ' -f2- | while read -r old; do
        rm -rf "${root:?}/releases/${old:?}"
      done
}

sync_infra() {
  local before
  before=$(git -C "$INFRA" rev-parse HEAD)
  log "sync: pulling infra"
  git -C "$INFRA" pull -q --ff-only
  log "sync: now at $(git -C "$INFRA" log --oneline -1)"
  compose up -d --remove-orphans caddy gatus
  compose exec -T caddy caddy reload --config /etc/caddy/Caddyfile --force >/dev/null
  log "sync: caddy reloaded"
  # Gatus only reads its config at start-up.
  if ! git -C "$INFRA" diff --quiet "$before" HEAD -- gatus/; then
    compose restart gatus >/dev/null
    log "sync: gatus restarted (config changed)"
  fi
}

allowed() { # allowed <name>: is this key permitted to deploy <name>?
  local a
  [ "$ALLOW" = "*" ] && return 0
  IFS=',' read -r -a list <<< "$ALLOW"
  for a in "${list[@]}"; do [ "$a" = "$1" ] && return 0; done
  return 1
}

# --- dispatch --------------------------------------------------------------------------------
# The allow-list comes from the server-side forced command, never from the client.
ALLOW=""
if [ "${1:-}" = "--allow" ]; then ALLOW=${2:-}; shift 2 || true; fi
[ -n "$ALLOW" ] || die "key has no --allow list"
[[ $ALLOW == "*" || $ALLOW =~ ^[a-z0-9-]+(,[a-z0-9-]+)*$ ]] || die "invalid --allow list"

read -r -a ARGS <<< "${SSH_ORIGINAL_COMMAND:-${*:-}}"
CMD=${ARGS[0]:-}
case "$CMD" in
  app|rollback|static) allowed "${ARGS[1]:-}" || die "this key may not deploy '${ARGS[1]:-}'" ;;
  sync) [ "$ALLOW" = "*" ] || die "only the infra key may sync" ;;
esac
log "call by key allowing '$ALLOW': ${ARGS[*]:-}"

# One mutating operation at a time (e.g. infra `sync` and an app deploy arriving together).
if [ "$CMD" != ping ]; then
  exec 9>"$STATE/gate.lock"
  flock -w 600 9 || die "timed out waiting for another deploy to finish"
fi

case "$CMD" in
  ping)     [ "${#ARGS[@]}" -eq 1 ] || die "usage: ping"; echo pong ;;
  app)      [ "${#ARGS[@]}" -eq 3 ] || die "usage: app <name> <image>"; deploy_app "${ARGS[1]}" "${ARGS[2]}" ;;
  rollback) [ "${#ARGS[@]}" -eq 2 ] || die "usage: rollback <name>"; rollback_app "${ARGS[1]}" ;;
  static)   [ "${#ARGS[@]}" -eq 3 ] || die "usage: static <site> <release>"; deploy_static "${ARGS[1]}" "${ARGS[2]}" ;;
  sync)     [ "${#ARGS[@]}" -eq 1 ] || die "usage: sync"; sync_infra ;;
  *)        die "unknown command '${CMD}'" ;;
esac
