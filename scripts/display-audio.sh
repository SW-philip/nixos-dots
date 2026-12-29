#!/usr/bin/env bash
# Sound follows the screens: the TV's HDMI when it is the only one connected,
# the desk output when a desk monitor is. Watches kernel hotplug events, not the
# compositor's: Pinnacle sends none when a monitor is plugged back in.
#   display-audio [once]
# Env (home/session/display-audio.nix): SET_SINK, TV_ID ("make model serial"),
# TV_SINK, DESK_SINK, LEFT_SERIAL, RIGHT_SERIAL.
set -euo pipefail

streaming="${XDG_RUNTIME_DIR:-/run/user/$(id -u)}/sunshine-streaming"
last=""

bluetooth_on() {
  pw-dump 2>/dev/null | jq -e 'any(.[]; .info.props?["media.class"]? == "Audio/Sink"
    and (.info.props["node.name"] // "" | startswith("bluez_output")))' >/dev/null
}

apply() {
  local want
  # Sunshine owns the default sink for a stream; forcing another stalls its audio.
  [[ -e $streaming ]] && return 0
  want=$(wlr-randr --json 2>/dev/null | jq -r \
      --arg tv "$TV_ID" --arg l "$LEFT_SERIAL" --arg r "$RIGHT_SERIAL" \
      --arg tvsink "$TV_SINK" --arg desk "$DESK_SINK" '
        map({id: "\(.make) \(.model) \(.serial)", serial}) as $s
        | if ($s | length) == 1 and $s[0].id == $tv then $tvsink
          elif any($s[]; .serial == $l or .serial == $r) and all($s[]; .id != $tv) then $desk
          else "" end') || return 0
  # only a change acts, so a sink picked by hand survives unrelated events
  if [[ -z $want || $want == "$last" ]]; then return 0; fi
  # at login, don't take the sound back from a speaker that connected first
  if [[ -z $last && $want == "$DESK_SINK" ]] && bluetooth_on; then last=$want; return 0; fi
  last=$want
  "$SET_SINK" "$want"
}

apply
[[ ${1:-} == once ]] && exit 0

while read -r line; do
  case $line in
    *" change "*) sleep "${SETTLE:-2}"; apply ;;
  esac
done < <(udevadm monitor --udev --subsystem-match=drm)
