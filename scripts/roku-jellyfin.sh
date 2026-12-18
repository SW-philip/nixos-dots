#!/usr/bin/env bash
# roku-jellyfin.sh — build our themed Jellyfin Roku app and sideload it
# Usage: roku-jellyfin.sh [--theme NAME] build
#        roku-jellyfin.sh [--theme NAME] install [ROKU_IP]
#
# Upstream jellyfin-roku at REV, plus assets/jellyfin-roku/<theme>/app.patch and
# its images/ (from scripts/roku-christmas-art.py). install needs the Roku in
# developer mode and its password in sops as roku_dev_password; without an IP
# it finds the Roku on the LAN that has developer mode on. The app installs as
# the "dev" channel; the store Jellyfin app stays as it is.

set -euo pipefail

REV="c7188673ff6d5ed7d193686dcff8db6b561e3557"
REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
THEME="christmas"
CACHE="${XDG_CACHE_HOME:-$HOME/.cache}/roku-jellyfin"

if [[ "${1:-}" == "--theme" ]]; then THEME="$2"; shift 2; fi
CMD="${1:-}"
THEME_DIR="$REPO/assets/jellyfin-roku/$THEME"
SRC="$CACHE/jellyfin-roku"  # bsc names the zip after this folder
ZIP="$CACHE/jellyfin-roku-$THEME.zip"

build() {
  [[ -f "$THEME_DIR/app.patch" ]] || { echo "no theme at $THEME_DIR" >&2; exit 1; }
  if [[ ! -d "$SRC/.git" ]]; then
    mkdir -p "$CACHE"
    git clone -q https://github.com/jellyfin/jellyfin-roku.git "$SRC"
  fi
  git -C "$SRC" fetch -q origin "$REV" 2>/dev/null || true
  git -C "$SRC" checkout -q --force "$REV"
  git -C "$SRC" clean -qfdx -e node_modules
  git -C "$SRC" apply "$THEME_DIR/app.patch"
  cp -r "$THEME_DIR/images/." "$SRC/images/"
  (cd "$SRC" && nix shell nixpkgs#nodejs_22 --command bash -c \
    '[[ -d node_modules ]] || npm ci --ignore-scripts --no-audit --no-fund; npx bsc --project bsconfig.json' \
    | grep -E ' error |Creating package at .* finished' || true)
  [[ -f "$SRC/out/jellyfin-roku.zip" ]] || { echo "build failed" >&2; exit 1; }
  cp "$SRC/out/jellyfin-roku.zip" "$ZIP"
  echo "built $ZIP"
}

find_roku() {
  local ip
  for ip in $(ip -4 neigh | awk '$1 ~ /^(10|192\.168)\./ {print $1}' | sort -u); do
    if curl -s -m 2 "http://$ip:8060/query/device-info" | grep -q '<developer-enabled>true'; then
      echo "$ip"; return
    fi
  done
  echo "no Roku with developer mode on found; pass its IP" >&2; exit 1
}

install() {
  local ip="${1:-$(find_roku)}" pw
  pw="$(cat /run/secrets/roku_dev_password)"
  # dev mode can read as on in device-info while the installer (port 80) is down
  curl -s -m 3 -o /dev/null "http://$ip/" || {
    echo "$ip: developer installer not answering on port 80; restart the Roku or re-enter dev mode" >&2
    exit 1
  }
  build
  echo "installing on $ip"
  local resp
  resp="$(curl -sS --fail --digest -u "rokudev:$pw" \
    -F "mysubmit=Install" -F "archive=@$ZIP" "http://$ip/plugin_install")"
  grep -oE 'Install Success|Identical to previous version|Failed[^<]*' <<<"$resp" \
    || { echo "unexpected installer reply" >&2; exit 1; }
}

case "$CMD" in
  build) build ;;
  install) shift; install "$@" ;;
  *) sed -n '2,10p' "$0" | sed 's/^# \{0,1\}//'; exit 1 ;;
esac
