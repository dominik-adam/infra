# infra

Infrastructure for every live demo in my AI portfolio. It's one 4 GB VPS, Docker Compose, and Caddy with automatic HTTPS. Images are built in CI, so the server never compiles anything.

> **Status:** planned. See [AGENTS.md](AGENTS.md) for the build brief.

## What it runs

| URL | What |
|---|---|
| [dominikadam.sk](https://dominikadam.sk) | Project gallery |
| [learn.dominikadam.sk](https://learn.dominikadam.sk) | LLM Pilot's Operating Handbook |
| [game.dominikadam.sk](https://game.dominikadam.sk) | *Interrogation*, a noir AI detective game |
| [racecontrol.dominikadam.sk](https://racecontrol.dominikadam.sk) | RAG that drafts F1 stewards' decisions |
| [pitwall.dominikadam.sk](https://pitwall.dominikadam.sk) | F1 race-strategy agent |
| [status.dominikadam.sk](https://status.dominikadam.sk) | Status page |

## Highlights (to be filled with measured numbers)

- **Fits in 4 GB RAM:** every container has a memory limit. RAM budget: `TBD`.
- **The server never builds:** GitHub Actions builds images, pushes them to GHCR, and a reusable workflow deploys them.
  Rollback means switching back to the previous image tag.
- **Secure by default:** the deploy step checks a pinned SSH host key, a dedicated deploy user runs it, the firewall allows only 22/80/443, and unattended upgrades are on.
- **Status page** on Gatus, configured in YAML.

## Architecture

`TBD`: diagram from AGENTS.md once built.

## Add a new app

`TBD`: five steps once the reusable workflow exists.
