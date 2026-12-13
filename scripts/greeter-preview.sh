#!/usr/bin/env bash
# Screenshot the Surface login screen with its on-screen keyboard on a headless
# sway. Run on desktop: scripts/offload.sh 'scripts/greeter-preview.sh'
set -euo pipefail

out=${1:-/tmp/greeter-preview.png}
repo=$PWD
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT

expr="let f = builtins.getFlake \"git+file://$repo\"; pkgs = f.nixosConfigurations.surface.pkgs;"
build() { nix build --no-link --print-out-paths --impure --expr "$expr in $1"; }
greeter=$(build "pkgs.greeter")
keyboard=$(build "import $repo/modules/greeter-keyboard.nix { inherit pkgs; }")
tools=$(build "pkgs.symlinkJoin { name = \"preview-tools\"; paths = [ pkgs.sway pkgs.grim pkgs.dbus ]; }")

mkdir -p "$tmp/run"
chmod 700 "$tmp/run"

cat >"$tmp/steps" <<STEPS
sleep 10
$tools/bin/grim $out
$tools/bin/swaymsg exit
STEPS

cat >"$tmp/sway" <<CFG
output HEADLESS-1 mode 2736x1824 scale 2
default_border none
exec GREETER_COVER_NAMES=/dev/null $tools/bin/dbus-run-session -- $keyboard >$tmp/keyboard.log 2>&1
exec $greeter/bin/greeter --dev --windowed --scale 1 --field-scale 1 --palette dsa >$tmp/greeter.log 2>&1
exec sh $tmp/steps
CFG

env -u WAYLAND_DISPLAY -u DISPLAY -u DBUS_SESSION_BUS_ADDRESS HOME="$tmp" XDG_RUNTIME_DIR="$tmp/run" \
  WLR_BACKENDS=headless WLR_RENDERER=pixman WLR_LIBINPUT_NO_DEVICES=1 \
  timeout 60 "$tools/bin/sway" --unsupported-gpu -c "$tmp/sway" >"$tmp/sway.log" 2>&1 || true

cat "$tmp/greeter.log" "$tmp/keyboard.log"
[[ -s $out ]] || { tail -20 "$tmp/sway.log"; exit 1; }
echo "preview: $out"
