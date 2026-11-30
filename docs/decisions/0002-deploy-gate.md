# 0002: CI deploys through a restricted SSH "gate", one key per repo

Date: 2026-11-30 · Status: accepted

## Context

Every portfolio repo deploys to the same VPS from GitHub Actions. The usual pattern ("CI SSHes in and
runs whatever commands it likes") turns any leaked CI secret into a shell on the server. The `docker`
group the deploy user needs is root-equivalent, so the SSH key is the real security boundary.

## Decision

- A `deploy` user with a locked password. Each repo gets **its own ed25519 key**, registered in
  `authorized_keys` as
  `command="/opt/infra/scripts/deploy-gate.sh --allow '<names>'",restrict <key> <repo>`.
  `restrict` disables PTY, port, agent and X11 forwarding. The forced command ignores what the
  client asks for, except as input to the gate.
- [`scripts/deploy-gate.sh`](../../scripts/deploy-gate.sh) accepts only `ping`, `app <name> <image>`,
  `rollback <name>`, `static <site> <release>` and `sync`, with strict validation:
  - app names must have `compose/apps/<name>.yml`;
  - images must be `ghcr.io/dominik-adam/...` by tag or digest;
  - static archives may hold only regular files and directories, with no absolute or `..` paths,
    must have `index.html`, and are capped at 300 MB;
  - each key may only touch the names in its server-side `--allow` list. Only the infra key (`'*'`)
    may `sync`.
- **Images:** built for `linux/arm64` on GitHub's ARM runners, pushed to GHCR. For pulling, the caller's
  short-lived `GITHUB_TOKEN` is sent on stdin and used with a throw-away Docker config. No registry
  credentials are stored on the server, and private images (cv-site) work the same way.
- **Health and rollback:** after `up`, wait for the container to be healthy (or running for 10 s if it
  has no healthcheck). On failure, restore the previous image automatically. The previous image is kept
  for a manual `rollback`.
- **Static sites:** unpacked into `releases/<id>`, then `current` is swapped atomically (`mv -T` of a
  symlink). The 5 newest releases are kept.
- **Infra syncs itself:** after CI passes on `main`, `sync` pulls the repo and reloads Caddy. Caddy and
  Gatus mount their config *directories* (not single files), so pulled changes are visible without
  recreating containers.
- Onboarding a repo is one command on the owner's laptop: `scripts/onboard-repo.sh <repo> <allow>`. It
  generates the key, sets the secrets, registers the key, and deletes the private key locally.

## Consequences

- A leaked repo secret lets an attacker redeploy *that repo's* app with an image from *this* GHCR
  namespace. Nothing else: no shell, no other apps, no forwarding.
- Pinned host keys (`DEPLOY_KNOWN_HOSTS`, read over the already-trusted root connection) mean CI never
  trusts a host key on first use.
- Tested in [`tests/gate_test.sh`](../../tests/gate_test.sh) (40 cases, stubbed Docker, runs in CI). The
  sshd-level restrictions (forced command, no PTY, no forwarding, quoted `'*'`) were verified against a
  real sshd in a container.
