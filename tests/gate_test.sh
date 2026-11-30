#!/usr/bin/env bash
# Tests for scripts/deploy-gate.sh with a stubbed docker CLI. Runs on any Linux with bash, tar, git.
# shellcheck disable=SC2015,SC2016  # compact pass/fail checks; literal $ strings are test inputs
#   bash tests/gate_test.sh
set -uo pipefail
HERE=$(cd "$(dirname "$0")" && pwd); REPO=$(dirname "$HERE")
GATE=$REPO/scripts/deploy-gate.sh
W=$(mktemp -d); trap 'rm -rf "$W"' EXIT
export INFRA_DIR=$W/infra STATE_DIR=$W/infra/state SITES_DIR=$W/sites STUB_LOG=$W/docker.log
mkdir -p "$INFRA_DIR/compose/apps" "$INFRA_DIR/caddy/sites" "$SITES_DIR"
touch "$INFRA_DIR/compose/docker-compose.yml" "$INFRA_DIR/compose/.env" "$INFRA_DIR/compose/apps/hello.yml"
printf 'hello.{$DOMAIN} {\n\timport static hello\n}\n' > "$INFRA_DIR/caddy/sites/hello.caddy.disabled"
export PATH=$HERE/stub:$PATH
chmod +x "$HERE/stub/docker" 2>/dev/null || true

pass=0; fail=0
KEY_ALLOW='*'
gate() { SSH_ORIGINAL_COMMAND="$1" bash "$GATE" --allow "$KEY_ALLOW" 2>"$W/err"; }
expect() { # expect <exit-code> <description> <command> [stdin-file]
  local want=$1 desc=$2 cmd=$3 in=${4:-/dev/null} got
  gate "$cmd" < "$in" >/dev/null; got=$?
  if [ "$got" = "$want" ]; then pass=$((pass+1)); echo "ok   $desc";
  else fail=$((fail+1)); echo "FAIL $desc (exit $got, want $want)"; sed 's/^/     /' "$W/err"; fi
}
mktar() { # mktar <name> <setup-commands> -> $W/<name>.tgz
  local d=$W/src-$1; rm -rf "$d"; mkdir -p "$d"; (cd "$d" && eval "$2"); tar -czf "$W/$1.tgz" -C "$d" .
}

echo "# dispatch"
expect 0 "ping works"                         "ping"
expect 2 "unknown command refused"            "bash -i"
expect 2 "shell metacharacters refused"       "ping; rm -rf /"
expect 2 "extra args refused"                 "ping now"

echo "# app"
expect 2 "unknown app refused"                "app nope ghcr.io/dominik-adam/x:1"
expect 2 "bad app name refused"               "app ../hello ghcr.io/dominik-adam/x:1"
expect 2 "foreign registry refused"           "app hello docker.io/evil/x:1"
expect 2 "other owner refused"                "app hello ghcr.io/someone/x:1"
expect 2 "tag with injection refused"         'app hello ghcr.io/dominik-adam/x:1$(id)'
expect 0 "first deploy ok"                    "app hello ghcr.io/dominik-adam/infra-hello:v1"
grep -q '^IMAGE_HELLO=ghcr.io/dominik-adam/infra-hello:v1$' "$STATE_DIR/images.env" \
  && { pass=$((pass+1)); echo "ok   image recorded"; } || { fail=$((fail+1)); echo "FAIL image recorded"; }
expect 0 "second deploy ok"                   "app hello ghcr.io/dominik-adam/infra-hello:v2"
expect 2 "failed pull keeps previous image"   "app hello ghcr.io/dominik-adam/infra-hello:badpull"
grep -q 'infra-hello:v2$' "$STATE_DIR/images.env" \
  && { pass=$((pass+1)); echo "ok   still on v2 after failed pull"; } || { fail=$((fail+1)); echo "FAIL still on v2 after failed pull"; }
expect 1 "unhealthy deploy fails"             "app hello ghcr.io/dominik-adam/infra-hello:unhealthy"
grep -q 'infra-hello:v2$' "$STATE_DIR/images.env" \
  && { pass=$((pass+1)); echo "ok   rolled back to v2 after unhealthy"; } || { fail=$((fail+1)); echo "FAIL rolled back to v2"; }
expect 0 "manual rollback to previous (v1)"   "rollback hello"
grep -q 'infra-hello:v1$' "$STATE_DIR/images.env" \
  && { pass=$((pass+1)); echo "ok   now on v1"; } || { fail=$((fail+1)); echo "FAIL now on v1"; }
printf 'tok123\n' > "$W/token"
expect 0 "deploy with registry token"         "app hello ghcr.io/dominik-adam/infra-hello@sha256:$(printf 'a%.0s' $(seq 64))" "$W/token"
grep -q 'login ghcr.io' "$STUB_LOG" && ! grep -q tok123 "$STUB_LOG" \
  && { pass=$((pass+1)); echo "ok   token used via stdin, never on the command line"; } || { fail=$((fail+1)); echo "FAIL token handling"; }

