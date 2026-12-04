# infra

Infrastructure for every live demo in my AI portfolio. It's one 4 GB VPS, Docker Compose, and Caddy with automatic HTTPS. Images are built in CI, so the server never compiles anything.

> **Status:** in progress. Live: Caddy, status page, CI deploys (milestones M1–M5 of [AGENTS.md](AGENTS.md)).

## What it runs

| URL | What |
|---|---|
| [dominikadam.sk](https://dominikadam.sk) | Project gallery |
| [learn.dominikadam.sk](https://learn.dominikadam.sk) | LLM Pilot's Operating Handbook |
| [game.dominikadam.sk](https://game.dominikadam.sk) | *Interrogation*, a noir AI detective game |
| [racecontrol.dominikadam.sk](https://racecontrol.dominikadam.sk) | RAG that drafts F1 stewards' decisions |
| [pitwall.dominikadam.sk](https://pitwall.dominikadam.sk) | F1 race-strategy agent |
| [trade.dominikadam.sk](https://trade.dominikadam.sk) | *mock-market*, paper trading at live prices |
| [status.dominikadam.sk](https://status.dominikadam.sk) | Status page |

## Highlights (to be filled with measured numbers)

- **Fits in 4 GB RAM:** everything running today uses **705 MB**, leaving 3.1 GB for the AI demos (table below). Every container has a memory limit.
- **The server never builds:** GitHub Actions builds images, pushes them to GHCR, and a reusable workflow deploys them.
  Rollback means switching back to the previous image tag.
- **CI can deploy, but can't log in.** Each repo has its own SSH key, locked to a [deploy gate](scripts/deploy-gate.sh) that accepts five validated commands and only that repo's app. There's no shell, no port forwarding, and the host key is pinned ([ADR 0002](docs/decisions/0002-deploy-gate.md), 42 tests).
- **Health-checked deploys with automatic rollback.** Static sites switch releases atomically and keep the last 5.
- **Backups that are proven to restore:** every night the database dump is restored into a scratch database and compared row by row. The status page turns red if a run fails or is missed ([backups](docs/backups.md)).
- **Secure by default:** SSH keys only, with a break-glass key and a written laptop-theft playbook ([access](docs/access.md)), the firewall allows only 22/80/443 with SSH rate-limited, and unattended security upgrades work again. They had silently stopped in 2024, see the [audit](docs/server-audit.md).
- **Status page** on Gatus, configured in YAML.

## Architecture

```mermaid
flowchart LR
  v((Visitor)) -->|443, IPv4 + IPv6| caddy
  subgraph VPS ["Hetzner VPS: ARM64, 4 GB RAM, ufw allows 22/80/443 only"]
    caddy["Caddy (host network)<br/>auto HTTPS, headers, JSON logs"]
    caddy --> cookbook["cookbook<br/>Next.js on pm2, 127.0.0.1:3000"]
    caddy --> gatus["Gatus status page<br/>127.0.0.1:8081"]
    caddy --> apps["portfolio apps<br/>127.0.0.1:81xx"]
    caddy --> static["static sites<br/>/srv/sites/*/current"]
    cookbook --> pg[(PostgreSQL 16)]
    backup["nightly backup<br/>restore-tested"] --> pg
    backup -. heartbeat .-> gatus
  end
  gh["GitHub Actions"] -->|"ssh deploy@ (forced command)"| gate["deploy gate"]
  gate --> apps
  gate --> static
  ghcr[(GHCR arm64 images)] --> apps
```

### Deploy flow

```mermaid
sequenceDiagram
  participant R as App repo CI
  participant G as GHCR
  participant S as deploy gate (VPS)
  R->>G: build-image.yml: linux/arm64 on ARM runner, push by digest
  R->>S: deploy-app.yml: ssh "app NAME IMAGE", short-lived token on stdin
  S->>S: validate name, image and this key's allow-list, take the lock
  S->>G: pull with a throw-away credential
  S->>S: compose up, wait until healthy
  alt healthy
    S-->>R: ok (previous image kept for rollback)
  else unhealthy
    S->>S: restore previous image
    S-->>R: failed
  end
```

### Memory on the VPS (measured 2026-11-30)

| Component | RAM |
|---|---|
| Caddy | 12 MB |
| Gatus | 8 MB |
| cookbook (Next.js + pm2) | ~225 MB |
| PostgreSQL 16 | ~170 MB |
| Docker engine | ~100–190 MB |
| **Total used (incl. OS)** | **705 MB of 3.8 GB** (+ 2 GB swap, unused) |


- **Caddy** uses host networking and is the only public service. Every app listens on `127.0.0.1` ([ADR 0001](docs/decisions/0001-caddy-host-network.md), [port registry](docs/ports.md)).
- **One file per site** in [`caddy/sites/`](caddy/sites). A site stays `*.caddy.disabled` until its DNS record exists, so Caddy doesn't keep requesting certificates that will fail.
- **Shared snippets** in [`caddy/snippets/common.caddy`](caddy/snippets/common.caddy): security headers, compression, JSON access logs, and static sites with a real 404 status and long-cached assets.
- **The server audit** that this setup is based on: [docs/server-audit.md](docs/server-audit.md).

## Test locally

Requires Docker.

```bash
cd compose
docker compose -f docker-compose.yml -f compose.local.yml --env-file ../.env.local.example up -d
curl -k https://cookbook.localhost   # a stub stands in for the cookbook
curl -k https://status.localhost     # Gatus
docker compose -f docker-compose.yml -f compose.local.yml --env-file ../.env.local.example down -v
```

CI runs the same checks on every push: shellcheck, both compose files, every Caddy site (disabled ones included), Caddyfile formatting, and a Gatus startup test.

## Add a new app

1. **Compose file:** add `compose/apps/<app>.yml` with `image: ${IMAGE_<APP>:-ghcr.io/dominik-adam/<app>:latest}`, a port on `127.0.0.1` from the [port registry](docs/ports.md), a memory limit and a healthcheck.
2. **Route:** add `caddy/sites/<sub>.caddy` (`reverse_proxy 127.0.0.1:<port>`, or `import static <site>` for a static site) and an endpoint in `gatus/config.yaml`. Keep the site `.disabled` until DNS has an **A record** (and ideally AAAA) for the subdomain pointing to the VPS. Push: CI validates, and the server syncs and reloads Caddy.
3. **Deploy key:** `bash scripts/onboard-repo.sh <repo> <app>` creates the repo's own key and secrets, allowed to deploy only `<app>`.
4. **Pipeline in the app repo:**

   ```yaml
   jobs:
     image:
       uses: dominik-adam/infra/.github/workflows/build-image.yml@main
       permissions: { contents: read, packages: write }
       with: { name: <app> }
     deploy:
       needs: image
       if: github.ref == 'refs/heads/main'
       uses: dominik-adam/infra/.github/workflows/deploy-app.yml@main
       permissions: { contents: read, packages: read }
       with: { app: <app>, image: "${{ needs.image.outputs.image }}" }
       secrets:
         DEPLOY_HOST: ${{ secrets.DEPLOY_HOST }}
         DEPLOY_SSH_KEY: ${{ secrets.DEPLOY_SSH_KEY }}
         DEPLOY_KNOWN_HOSTS: ${{ secrets.DEPLOY_KNOWN_HOSTS }}
   ```

   For a static site, upload the built folder as an artifact and use `deploy-static.yml` with `{ site, artifact }` instead.
5. **Push to `main`.** A failed health check rolls back automatically; `ssh deploy@... rollback <app>` goes back one version by hand.

[`smoke-deploy.yml`](.github/workflows/smoke-deploy.yml) is a working example of steps 4–5. It runs on every change to the deploy pipeline.
