#!/usr/bin/env bash
# cairnd on a private session bus: notify-send, gdbus and the cairn CLI.
# Run: nix shell nixpkgs#libnotify nixpkgs#glib nixpkgs#uv nixpkgs#dbus -c bash scripts/tests/test_cairn_dbus.sh
set -euo pipefail
here=$(cd "$(dirname "$0")/../.." && pwd)
if [ -z "${CAIRN_IN_BUS:-}" ]; then exec env CAIRN_IN_BUS=1 dbus-run-session -- bash "$0"; fi

tmp=$(mktemp -d)
export XDG_RUNTIME_DIR=$tmp XDG_STATE_HOME=$tmp/state
py=(uv run --quiet --with dbus-fast python3)
cairnd=("${py[@]}" "$here/home/pinnacle/cairn/cairnd.py")
cairn=("${py[@]}" "$here/home/pinnacle/cairn/cairn.py")
# CAIRND=…/bin/cairnd CAIRN=…/bin/cairn tests a nix-built package instead (no uv needed)
if [ -n "${CAIRND:-}" ]; then cairnd=("$CAIRND") cairn=("$CAIRN") py=(python3); fi
"${cairnd[@]}" & daemon=$!
pids=("$daemon")
trap 'kill "${pids[@]}" 2>/dev/null; rm -rf "$tmp"' EXIT
for _ in $(seq 100); do [ -S "$tmp/cairn.sock" ] && break; sleep 0.1; done
cli() { "${cairn[@]}" "$@"; }

fail=0
check() { if eval "$2"; then echo "ok   $1"; else echo "FAIL $1"; fail=1; fi; }
D=(gdbus call --session -d org.freedesktop.Notifications -o /org/freedesktop/Notifications -m)

check "socket is 600" '[ "$(stat -c %a "$tmp/cairn.sock")" = 600 ]'
check "server info" '[[ $("${D[@]}" org.freedesktop.Notifications.GetServerInformation) == *cairn* ]]'
check "capabilities" '[[ $("${D[@]}" org.freedesktop.Notifications.GetCapabilities) == *actions* ]]'

gdbus monitor --session -d org.freedesktop.Notifications > "$tmp/signals" & pids+=($!)
# not via cli(): a backgrounded function is a subshell, and killing it would orphan the watcher
"${cairn[@]}" watch > "$tmp/frames" & pids+=($!)
sleep 0.5

id=$(notify-send -p -a Tester hello world)
sleep 0.3
check "frame has item" 'command grep -q "\"summary\":\"hello\"" "$tmp/frames"'
check "dismiss ok" 'cli dismiss "$id"'
sleep 0.3
check "closed reason 2" 'command grep -q "NotificationClosed (uint32 $id, uint32 2)" "$tmp/signals"'

id=$(notify-send -p -a Tester bye)
"${D[@]}" org.freedesktop.Notifications.CloseNotification "$id" > /dev/null
sleep 0.3
check "closed reason 3" 'command grep -q "NotificationClosed (uint32 $id, uint32 3)" "$tmp/signals"'

act() {  # act KEY...: notify with action KEY, invoke it through the cli, echo what notify-send got
  timeout 5 notify-send -p -A "$*=Go" -a Tester ask q > "$tmp/act" & ns=$!
  for _ in $(seq 50); do [ -s "$tmp/act" ] && break; sleep 0.1; done
  cli action "$(head -1 "$tmp/act")" "$@" || true
  wait "$ns" || true
  sed -n 2p "$tmp/act"
}
check "action reaches notify-send" '[ "$(act yes)" = yes ]'
check "action key with a space" '[ "$(act two words)" = "two words" ]'

notify-send -a "Two Words" x
sleep 0.3
check "spaced app in frame" '[[ $(tail -1 "$tmp/frames") == *"\"app\":\"Two Words\""* ]]'
cli clear "Two Words" || true
sleep 0.3
check "clear spaced app" '[[ $(tail -1 "$tmp/frames") != *"\"app\":\"Two Words\""* ]]'

"${py[@]}" -c 'import socket, sys
s = socket.socket(socket.AF_UNIX); s.connect(sys.argv[1]); s.sendall(b"a" * 70000 + b"\n"); s.recv(64)' \
  "$tmp/cairn.sock" || true
check "oversize line leaves cairnd up" '[[ $("${D[@]}" org.freedesktop.Notifications.GetServerInformation) == *cairn* ]]'

check "second cairnd refuses" '! timeout 20 "${cairnd[@]}" 2> "$tmp/second"'
check "second cairnd names the owner" 'command grep -q "owned by :.* (pid [0-9]*)" "$tmp/second"'
check "socket survives second cairnd" '[ -S "$tmp/cairn.sock" ] && cli read-all'

check "bad command errors" '! cli frobnicate 2>/dev/null'
cli dnd on || true
sleep 0.2
check "dnd in frame" '[[ $(tail -1 "$tmp/frames") == *"\"dnd\":true"* ]]'

kill "$daemon"
sleep 2.5
check "watch reports down" 'command grep -q "\"down\": *true" "$tmp/frames"'
exit $fail
