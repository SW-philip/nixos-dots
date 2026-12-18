#!/usr/bin/env bash
# Clear a hung Pegasus app on the desktop's Sunshine, then restart the retro kiosk.
# Usage: retro-recover.sh [ssh-target]   (default prepko@retro)
set -euo pipefail

die() { echo "retro-recover: $*" >&2; exit 1; }

target="${1:-prepko@retro}"

ssh "$target" bash -s <<'REMOTE' || die "recovery failed on $target"
set -euo pipefail
die() { echo "retro-recover: $*" >&2; exit 1; }

# Moonlight's pairing identity lives in retro's home, so the quit runs as retro.
uid=$(id -u retro)
if sudo -n systemd-run --quiet --wait --pipe --uid=retro \
  --setenv=QT_QPA_PLATFORM=offscreen --setenv=HOME=/home/retro --setenv=XDG_RUNTIME_DIR="/run/user/$uid" \
  /run/current-system/sw/bin/timeout 25 /etc/retro/stream-quit </dev/null >/dev/null 2>&1; then
  echo "1/2 Sunshine asked to quit the running app"
else
  echo "1/2 moonlight quit failed or timed out (continuing)"
fi

sudo -n systemctl restart greetd
for _ in $(seq 1 30); do
  [ "$(systemctl is-active greetd || true)" = active ] && { echo "2/2 greetd active"; exit 0; }
  sleep 1
done
die "greetd not active after restart"
REMOTE
