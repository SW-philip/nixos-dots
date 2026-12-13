#!/usr/bin/env bash
# settings-interface: interface behaviour for the settings hub.
# shellcheck disable=SC2317,SC2329
set -euo pipefail
# shellcheck source=/dev/null
source "${SETTINGS_LIB:-$(dirname "${BASH_SOURCE[0]}")/lib.sh}"

snark_toggle() { toast "Snark" "$(snark toggle)"; }

SOUND_FLAG="${XDG_STATE_HOME:-$HOME/.local/state}/notify-quiet"  # read by notify-sound-once

awake() { desktop-prefs awake "$1"; toast "Stay awake" "$1"; }
sound() {
  if [[ "$1" == on ]]; then rm -f "$SOUND_FLAG"; else mkdir -p "${SOUND_FLAG%/*}"; touch "$SOUND_FLAG"; fi
  toast "Notification sound" "$1"
}
idle_start() { systemctl --user start hypridle.service; toast "Screen lock" "Automatic locking is on"; }

rows() {
  if ! systemctl --user is-active --quiet hypridle.service; then
    printf '󰌾 Automatic locking is off: turn it on\tidle_start\n'
  fi
  if [[ "$(desktop-prefs awake status)" == on ]]; then
    printf '󰅶 Stay awake is on: let the screen dim and lock\tawake off\n'
  else
    printf '󰅶 Stay awake: stop the screen dimming or locking\tawake on\n'
  fi
  if [[ -e "$SOUND_FLAG" ]]; then
    printf '󰝟 Notification sound is off: turn it on\tsound on\n'
  else
    printf '󰕾 Notification sound is on: turn it off\tsound off\n'
  fi
  if [[ "$(snark status)" == "snark: on" ]]; then
    printf '󰋗 Snark is on: turn it off\tsnark_toggle\n'
  else
    printf '󰋗 Snark is off: turn it on\tsnark_toggle\n'
  fi
}

case "${1:-}" in
  --help) echo "usage: settings-interface [--list]"; exit 0 ;;
  --list) export SETTINGS_LIST=1; rows | run_menu "Interface" ;;
  --do) shift; "$@" ;;  # one function, for the settings window
  "") rows | run_menu "Interface" ;;
  *) echo "usage: settings-interface [--list]" >&2; exit 2 ;;
esac
