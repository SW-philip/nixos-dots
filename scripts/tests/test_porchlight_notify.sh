#!/usr/bin/env bash
# Fixture tests for scripts/porchlight-notify.sh with fake wrangler and notify-send.
set -uo pipefail

SCRIPT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)/porchlight-notify.sh"
T=$(mktemp -d)
trap 'rm -rf "$T"' EXIT
mkdir -p "$T/shim"
fail=0
assert_eq() {
  if [[ "$2" != "$3" ]]; then echo "FAIL: $1 — expected '$2', got '$3'"; fail=1; else echo "PASS: $1"; fi
}

cat > "$T/shim/wrangler" <<'SHIM'
#!/usr/bin/env bash
printf '%s\n' "$*" > "$T/sql"
cat "$T/reply"
exit "$(cat "$T/code")"
SHIM
cat > "$T/shim/notify-send" <<'SHIM'
#!/usr/bin/env bash
[[ -e $T/no-daemon ]] && exit 1
printf '%s\n' "${@:3}" >> "$T/toast"
SHIM
chmod +x "$T/shim/"*
export T PATH="$T/shim:$PATH" XDG_STATE_HOME="$T/state"
last="$T/state/porchlight-notify/last"
run() { : > "$T/toast"; echo "$1" > "$T/code"; printf '%s' "$2" > "$T/reply"; bash "$SCRIPT" 2>/dev/null; }
row() { printf '{"at":"%s","country":"US","network":"Example Net","agent":"%s"}' "$1" "$2"; }

run 0 '[{"results":[]}]'
assert_eq "no bites, no toast" "" "$(cat "$T/toast")"

touch "$T/no-daemon"
run 0 "[{\"results\":[$(row '2026-12-25 01:00:00' bot)]}]"
assert_eq "undelivered toast is not marked seen" no "$([[ -e $last ]] && echo yes || echo no)"
rm "$T/no-daemon"

run 0 "[{\"results\":[$(row '2026-12-25 01:00:00' '<b>bot</b>\u001b&')]}]"
assert_eq "one bite, markup stripped" $'Something took the bait\nUS\nExample Net\nbbot/b' "$(cat "$T/toast")"
assert_eq "bite marked seen" "2026-12-25 01:00:00" "$(cat "$last")"

run 0 "[{\"results\":[$(row '2026-12-25 02:00:00' a),$(row '2026-12-25 03:00:00' b)]}]"
assert_eq "several bites share a toast" "2 visitors took the bait" "$(head -1 "$T/toast")"
assert_eq "query starts from the last seen bite" 1 "$(grep -c "at > '2026-12-25 01:00:00'" "$T/sql")"

run 0 '[{"results":[{"at":"2026-12-25 04:00:00","country":"US","network":null,"agent":"a","answered_at":"2026-12-25 04:00:00","said":"Bob\nsecond line"}]}]'
assert_eq "an answer is quoted, first line only" $'Something answered the interview\nUS\na\nSays: Bob' "$(cat "$T/toast")"

run 0 '[{"results":[{"at":"2026-12-25 05:00:00","country":"US","network":null,"agent":"a","used_at":"2026-12-25 05:00:00"}]}]'
assert_eq "a used key is called out" "Something tried the stolen key" "$(head -1 "$T/toast")"

run 1 'fetch failed'
assert_eq "offline is silent" "" "$(cat "$T/toast")"

run 1 'necessary to set a CLOUDFLARE_API_TOKEN'
assert_eq "dead login warns" "Porchlight can't check its log" "$(head -1 "$T/toast")"
run 1 'necessary to set a CLOUDFLARE_API_TOKEN'
assert_eq "dead login warns once" "" "$(cat "$T/toast")"

echo "x' OR 1=1 --" > "$last"
run 0 '[{"results":[]}]'
assert_eq "corrupt state is not put in the query" 1 "$(grep -c "at > '1970-01-01 00:00:00'" "$T/sql")"

exit $fail
