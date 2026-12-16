#!/usr/bin/env bash
# Move what sqlch is playing to the other host, or pull it here if only the
# other host is playing. The bridge (sqlch-http-bridge.py) does the move.
set -euo pipefail

BRIDGE=${SQLCH_BRIDGE_URL:-http://127.0.0.1:8766}

toast() {
  notify-send -a sqlch -u low -h string:x-canonical-private-synchronous:sqlch-handoff "$1" "${2:-}" || true
}

# a handoff takes seconds; a second press meanwhile would send it straight back
exec 9>"${XDG_RUNTIME_DIR:-/tmp}/sqlch-handoff.lock"
flock -n 9 || exit 0

fleet=$(curl -sf -m 5 "$BRIDGE/fleet") || { toast "sqlch" "The bridge isn't answering"; exit 1; }

# playing beats paused, and this host beats the other
read -r src dst < <(jq -r '
  .self as $self | .hosts as $h
  | ([$h | keys[] | select(. != $self)][0] // "") as $peer
  | [$self, $peer] | map(select($h[.].current != null))
  | (map(select($h[.].paused != true)) + .)[0] // ""
  | if . == "" then "- -" elif . == $self then "\($self) \($peer)" else "\(.) \($self)" end' <<<"$fleet")

if [[ $src == - ]]; then toast "Nothing playing"; exit 0; fi

toast "→ $dst"
reply=$(curl -s -m 40 -H 'Content-Type: application/json' \
  -d "$(jq -nc --arg from "$src" --arg to "$dst" '{$from, $to}')" "$BRIDGE/handoff") || reply='{}'
if [[ $(jq -r '.ok // false' <<<"$reply") == true ]]; then
  toast "Playing on $dst" "$(jq -r '.warning // ""' <<<"$reply")"
else
  toast "Couldn't move to $dst" "$(jq -r '.error // "no answer"' <<<"$reply")"
  exit 1
fi
