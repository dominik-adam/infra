# AGENTS.md — `infra`

Build brief for coding agents. Read fully before starting.

## Goal

Infrastructure for every live demo of the portfolio on one **4 GB RAM VPS**: reverse proxy with automatic
HTTPS, Docker Compose stacks with memory limits, a reusable CI deploy workflow, a status page, and a
runbook. It is a public repo and a DevOps showcase in its own right, so it must be clean, documented and
free of secrets.

## Current state of the server (verify before changing anything)

- Nginx + certbot currently route `*.dominikadam.sk`.
- `cookbook.dominikadam.sk` is a Next.js app running **directly on the host under pm2** (not Docker),
  deployed by rsync + `npm run build` on the server. **It must keep working throughout.**
- Root `dominikadam.sk` will be replaced by the gallery (repo `dominikadam.sk`).
- **Audited 2026-11-30 (M1 done): see `docs/server-audit.md`.** Ubuntu 24.04 on **ARM64**, 2 vCPU, 3.8 GB RAM,
  no swap, no Docker, host firewall added 2026-11-30 (ufw: 22/80/443 only), SSH password auth on,
  PostgreSQL 16 on localhost. The root domain currently points to a different host (Websupport); MX records
  live at Websupport and must not be touched.

## Portfolio rules (shared by every repo)

This repo is one piece of Dominik Adam's AI-engineering portfolio (github.com/dominik-adam). The goal of
the whole portfolio is to get hired as an **AI engineer (applications)**: show that the author can build,
**measure** and ship AI systems. Repos are loosely connected: each one must build, run and be useful on
its own; integrations with sibling repos are optional and documented.

**Sibling repos:** `infra` (VPS, Caddy, deploy workflow, status page), `dominikadam.sk` (gallery),
`race-control` (RAG), `pit-wall` (agent, Java), `scrutineer` (eval tool), `model-gateway` (LLM gateway),
`suspect-lm` (fine-tuned model), `interrogation` (game), `llm-poh` (learning site), `dominik-adam` (profile).

### Hard constraints
- **0 EUR running cost.** Use open-source models, Ollama, or free API tiers (Gemini, Groq, Mistral
  "Experiment", GitHub Models, OpenRouter `:free` models). Never require a paid key. A Claude Pro
  subscription is **not** an API key and must never be wired into an app.
- **Runs locally without any API key** (Ollama or a local model), so a reviewer can clone and run it.
- Free-tier limits are real: cache responses, rate-limit public endpoints, degrade gracefully.
- Before relying on any external API, model licence or free tier, **verify its current terms, limits and
  licence at build time** and record what you found (with the date) in `docs/decisions/`.
- Local dev GPU is an RTX 3050 Ti laptop (4 GB VRAM). Heavy training goes to free Kaggle/Colab.
- Production host: a single VPS with **4 GB RAM**, apps on `*.dominikadam.sk`. Every container has a
  memory limit. No LLM inference on the VPS except the small quantized model served by `model-gateway`.
- Public demos call LLMs through `model-gateway` (OpenAI-compatible) when deployed; locally they call
  Ollama directly. The LLM base URL / model / key come from environment variables.

### Engineering standards
- **README sells the project:** problem, live link or GIF, architecture diagram (Mermaid), results with
  real numbers, trade-offs considered, how to run. Many reviewers only read the README. Keep it honest:
  never invent numbers; placeholders stay visibly marked `TBD` until measured.
- **Evals and tests are the differentiator.** Every AI behaviour has a measured metric. Unit tests for
  deterministic code. CI on GitHub Actions runs lint, type checks and tests on every push and PR.
- Python: 3.12+, `uv`, `ruff` (lint + format), `mypy --strict` or `pyright`, `pytest`.
  TypeScript: `strict`, ESLint, Prettier, Vitest. Java: Gradle, JUnit 5, Spotless.
- Config via environment variables; commit `.env.example`, never `.env` or secrets.
- Docker images are built in CI **for `linux/arm64` (the VPS is ARM)** and pushed to GHCR; the VPS never builds. Deployment goes through the
  reusable workflow in the `infra` repo.
- `portfolio.json` at the repo root stays up to date (feeds the gallery card; schema in the
  `dominikadam.sk` repo). Update `headline_metric` when real results exist.
- Architecture decisions go in `docs/decisions/NNNN-title.md` (short ADRs).
- Licence: MIT for code unless the brief says otherwise. Respect data/model licences and say so in the README.
- Commits: small, conventional-commit style messages. Never add `Co-Authored-By` or "Generated with" lines.

### How to work in this repo
1. Read this whole file first. Work milestone by milestone, in order.
2. A milestone is done only when **all** its acceptance criteria pass and CI is green.
3. When a decision is not covered here, pick the simplest option that keeps the constraints above,
   write a short ADR, and continue. Ask the owner only for things that are genuinely theirs to decide
   (accounts, secrets, spending, public posting).
4. Keep the README in sync with what actually exists.

## Target architecture

