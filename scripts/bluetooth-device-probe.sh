#!/usr/bin/env bash
# Env from home/bluetooth-device-probe.nix: BT_SCRIPTS_DIR, BT_SCAN, BT_CONNECT_WAV, BT_DISCONNECT_WAV.

# gdbus object paths carry the MAC as dev_AA_BB_...; a one-shot
# `bluetoothctl devices` line carries it as AA:BB:... -- accept either.
mac_from_line() {
  grep -oE '([0-9A-Fa-f]{2}[:_]){5}[0-9A-Fa-f]{2}' <<<"$1" | head -n1 | tr '_' ':'
}

# Startup catch-up: the service (re)starts while devices are already
# connected (after nrs, after login), and gdbus only streams events from
# now on -- without this an already-connected device's cached battery
# stays stale until its next reconnect. `refresh-battery` no-ops unless a
# cache file already exists, so this never probes or opens a menu for an
# unconfigured device. `|| true`: an empty `grep` (nothing connected)
# exits 1 and would trip `set -e` before the monitor loop starts.
{ bluetoothctl devices Connected 2>/dev/null \
    | grep -oE '([0-9A-Fa-f]{2}:){5}[0-9A-Fa-f]{2}' \
    | while IFS= read -r mac; do
        bt-device-probe.sh refresh-battery "$mac" &
      done ; } || true

# BlueZ only reports a nearby paired device (RSSI) while discovering, and
# nothing else keeps discovery on. A short scan every couple of minutes
# is enough to see a device come into range without draining the tablet.
# Not on desktop: its USB adapter shares one radio between A2DP and the
# scan, so every pass chokes speaker audio (see waybar/jbl-speaker.nix).
if [[ "$BT_SCAN" == 1 ]]; then
  { while :; do
      bluetoothctl --timeout 10 scan on >/dev/null 2>&1 || true
      sleep 110
    done ; } &
fi

# chime <wav> <mac>: connect/disconnect sound. The Ember mug is skipped:
# its own poller reconnects constantly and would chime all day.
# A paired device that flaps (weak link, iPhone re-pairing LE/BR-EDR) would
# otherwise ring on every edge: one chime per device+direction per 60 s.
# The log line names the device when one still rings.
chime_dir="${XDG_RUNTIME_DIR:-/tmp}/bt-chime"
mkdir -p "$chime_dir"
chime() {
  local info name key now last
  info=$(bluetoothctl info "$2" 2>/dev/null) || return 0
  # Scanning surfaces strangers' random-address BLE devices; bluez emits
  # Connected: false when it expires them. Only paired devices chime.
  grep -q 'Paired: yes' <<<"$info" || return 0
  name=$(sed -n 's/^[[:space:]]*Name: //p' <<<"$info" | head -n1)
  case "$name" in *Mug*|*Ember*) return 0 ;; esac
  key="$chime_dir/$2-$(basename "$1")"
  now=$(date +%s)
  last=$(cat "$key" 2>/dev/null || echo 0)
  (( now - last >= 60 )) || return 0
  echo "$now" > "$key"
  echo "chime $(basename "$1") $2 ${name:-unknown}" >&2
  [ -e "${XDG_STATE_HOME:-$HOME/.local/state}/notify-quiet" ] || pw-play "$1" >/dev/null 2>&1 || true
}

# "<name> is in range. Connect?" toast, once per device per cooldown. The
# Ember mug is excluded: its own poller connects and caches its state.
inrange_dir="${XDG_RUNTIME_DIR:-/tmp}/bt-inrange"
mkdir -p "$inrange_dir"
announce_in_range() {
  local mac=$1 info name last now
  info=$(bluetoothctl info "$mac" 2>/dev/null) || return 0
  grep -q 'Paired: yes' <<<"$info" || return 0
  grep -q 'Connected: yes' <<<"$info" && return 0
  name=$(sed -n 's/^[[:space:]]*Name: //p' <<<"$info" | head -n1)
  [[ -n "$name" && "$name" != *Mug* && "$name" != *Ember* ]] || return 0
  now=$(date +%s)
  last=$(cat "$inrange_dir/$mac" 2>/dev/null || echo 0)
  (( now - last > 1800 )) || return 0
  echo "$now" > "$inrange_dir/$mac"
  choice=$(timeout 60 notify-send -a bluetooth -A connect=Connect \
    "$name is in range" "Connect?" 2>/dev/null) || true
  if [[ "$choice" == connect ]]; then
    bluetoothctl connect "$mac" >/dev/null 2>&1 || true
  fi
}

