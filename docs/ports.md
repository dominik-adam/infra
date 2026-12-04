# Port registry

Everything except Caddy listens on `127.0.0.1` only (see [ADR 0001](decisions/0001-caddy-host-network.md)).
Pick the next free port in the right range when adding a service, and add it here in the same PR.

| Port | Service | Subdomain | Notes |
|---|---|---|---|
| 80, 443 | Caddy | all | host network, public |
| 2019 | Caddy admin API | none | localhost only |
| 3000 | cookbook (pm2, host) | `cookbook.` | Next.js; firewalled from outside |
| 5432 | PostgreSQL 16 (host) | none | localhost only |
| 8081 | Gatus | `status.` | |
| 8101 | race-control | `racecontrol.` | reserved |
| 8102 | pit-wall | `pitwall.` | reserved |
| 8103 | model-gateway | `gateway.` | reserved |
| 8104 | cv-site | `cv.` | private CV, SQLite volume `infra_cv-site-data` |
| 8105 | mock-market | `trade.` | paper trading, SQLite volume `infra_mock-market-data` |
| 8199 | hello (deploy smoke test) | none | no public route |
| 8201 | llama.cpp server | none | reserved, called only by model-gateway |
| 6333 | Qdrant | none | reserved, shared vector store |

Ranges: 81xx public apps behind Caddy, 82xx internal model servers, 6xxx data stores.
