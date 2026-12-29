#!/usr/bin/env bash
# Screenshot the touch lock screen (as it appears, after a click, after a key) on a headless sway,
# so styling it never locks a real session. Run on desktop: scripts/offload.sh 'scripts/gtklock-preview.sh'
#   gtklock-preview.sh [theme-slug-dir] [out.png]
set -euo pipefail

theme=${1:-themes/Dark/charcoal-cyan}
out=${2:-/tmp/gtklock-preview.png}
repo=$PWD
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT

expr="let f = builtins.getFlake \"git+file://$repo\"; pkgs = f.nixosConfigurations.surface.pkgs;"
lock=$(nix build --no-link --print-out-paths --impure --expr \
  "$expr in import $repo/home/gtklock/package.nix { inherit pkgs; fallback = \"/run/current-system/sw/bin/false\"; }")
tools=$(nix build --no-link --print-out-paths --impure --expr \
  "$expr in pkgs.symlinkJoin { name = \"preview-tools\"; paths = [ pkgs.sway pkgs.grim pkgs.wlrctl pkgs.wtype ]; }")

mkdir -p "$tmp/.config/gtklock" "$tmp/run"
chmod 700 "$tmp/run"
# the theme's picture, and this host's saved forecast for the weather line
mkdir -p "$tmp/.local/state" "$tmp/.cache"
picture=$(nix build --no-link --print-out-paths --impure --expr \
  "$expr in import $repo/home/horizn-mark/mark.nix { inherit pkgs; height = 1824; t = f.nixosConfigurations.surface._module.specialArgs.allThemes.\"${theme##*/}\"; }")
ln -s "$picture" "$tmp/.local/state/horizn-lock"
[[ -e $HOME/.cache/weather_forecast_cache.json ]] && cp "$HOME/.cache/weather_forecast_cache.json" "$tmp/.cache/"
nix eval --raw --impure --expr \
  "import $repo/home/gtklock/style.nix { p = import $repo/$theme/palette-${theme##*/}.nix; home = \"$tmp\"; }" \
  >"$tmp/.config/gtklock/style.css"

# its own script: sway splits an exec line at every semicolon
cat >"$tmp/steps" <<STEPS
sleep 6
$tools/bin/grim $out
pidof gtklock >$tmp/pid
# a click first: that is what a tap arrives as
for _ in 1 2 3 4 5; do $tools/bin/wlrctl pointer click left; sleep 0.3; done
sleep 1
$tools/bin/grim ${out%.png}-click.png
$tools/bin/wtype -s 1500 -k Shift_L
sleep 1
$tools/bin/grim ${out%.png}-awake.png
$tools/bin/swaymsg exit
STEPS

cat >"$tmp/sway" <<CFG
output HEADLESS-1 mode 2736x1824 scale 2
exec $lock/bin/lock-touch >$tmp/lock.log 2>&1
exec sh $tmp/steps
CFG

env -u WAYLAND_DISPLAY -u DISPLAY HOME="$tmp" XDG_RUNTIME_DIR="$tmp/run" \
  WLR_BACKENDS=headless WLR_RENDERER=pixman WLR_LIBINPUT_NO_DEVICES=1 \
  timeout 60 "$tools/bin/sway" --unsupported-gpu -c "$tmp/sway" >"$tmp/sway.log" 2>&1 || true

cat "$tmp/lock.log"
[[ -s $tmp/pid ]] || { echo "preview: pidof gtklock found nothing" >&2; exit 1; }
[[ -s $out ]] || { tail -20 "$tmp/sway.log"; exit 1; }
echo "preview: $out"
