# Server access and recovery

SSH accepts **public keys only** ([`scripts/harden-ssh.sh`](../scripts/harden-ssh.sh)): no passwords,
root by key only, 3 auth tries, connections rate-limited per IP by ufw (6 per 30 s).

## Who can log in (2026-11-30)

| Account | Key | Where it lives | Can do |
|---|---|---|---|
| root | `SHA256:qfgI6ZNWZy+zOJtLlA6TuSWFtFK/aiDgPXKv/qigJpE` (RSA) | owner's laptop, `~/.ssh/id_rsa` | everything |
| root | `SHA256:ZexNCQ7UzzC7Wjx7abW+459ZVe0WaB+y3BKYieJ4ln0` (ed25519, passphrase) | **break-glass**, owner's password manager only | everything |
| deploy | one ed25519 key per repo | GitHub Actions secrets only | the [deploy gate](../scripts/deploy-gate.sh) commands for that repo's app |

Two unknown RSA keys (`SHA256:OasyQ02X…`, `SHA256:mMgh9LPT…`) were removed on 2026-11-30. The previous
file is at `/root/.ssh/authorized_keys.bak-2026-11-30` on the server.

Known gap: the laptop key has no passphrase (owner's choice for now). A stolen *unlocked* laptop means
root on this server until the key is removed, so act fast (below).

## Laptop lost or stolen: playbook

1. **Lock the server to the break-glass key.** From any computer, using the break-glass key from the
   password manager:
   `ssh -i break-glass_ed25519 root@37.27.88.70`, then delete the laptop key's line from
   `/root/.ssh/authorized_keys` (fingerprint `SHA256:qfgI6ZNW…`; check with `ssh-keygen -lf`).
2. **GitHub:** revoke the laptop's SSH key (Settings → SSH keys) and the `gh` CLI token
   (Settings → Applications → GitHub CLI).
3. **Deploy keys are not affected**: they only exist as repo secrets. Rotate them anyway if the GitHub
   account itself may be compromised: `bash scripts/onboard-repo.sh <repo> <allow>` replaces a key.
4. Make a new key on the new laptop and add its public half to root.

## No working key at all

The Hetzner Cloud Console doesn't use SSH, so the SSH settings can't lock you out of it. It depends on
the **Hetzner account** being safe, so keep 2FA on it.

- **Reset root password** (server → Rescue tab) sets a temporary root password. Log in on the web
  **Console** (virtual screen, not SSH), add a new key to `/root/.ssh/authorized_keys`, then lock the
  password again: `passwd -l root`.
- **Rescue system:** boot the rescue image, `mount /dev/sda1 /mnt`, edit `/mnt/root/.ssh/authorized_keys`, reboot.
