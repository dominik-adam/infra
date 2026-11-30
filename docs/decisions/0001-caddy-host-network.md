# 0001: Caddy runs with host networking; containers publish only on 127.0.0.1

Date: 2026-11-30 · Status: accepted

## Context

- The cookbook runs on the host under pm2 (port 3000), not in Docker. Caddy must reach it.
- The host firewall (ufw) allows inbound 22/80/443 only and denies everything else, including traffic
  arriving from the Docker bridge to host ports. A bridge-networked Caddy would need an extra ufw rule
  for the bridge subnet to reach `host.docker.internal:3000`.
- Docker's port publishing writes its own iptables rules that **bypass ufw**. A container published as
  `8101:8101` would be reachable from the internet despite the firewall.

## Decision

1. Caddy uses `network_mode: host`. It binds 80/443 on the host directly and proxies to `127.0.0.1:<port>`
   for every upstream: the pm2 cookbook and all containers alike.
2. Every other container publishes **only on `127.0.0.1`** (e.g. `127.0.0.1:8101:8000`). Ports are
   allocated in [`docs/ports.md`](../ports.md).
3. HTTP/3 is disabled (ufw opens TCP 443 only). Enabling it = `ufw allow 443/udp` + `protocols h1 h2 h3`.

## Consequences

- No ufw/Docker interplay to manage; loopback traffic is always allowed.
- One consistent rule for app authors: "publish on 127.0.0.1, register the port".
- Caddy loses network isolation from the host; acceptable for a single-tenant VPS where Caddy is the
  only edge service. Its admin API stays on `localhost:2019`.
- Local testing on Docker Desktop can't use real host networking, so `compose/compose.local.yml`
  switches Caddy to published ports and a stub upstream.
