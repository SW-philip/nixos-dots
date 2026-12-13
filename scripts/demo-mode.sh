#!/usr/bin/env bash
# demo-mode: hide personal details while other people can see the screen.
#   demo-mode [status|on|off|toggle]
# The flag is a file in the runtime dir, so logging out always ends it. zsh
# (home/zsh/demo.zsh), tmux and the waybar network tooltip check it themselves;
# everything else is switched here. Nothing is deleted.
set -euo pipefail

run="${XDG_RUNTIME_DIR:-/run/user/$(id -u)}"
flag="$run/demo-mode"
rules="${XDG_CONFIG_HOME:-$HOME/.config}/niri/demo.kdl"

is_on() { [[ -e "$flag" ]]; }
say() { if is_on; then echo "demo mode: on"; else echo "demo mode: off"; fi; }
reload_niri() { niri msg action load-config-file >/dev/null 2>&1 || true; }

# screen-capture covers screencasts and screenshots. A Sunshine stream reads the
# display directly, so it still shows these.
write_rules() {
  mkdir -p "$(dirname "$rules")"
  cat > "$rules" <<'KDL'
layer-rule {
    match namespace="^swaync"
    match namespace="^gtk-layer-shell$"
    block-out-from "screen-capture"
}
window-rule {
    match app-id="(?i)proton.?(mail|pass)"
    match app-id="(?i)(bitwarden|keepassxc|seahorse|signal|element|thunderbird)"
    match app-id="(?i)parsly"
    match app-id="^dev\\.prepko\\.(auth-agent|keyring-prompter)$"
    block-out-from "screen-capture"
}
KDL
}

turn_on() {
  if is_on; then return 0; fi
  local dnd
  dnd=$(timeout 2 swaync-client -D 2>/dev/null) || dnd=unknown
  printf '%s\n' "$dnd" > "$flag"
  # Anything already on screen goes first, while a close still reaches it.
  swaync-client -cp >/dev/null 2>&1 || true
  swaync-client -dn >/dev/null 2>&1 || true
  systemctl --user stop cliphist-text.service cliphist-image.service 2>/dev/null || true
  write_rules
  reload_niri
}

turn_off() {
  if ! is_on; then return 0; fi
  local dnd
  dnd=$(cat "$flag")
  rm -f "$flag" "$rules"
  reload_niri
  systemctl --user start cliphist-text.service cliphist-image.service 2>/dev/null || true
  # Only undo the quiet we turned on ourselves.
  if [[ "$dnd" == false ]]; then swaync-client -df >/dev/null 2>&1 || true; fi
}

case "${1:-status}" in
  status) say ;;
  on)     turn_on; say ;;
  off)    turn_off; say ;;
  toggle) if is_on; then turn_off; else turn_on; fi; say ;;
  # tmux status bar: the machine name, unless it is hidden.
  host)   if is_on; then echo demo; else uname -n; fi ;;
  # Run at login: a logout mid-demo clears the flag but not the rules file.
  clean)  if ! is_on && [[ -e "$rules" ]]; then rm -f "$rules"; reload_niri; fi ;;
  *) echo "usage: demo-mode [status|on|off|toggle]" >&2; exit 2 ;;
esac
