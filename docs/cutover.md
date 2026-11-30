# Runbook: nginx + certbot → Caddy (M3)

Goal: Caddy (Docker, host network) takes over ports 80/443 from nginx. The cookbook keeps running on pm2,
untouched. Expected downtime: **under a minute** (between stopping nginx and Caddy serving with a new
certificate). nginx's configuration and certificates are kept, so rollback is one command.

## Prerequisites (owner)

- [ ] DNS at Websupport: an **A record `status` → the VPS**. The zone has a wildcard `*` pointing to the
      Websupport host, so without an explicit record `status.dominikadam.sk` won't reach the VPS and its
      certificate can't be issued. Leave `@`, `www`, MX and `mailin*` untouched.
- [ ] Decide the Let's Encrypt account e-mail (`ACME_EMAIL`, receives expiry warnings).

## 0. Pre-checks (no changes)

```bash
curl -sI https://cookbook.dominikadam.sk | head -1      # 200
dig +short status.dominikadam.sk                        # must be the VPS IP
ufw status | head -1                                    # active (80/443 open)
```

## 1. Backup (no service impact)

```bash
tar czf /root/backup-nginx-letsencrypt-$(date +%F).tgz /etc/nginx /etc/letsencrypt
```

## 2. Install Docker (no service impact)

Official Docker apt repository for Ubuntu 24.04 arm64 (`docker-ce`, `docker-ce-cli`, `containerd.io`,
`docker-compose-plugin`). Docker adds its own iptables chains; with Caddy on the host network and other
containers bound to 127.0.0.1, nothing new is exposed.

## 3. Deploy the infra repo (no service impact)

```bash
git clone https://github.com/dominik-adam/infra.git /opt/infra
cp /opt/infra/.env.example /opt/infra/compose/.env   # then set DOMAIN and ACME_EMAIL
chmod 600 /opt/infra/compose/.env
mkdir -p /srv/sites
cd /opt/infra/compose && docker compose pull
docker compose up -d gatus                            # 127.0.0.1:8081 only
```

## 4. Switch (downtime starts)

```bash
systemctl stop nginx
cd /opt/infra/compose && docker compose up -d caddy
docker compose logs -f caddy        # wait for "certificate obtained successfully" for both hosts
```

## 5. Verify

```bash
curl -sI https://cookbook.dominikadam.sk | head -1    # 200, issuer Let's Encrypt (Caddy)
curl -sI http://cookbook.dominikadam.sk  | head -1    # 308 → https
curl -sI https://status.dominikadam.sk   | head -1    # 200
```

Also log in to the cookbook in a browser and upload a photo (the 10 MB limit).

## 6. Make it permanent (only after verification)

```bash
systemctl disable nginx
systemctl disable --now certbot.timer    # /etc/cron.d/certbot already skips on systemd hosts
```

Keep `/etc/nginx` and `/etc/letsencrypt` for at least two weeks before cleaning up.

## Rollback (under a minute)

```bash
cd /opt/infra/compose && docker compose stop caddy
systemctl enable --now nginx
systemctl enable --now certbot.timer     # if it was disabled
```

The old certificate stays valid until 2026-12-31, so rollback works without re-issuing anything.