```mermaid
flowchart LR
  user((Visitor)) --> caddy[Caddy in Docker<br/>:80/:443, auto HTTPS]
  caddy --> gallery[dominikadam.sk<br/>static gallery]
  caddy --> learn[learn.*<br/>static llm-poh]
  caddy --> game[game.*<br/>static interrogation]
  caddy --> cv[cv.*<br/>cv-site container]
  caddy --> rc[racecontrol.*<br/>race-control]
  caddy --> pw[pitwall.*<br/>pit-wall]
  caddy --> gw[gateway.*<br/>model-gateway]
  caddy --> status[status.*<br/>Gatus]
  caddy --> cookbook[cookbook.*<br/>pm2 on host :3000]
  rc --> qdrant[(Qdrant, shared)]
  rc --> gw
  pw --> gw
```

| Subdomain | Service | Type |
|---|---|---|
| `dominikadam.sk`, `www.` | gallery | static files |
| `learn.` | llm-poh | static files |
| `game.` | interrogation | static files (large model files cached with long `Cache-Control`) |
| `cv.` | cv-site | container (private image) |
| `racecontrol.` | race-control | container |
| `pitwall.` | pit-wall | container |
| `gateway.` | model-gateway (+ llama.cpp) | containers |
| `status.` | Gatus | container |
| `cookbook.` | existing cookbook | host pm2, proxied to `localhost:3000` (verify port) |

RAM budget (document the real numbers after measuring): OS + Docker ~500 MB, Caddy ~30 MB, Gatus ~20 MB,
Qdrant ~300–600 MB, each Python API ~150–300 MB, llama.cpp + small GGUF ~0.5–1 GB. Add 2–4 GB swap.

## Milestones

### M1 — Server audit (read-only)
- Script `scripts/audit.sh` that collects (read-only): OS/version, CPU/RAM/disk, swap, Docker presence,
  listening ports, nginx sites and certificates, pm2 processes, databases, cron jobs, firewall rules.
- Write `docs/server-audit.md` from its output (redact IPs, usernames, secrets).
- **Acceptance:** audit doc exists; nothing on the server was changed.

### M2 — Repo skeleton and Caddy config
- `compose/` with a base `docker-compose.yml` (Caddy + Gatus) and an `apps/` include pattern so each
  project adds its own service file.
- `caddy/Caddyfile` with the routes above; static sites served from `/srv/sites/<name>`;
  cookbook proxied to `127.0.0.1:3000` (Caddy uses host networking, see ADR 0001). **M2 done 2026-11-30.**
- Security headers, compression, access logs in JSON.
- CI: validate the Caddyfile (`caddy validate`), lint compose files, `shellcheck` scripts.
- **Acceptance:** `docker compose config` passes; CI green; local test with `*.localhost` hostnames works.

### M3 — Cutover from nginx to Caddy (with the owner present) — DONE 2026-11-30
- Runbook `docs/cutover.md`: pre-checks, steps, verification, **rollback** (re-enable nginx in < 2 min).
- Stop nginx, start Caddy, confirm certificates are issued and cookbook works. Disable certbot timers
  only after Caddy is verified.
- **Acceptance:** every existing subdomain works over HTTPS via Caddy; rollback steps tested on paper
  and documented; the owner confirms.

### M4 — Reusable deploy workflow — DONE 2026-11-30 (see ADR 0002)
- `.github/workflows/deploy-app.yml` as a **reusable workflow** (`workflow_call`): inputs = app name,
  image tag; it SSHes into the VPS and runs `docker compose pull <app> && docker compose up -d <app>`.
- SSH with a dedicated deploy user and key, **pinned host key from a secret (`known_hosts`)** — never
  `StrictHostKeyChecking=no`.
- Static sites: workflow variant that rsyncs a built `dist/` to `/srv/sites/<name>` atomically
  (upload to a new dir, then switch a symlink).
- Health check after deploy; automatic rollback to the previous image tag on failure.
- **Acceptance:** a hello-world container and a hello-world static site deploy from another repo using
  the reusable workflow.

### M5 — Status page and ops — DONE 2026-11-30 (docs/access.md, docs/backups.md)
- Gatus at `status.dominikadam.sk`, config in YAML, checks for every subdomain; exposes badges the
  gallery can embed.
- Swap file, unattended security upgrades, firewall (only 22/80/443), fail2ban or equivalent — each as
  an idempotent script with docs.
- Backups: nightly dump of stateful volumes (Qdrant snapshots, cv-site SQLite) to a local rotated
  directory; document an off-site option that costs 0 EUR.
- **Acceptance:** status page live; scripts idempotent (running twice changes nothing).

### M6 — README and polish — DONE 2026-11-30
- README with architecture diagram, RAM budget table with **measured** numbers, deploy flow diagram,
  and "how to add a new app" in 5 steps.

### Later (separate task, not v1)
- Move the cookbook from pm2 into Docker (built in CI); measure deploy time and server CPU/RAM during
  deploys before vs after, and write the result into the README.

## Out of scope
Kubernetes, Terraform for a single VPS, paid monitoring. Keep it boring and reliable.
