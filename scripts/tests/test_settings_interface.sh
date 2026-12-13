#!/usr/bin/env bash
# Fixture tests for scripts/settings/interface.sh.
# shellcheck disable=SC2016,SC2154 # shim bodies expand when run; fail comes from the sourced testlib
set -uo pipefail
# shellcheck source=/dev/null
source "$(dirname "${BASH_SOURCE[0]}")/settings_testlib.sh"
H="$SETTINGS_DIR/interface.sh"

shim snark '[[ "$1" == status ]] && echo "snark: ${SNARK_STATE:-on}"; [[ "$1" == toggle ]] && echo "snark: off"; exit 0'
shim notify-send
shim desktop-prefs '[[ "$2" == status ]] && echo "${AWAKE_STATE:-off}"; exit 0'
shim systemctl 'exit "${IDLE_RC:-0}"'
export XDG_STATE_HOME="$T/state"

out=$(SNARK_STATE=on bash "$H" --list)
assert_has "on: offers off" "turn it off" "$out"
out=$(SNARK_STATE=off bash "$H" --list)
assert_has "off: offers on" "turn it on" "$out"

: > "$FAKE_LOG"; printf 'Snark is on\n' > "$PICKS"
SNARK_STATE=on bash "$H"
assert_has "toggle runs snark" "snark toggle" "$(cat "$FAKE_LOG")"
assert_has "toggle toasts" "notify-send" "$(cat "$FAKE_LOG")"

out=$(bash "$H" --list)
assert_has "awake off: offers on" "Stay awake: stop" "$out"
assert_lacks "idle running: no warning" "Automatic locking is off" "$out"
assert_has "idle stopped: warns" "Automatic locking is off" "$(IDLE_RC=3 bash "$H" --list)"

: > "$FAKE_LOG"; printf 'Stay awake is on\n' > "$PICKS"
AWAKE_STATE=on bash "$H"
assert_has "awake off runs desktop-prefs" "desktop-prefs awake off" "$(cat "$FAKE_LOG")"

printf 'sound is on\n' > "$PICKS"; bash "$H"
assert_has "sound off sets the flag" "sound is off" "$(bash "$H" --list)"
printf 'sound is off\n' > "$PICKS"; bash "$H"
assert_has "sound on clears it" "sound is on" "$(bash "$H" --list)"

exit "$fail"
