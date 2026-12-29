#!/usr/bin/env bash
# audio_follow in scripts/bluetooth-device-probe.sh, with fake bluetoothctl, gdbus, pw-dump and wpctl.
set -uo pipefail

SCRIPT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)/bluetooth-device-probe.sh"
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
mkdir -p "$T/shim" "$T/run"
fail=0
check() { if [[ $2 == "$3" ]]; then echo "PASS: $1"; else echo "FAIL: $1: expected '$2', got '$3'"; fail=1; fi; }
shim() { { echo '#!/usr/bin/env bash'; cat; } > "$T/shim/$1"; chmod +x "$T/shim/$1"; }

shim gdbus <<'S'
[[ -e $T/early ]] || echo "/org/bluez/hci0/dev_AA_BB_CC_DD_EE_FF: org.freedesktop.DBus.Properties.PropertiesChanged ('org.bluez.Device1', {'Connected': <true>}, @as [])"
S
shim bluetoothctl <<'S'
case $1 in
  devices) [[ ! -e $T/early ]] || echo "Device AA:BB:CC:DD:EE:FF Speaker" ;;
  info) printf '\tName: Speaker\n\tConnected: yes\n'; [[ -e $T/keyboard ]] || printf '\tUUID: Audio Sink (0000110b)\n' ;;
  connect) echo connect >> "$T/log"; [[ ! -e $T/fixes ]] || touch "$T/sink" ;;
esac
S
shim pw-dump <<'S'
echo '[{"id":1,"type":"x"},{"id":51,"info":{"props":{"media.class":"Audio/Sink","node.name":"alsa_output.x"}}}'
[[ ! -e $T/sink ]] || echo ',{"id":90,"info":{"props":{"media.class":"Audio/Sink","node.name":"bluez_output.AA_BB_CC_DD_EE_FF.1"}}}'
[[ ! -e $T/mic ]] || echo ',{"id":91,"info":{"props":{"media.class":"Audio/Source","node.name":"bluez_input.AA:BB:CC:DD:EE:FF"}}}'
echo ']'
S
shim wpctl <<'S'
echo "$2" >> "$T/log"
S
shim notify-send <<'S'
echo toast >> "$T/log"
S
shim bt-device-probe.sh <<'S'
echo 0
S
shim pw-play </dev/null
export T PATH="$T/shim:$PATH" XDG_RUNTIME_DIR="$T/run" XDG_STATE_HOME="$T/state" BT_POLL=0.01 BT_SCAN=0 \
  BT_SCRIPTS_DIR="$T/shim" BT_CONNECT_WAV=c.wav BT_DISCONNECT_WAV=d.wav
run() { # state files...
  rm -f "$T"/{sink,mic,fixes,keyboard,early,log} "$T"/run/{audio-output-pinned,sunshine-streaming}
  [[ -e $T/keep ]] || rm -f "$T/run/bt-audio-login"
  local f; for f in "$@"; do touch "$T/$f"; done
  # the pipe closes only when every background job has finished
  bash -c 'set -euo pipefail; source "$0"' "$SCRIPT" 2>/dev/null | cat >/dev/null
  paste -sd' ' "$T/log" 2>/dev/null
}
check "speaker takes over" "90" "$(run sink)"
check "headset takes the mic too" "90 91" "$(run sink mic)"
check "no audio profile: reconnects, then takes over" "connect 90" "$(run fixes)"
check "never gets sound: says so" "connect toast" "$(run)"
check "pinned output stays" "" "$(run sink run/audio-output-pinned)"
check "stream keeps its output" "" "$(run sink run/sunshine-streaming)"
check "not an audio device" "" "$(run sink keyboard)"
check "connected before login: takes over" "90" "$(run sink early)"
check "same, after a restart: left alone" "" "$(touch "$T/keep"; run sink early)"
exit $fail
