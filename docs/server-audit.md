# Server audit

Audited: 2026-11-30, read-only, with [`scripts/audit.sh`](../scripts/audit.sh) run over SSH as root, plus
DNS lookups and one external HTTP probe. Nothing on the server was changed. The server's IP, the raw output
and any credentials are deliberately left out of this document.

## Summary

| Area | Finding |
|---|---|
| Machine | KVM VPS, **ARM64 (aarch64)**, 2 vCPU, 3.8 GB RAM, **no swap**, 38 GB disk (27 GB free) |
| OS | Ubuntu 24.04 LTS, kernel 6.8, up 13 days, load ~0.0, 51 pending package updates, no reboot pending |
| Memory in use | ~615 MB used, ~3.2 GB available. Biggest: `next-server` ~205 MB, pm2 daemon ~76 MB, `npm start` ~76 MB, PostgreSQL ~150 MB across processes |
| Web server | nginx 1.24 on :80/:443. Sites: `cookbook` (proxy to `localhost:3000`) and the Ubuntu `default` site |
| TLS | One certbot certificate: `cookbook.dominikadam.sk` (ECDSA), expires 2026-12-31, renewed by `certbot.timer` |
| Apps | One pm2 process `cookbook` (`/var/www/cookbook/next-app`, `npm start`, Node 18.19, 0 restarts), started at boot by `pm2-root.service`, running as **root** |
| Database | PostgreSQL 16, listening on localhost only. Databases: `cookbook` (~10 MB), `your_db_name` (~7 MB, looks like a leftover), `postgres` |
| Docker | **Not installed** |
| Firewall | ufw inactive, nftables empty, iptables default ACCEPT policies, i.e. **no host firewall** |
| SSH | Port 22, root login with key only, **password authentication enabled**, no fail2ban |
| Updates | `unattended-upgrades` installed and enabled (daily) |
| Scheduled jobs | No user/root crontabs; standard Ubuntu timers + certbot. Nothing custom to migrate |

## DNS (`dominikadam.sk` zone at Websupport, `ns{1,2,3}.websupport.sk`)

| Name | Points to |
|---|---|
| `cookbook.dominikadam.sk` | this VPS |
| `dominikadam.sk`, `www.dominikadam.sk` | **a different host** (Websupport hosting), not this VPS |
| MX | `mailin1.dominikadam.sk` (10), `mailin2.dominikadam.sk` (100), so e-mail for the domain is hosted at Websupport |

## Findings that need action

1. **The cookbook is reachable directly on port 3000 from the internet**, bypassing nginx and HTTPS
   (`next-server` binds `*:3000`, no firewall; an external `GET http://<vps>:3000/` returned 200).
   *Fix (M5, or earlier):* enable a firewall allowing only 22/80/443, and bind the app to `127.0.0.1`.
   Note: once Docker is installed it writes its own iptables rules that **bypass ufw for published
   ports**, so containers must publish only on `127.0.0.1` (Caddy is the only service on 80/443).
   **Resolved 2026-11-30:** ufw enabled with [`scripts/firewall.sh`](../scripts/firewall.sh) (inbound
   22/80/443 only, IPv4 + IPv6), applied behind a 5-minute auto-disable timer that was cancelled after a
   fresh SSH login succeeded. Verified: port 3000 no longer answers from outside; cookbook works over
   HTTPS and HTTP redirects to HTTPS. Rollback: `ufw disable`.
2. **Resolved 2026-11-30:** keys only, 2 unknown root keys removed, break-glass key added, port 22 rate-limited ([access.md](access.md)).
   Previously: **SSH password authentication is on**, with no brute-force protection. *Fix (M5):* `PasswordAuthentication no`,
   add a non-root `deploy` user for CI, optionally fail2ban. Do it from a second open session to avoid locking ourselves out.
3. **Resolved 2026-11-30:** 2 GB swap file, `vm.swappiness=10`.
   Previously: **No swap** on a 4 GB machine. *Fix (M5):* 2–4 GB swap file, `vm.swappiness=10`.
4. **The VPS is ARM64.** Every Docker image in the portfolio must be built for `linux/arm64`
   (GitHub's free `ubuntu-24.04-arm` runners for public repos, or buildx multi-arch). Pin base images
   that publish arm64 variants. llama.cpp, Qdrant, Caddy and Gatus all ship arm64 images.
5. **The root domain is not on this VPS.** Moving the gallery here means changing the `@` and `www`
   A records at Websupport. **Do not touch the MX or `mailin*` records**, so e-mail keeps working. Find out
   what the current root site is before the switch (the owner wants it replaced by the gallery).
6. **Resolved 2026-11-30 (cutover):** Caddy now issues and renews certificates; nginx and certbot.timer are disabled.
   Previously: **Certificate expiry 2026-12-31.** Certbot renews it automatically while nginx is in place. After the
   cutover Caddy issues its own certificates, and the certbot timer must be disabled then (not before).
7. **Security updates had silently stopped in August 2024.** The apt sources pointed at
   `mirror.hetzner.com/ubuntu/`, which no longer serves ARM64 package lists, so `apt-get update` (and
   with it unattended-upgrades) failed every day. The "51 pending" above was a stale count from 2024.
   **Resolved 2026-11-30:** sources switched to Hetzner's ARM mirror `mirror.hetzner.com/ubuntu-ports/`
   (only reachable from inside Hetzner; backup of the old file in `/root/`), then **424 packages upgraded**
   (OpenSSL, sudo, systemd, PostgreSQL 16.15, nginx, kernel 6.8.0-151, ...) with existing config files kept.
   All services came back; a reboot is needed to load the new kernel and libc.
8. Minor: Node 18 is end-of-life; the cookbook and pm2 run as root; leftover
   `your_db_name` database. None of these block the infra work; they belong to the later cookbook migration.

## What this means for the next milestones

- **M2:** Caddy routes `cookbook.` to the host's port 3000 via `host.docker.internal` (`extra_hosts: host-gateway`).
  Gallery and other new subdomains are added as DNS records only when their service exists.
- **M3 (cutover):** install Docker first (official apt repo, arm64), then stop nginx → start Caddy →
  verify cookbook over HTTPS → disable `certbot.timer`. Rollback: stop Caddy, start nginx (its config
  and certificates stay untouched until we're confident).
- **M4:** CI images built for `linux/arm64`. The deploy user's SSH host key is pinned in a GitHub
  secret (the key is already in the owner's `known_hosts`).
- **M5:** firewall, SSH hardening, swap, as listed above.
- Containers that need the existing PostgreSQL must reach it on the host. PostgreSQL currently listens
  on `localhost` only; widen it to the Docker bridge or give new apps their own database (decide in an ADR).