echo "# static"
mktar good 'echo hi > index.html; mkdir -p a; echo x > a/b.css'
expect 0 "static deploy ok"                   "static hello r1" "$W/good.tgz"
[ "$(readlink "$SITES_DIR/hello/current")" = "releases/r1" ] && [ -f "$SITES_DIR/hello/current/a/b.css" ] \
  && { pass=$((pass+1)); echo "ok   current -> r1 with files"; } || { fail=$((fail+1)); echo "FAIL current -> r1"; }
expect 2 "same release twice refused"         "static hello r1" "$W/good.tgz"
expect 2 "site without 'import static' refused" "static other r1" "$W/good.tgz"
expect 2 "bad release id refused"             "static hello ../r2" "$W/good.tgz"
mktar noindex 'echo x > page.html'
expect 2 "archive without index.html refused" "static hello r2" "$W/noindex.tgz"
mktar link 'echo hi > index.html; ln -s /etc/passwd pw'
expect 2 "symlink in archive refused"         "static hello r3" "$W/link.tgz"
printf 'not a tarball' > "$W/junk"
expect 2 "non-tar input refused"              "static hello r4" "$W/junk"
# -P keeps '../' in member names (plain tar would strip it while creating the archive).
mkdir -p "$W/evil/x"; echo hi > "$W/evil/x/index.html"; echo pwn > "$W/evil/pwn"
(cd "$W/evil/x" && tar -czPf "$W/evil.tgz" index.html ../pwn)
tar -tzf "$W/evil.tgz" | grep -q '^\.\./pwn$' || echo "warning: test archive lacks ../pwn"
expect 2 "'..' path in archive refused"       "static hello r5" "$W/evil.tgz"
[ ! -e "$SITES_DIR/hello/pwn" ] && [ ! -e "$SITES_DIR/pwn" ]   && { pass=$((pass+1)); echo "ok   nothing written outside the release"; } || { fail=$((fail+1)); echo "FAIL file escaped"; }
mkdir -p "$W/abs"; echo hi > "$W/abs/index.html"
(cd "$W/abs" && tar -czPf "$W/abs.tgz" index.html "$W/abs/index.html")
expect 2 "absolute path in archive refused"   "static hello r6" "$W/abs.tgz"
for i in 2 3 4 5 6 7; do mktar "g$i" "echo $i > index.html"; gate "static hello r$i" < "$W/g$i.tgz" >/dev/null; sleep 1; done
n=$(find "$SITES_DIR/hello/releases" -mindepth 1 -maxdepth 1 -type d | wc -l)
[ "$n" -eq 5 ] && [ "$(cat "$SITES_DIR/hello/current/index.html")" = 7 ] \
  && { pass=$((pass+1)); echo "ok   keeps 5 releases, serves newest"; } || { fail=$((fail+1)); echo "FAIL release pruning ($n kept)"; }
[ -z "$(find "$SITES_DIR/hello" -maxdepth 1 -name '.incoming.*')" ] \
  && { pass=$((pass+1)); echo "ok   no temp dirs left behind"; } || { fail=$((fail+1)); echo "FAIL temp dirs left behind"; }

echo "# per-key allow-list"
KEY_ALLOW=hello
expect 0 "scoped key may deploy its own app"  "app hello ghcr.io/dominik-adam/infra-hello:v3"
KEY_ALLOW=race-control
expect 2 "scoped key may not deploy other app" "app hello ghcr.io/dominik-adam/infra-hello:v4"
expect 2 "scoped key may not deploy other site" "static hello r9" "$W/good.tgz"
expect 2 "scoped key may not sync"            "sync"
expect 0 "scoped key may ping"                "ping"
KEY_ALLOW='race-control;id'
expect 2 "malformed allow-list refused"       "ping"
SSH_ORIGINAL_COMMAND=ping bash "$GATE" >/dev/null 2>&1
[ $? -eq 2 ] && { pass=$((pass+1)); echo "ok   key without --allow refused"; } || { fail=$((fail+1)); echo "FAIL key without --allow"; }

echo "# locking"
KEY_ALLOW='*'
exec 8>"$STATE_DIR/gate.lock"; flock 8
( sleep 2; flock -u 8 ) &
start=$(date +%s); gate "app hello ghcr.io/dominik-adam/infra-hello:v5" >/dev/null; waited=$(( $(date +%s) - start ))
[ "$waited" -ge 2 ] && { pass=$((pass+1)); echo "ok   deploy waits for a running operation (${waited}s)"; } || { fail=$((fail+1)); echo "FAIL lock not honoured"; }
exec 8>&-
start=$(date +%s); gate "ping" >/dev/null
[ $(( $(date +%s) - start )) -lt 2 ] && { pass=$((pass+1)); echo "ok   ping never waits for the lock"; } || { fail=$((fail+1)); echo "FAIL ping waited"; }

echo; echo "passed: $pass  failed: $fail"
[ "$fail" -eq 0 ]