# audio_follow <mac>: move sound (and the mic, if it has one) to a device that just connected.
# Priority rules can't do this: display-audio picks the desk output by name, and WirePlumber
# ranks a picked output above any priority. On disconnect it falls back to the previous pick.
bt_node() { # media.class name-prefix; bluez_input nodes spell the MAC with colons
  pw-dump 2>/dev/null | jq -r --arg c "$1" --arg p "$2" '
    first(.[] | select(.info.props?["media.class"]? == $c
      and (.info.props["node.name"] // "" | gsub(":"; "_") | startswith($p))) | .id) // empty'
}
wait_sink() {
  local id
  for _ in {1..16}; do
    id=$(bt_node Audio/Sink "$1") || id=""
    if [[ -n $id ]]; then echo "$id"; return 0; fi
    sleep "${BT_POLL:-0.5}"
  done
  return 1
}
audio_follow() {
  local mac=$1 under=${1//:/_} run=${XDG_RUNTIME_DIR:-/run/user/$UID} info name sink mic
  # pinned by hand, or Sunshine owns the output for a stream
  if [[ -e $run/audio-output-pinned || -e $run/sunshine-streaming ]]; then return 0; fi
  info=$(bluetoothctl info "$mac" 2>/dev/null) || return 0
  grep -q 'UUID: Audio Sink' <<<"$info" || return 0
  name=$(sed -n 's/^[[:space:]]*Name: //p' <<<"$info" | head -n1)
  if ! sink=$(wait_sink "bluez_output.$under"); then
    # The link is up without its audio profile; a second connect brings up what's missing.
    info=$(bluetoothctl info "$mac" 2>/dev/null) || return 0
    grep -q 'Connected: yes' <<<"$info" || return 0
    echo "audio: ${name:-$mac} connected without sound, connecting again" >&2
    timeout 20 bluetoothctl connect "$mac" >/dev/null 2>&1 || true
    if ! sink=$(wait_sink "bluez_output.$under"); then
      echo "audio: ${name:-$mac} still has no output" >&2
      notify-send -a bluetooth "${name:-Bluetooth} has no sound" "It connected, but not for audio. Turn it off and on again." || true
      return 0
    fi
  fi
  wpctl set-default "$sink" || return 0
  mic=$(bt_node Audio/Source "bluez_input.$under") || mic=""
  if [[ -n $mic ]]; then wpctl set-default "$mic" || true; fi
  echo "audio: -> ${name:-$mac} (sink $sink${mic:+, mic $mic})" >&2
}

# A speaker that connected before this service started sent its event to nobody. Once per login:
# a restart after nrs must not override an output picked by hand since.
login_mark="${XDG_RUNTIME_DIR:-/run/user/$UID}/bt-audio-login"
if [[ ! -e $login_mark ]]; then
  touch "$login_mark"
  { bluetoothctl devices Connected 2>/dev/null \
      | grep -oE '([0-9A-Fa-f]{2}:){5}[0-9A-Fa-f]{2}' \
      | while IFS= read -r mac; do audio_follow "$mac" & done ; } || true
fi

# Event source is `gdbus monitor` on org.bluez, NOT a long-lived bare
# `bluetoothctl` REPL. With
# BLE discovery running in the session -- blueman-applet keeps the adapter
# on `Discovering: yes` -- bluetoothctl's monitor mode caches every
# advertising device it overhears and never evicts them; observed
# ballooning to ~290 MB RSS within minutes on the Surface (7.6 GiB total).
# gdbus is a stateless signal printer and stays flat. One line per signal;
# the device object path carries the MAC. Filter on the `org.bluez.Device1`
# interface specifically -- `org.bluez.MediaControl1` also emits a
# `'Connected': <true>` on the same path a beat later.
gdbus monitor --system --dest org.bluez | while IFS= read -r line; do
  case "$line" in
    *dev_*"'org.bluez.Device1'"*"'Connected': <true>"*)
      mac=$(mac_from_line "$line")
      [[ "$mac" =~ ^([0-9A-Fa-f]{2}:){5}[0-9A-Fa-f]{2}$ ]] || continue
      chime "$BT_CONNECT_WAV" "$mac" &
      audio_follow "$mac" &
      (
        first=$(bt-device-probe.sh probe "$mac")
        if [[ "$first" == "1" ]]; then
          "${BT_SCRIPTS_DIR}/bt-device-fields-menu.sh" "$mac"
        fi
      ) &
      ;;
    *dev_*"'org.bluez.Device1'"*"'Connected': <false>"*)
      mac=$(mac_from_line "$line")
      [[ "$mac" =~ ^([0-9A-Fa-f]{2}:){5}[0-9A-Fa-f]{2}$ ]] || continue
      chime "$BT_DISCONNECT_WAV" "$mac" &
      ;;
    *dev_*"'org.bluez.Device1'"*"'RSSI'"*)
      mac=$(mac_from_line "$line")
      [[ "$mac" =~ ^([0-9A-Fa-f]{2}:){5}[0-9A-Fa-f]{2}$ ]] || continue
      announce_in_range "$mac" &
      ;;
    # bluez restores a stale cached Battery1.Percentage on connect and
    # only updates it when the device pushes a GATT battery notification
    # (iOS does this sporadically, never on connect). Mirror blueman:
    # react to the Battery1 appear/change signal so a configured device's
    # tooltip converges to the real value. Matches both InterfacesAdded
    # (Battery1 first appears) and later PropertiesChanged.
    *dev_*"'org.bluez.Battery1'"*"'Percentage'"*)
      mac=$(mac_from_line "$line")
      [[ "$mac" =~ ^([0-9A-Fa-f]{2}:){5}[0-9A-Fa-f]{2}$ ]] || continue
      bt-device-probe.sh refresh-battery "$mac" &
      ;;
  esac
done
