#!/usr/bin/env bash
# Fixture tests for scripts/display-audio.sh: which sink follows which screens.
# shellcheck disable=SC2016
set -uo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
mkdir -p "$T/shim" "$T/run"
printf '#!/usr/bin/env bash\ncat "%s/heads"\n' "$T" > "$T/shim/wlr-randr"
printf '#!/usr/bin/env bash\necho "$1" >> "%s/set"\n' "$T" > "$T/shim/set-sink"
# one line per hotplug event: the next screen list to report
printf '#!/usr/bin/env bash\nfor f in %s/event-*; do cp "$f" "%s/heads"; echo "UDEV [1.0] change /devices/x/drm/card1 (drm)"; sleep 0.2; done\n' "$T" "$T" > "$T/shim/udevadm"
printf '#!/usr/bin/env bash\necho "[$(cat "%s/bt" 2>/dev/null)]"\n' "$T" > "$T/shim/pw-dump"
chmod +x "$T"/shim/*
export PATH="$T/shim:$PATH" XDG_RUNTIME_DIR="$T/run" SET_SINK="$T/shim/set-sink" SETTLE=0
export LEFT_SERIAL=L1 RIGHT_SERIAL=R1 TV_ID="Acme TV 0x01" TV_SINK=hdmi DESK_SINK=spdif

head_() { printf '{"make":"%s","model":"%s","serial":"%s"}' "$@"; }
tv=$(head_ Acme TV 0x01) left=$(head_ HP P240 L1) right=$(head_ HP P240 R1) other=$(head_ Dell U27 Z9)
screens() { local IFS=,; echo "[$*]"; }

fail=0
eq() { if [[ "$2" == "$3" ]]; then echo "PASS: $1"; else echo "FAIL: $1: expected '$2', got '$3'"; fail=1; fi; }
once() { screens "$@" > "$T/heads"; rm -f "$T/set"; bash "$ROOT/scripts/display-audio.sh" once; cat "$T/set" 2>/dev/null | tr '\n' ' '; }

eq "TV alone takes the sound"           "hdmi "  "$(once "$tv")"
eq "both monitors use the desk output"  "spdif " "$(once "$left" "$right")"
eq "one monitor uses the desk output"   "spdif " "$(once "$right")"
eq "TV beside a monitor changes nothing" ""      "$(once "$tv" "$left")"
eq "an unknown screen changes nothing"  ""       "$(once "$other")"
eq "no screens changes nothing"         ""       "$(once)"
touch "$T/run/sunshine-streaming"
eq "a stream owns the sink"             ""       "$(once "$left" "$right")"
rm "$T/run/sunshine-streaming"

echo '{"info":{"props":{"media.class":"Audio/Sink","node.name":"bluez_output.AA.1"}}}' > "$T/bt"
eq "a connected speaker keeps the sound at login" "" "$(once "$left" "$right")"
eq "the TV still takes it"              "hdmi "  "$(once "$tv")"
rm "$T/bt"

# watching: acts at start, then only when the answer changes
screens "$left" "$right" > "$T/heads"; rm -f "$T/set"
screens "$left"  > "$T/event-1"
screens "$tv"    > "$T/event-2"
screens "$tv"    > "$T/event-3"
screens "$right" > "$T/event-4"
bash "$ROOT/scripts/display-audio.sh" >/dev/null 2>&1
eq "follows hotplugs, ignoring repeats" "spdif hdmi spdif " "$(tr '\n' ' ' < "$T/set")"
exit $fail
