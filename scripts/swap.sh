#!/usr/bin/env bash
# 2 GB swap file + low swappiness (use swap only under memory pressure). Idempotent.
#   ssh root@host 'bash -s' < scripts/swap.sh
set -euo pipefail
[ "$(id -u)" -eq 0 ] || { echo "run as root" >&2; exit 1; }
SWAP=/swapfile; SIZE=${SWAP_SIZE:-2G}
if ! swapon --show=NAME --noheadings | grep -qx "$SWAP"; then
  [ -f "$SWAP" ] || { fallocate -l "$SIZE" "$SWAP"; chmod 600 "$SWAP"; mkswap -q "$SWAP"; }
  swapon "$SWAP"
fi
grep -qE "^$SWAP\s" /etc/fstab || echo "$SWAP none swap sw 0 0" >> /etc/fstab
printf 'vm.swappiness=10\nvm.vfs_cache_pressure=50\n' > /etc/sysctl.d/90-swap.conf
sysctl -q -p /etc/sysctl.d/90-swap.conf
swapon --show; echo "swappiness: $(cat /proc/sys/vm/swappiness)"
