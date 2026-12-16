#!/usr/bin/env bash
# sqlch-handoff picks the right direction. curl and notify-send are faked.
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
tmp=$(mktemp -d); trap 'rm -rf "$tmp"' EXIT
mkdir "$tmp/bin"
cat > "$tmp/bin/curl" <<'F'
#!/usr/bin/env bash
case "$*" in
  */fleet*) [[ -n $FLEET ]] || exit 7; echo "$FLEET" ;;
  *) while [[ $1 != -d ]]; do shift; done; echo "$2" >> "$LOG"; echo "$REPLY_JSON" ;;
esac
F
cat > "$tmp/bin/notify-send" <<'F'
#!/usr/bin/env bash
echo "toast: ${*: -2}" >> "$LOG"
F
chmod +x "$tmp"/bin/*
export PATH="$tmp/bin:$PATH" XDG_RUNTIME_DIR="$tmp" LOG="$tmp/log" REPLY_JSON='{"ok":true}'
on='{"ok":true,"current":{"type":"station"},"paused":false}'
held='{"ok":true,"current":{"type":"station"},"paused":true}'
off='{"ok":true,"current":null}'
down='{"ok":false,"error":"timed out"}'
fails=0
check() { # name, desktop, surface, expected text in the log
  : > "$LOG"
  FLEET="{\"self\":\"desktop\",\"hosts\":{\"desktop\":$2,\"surface\":$3}}" "$here/../sqlch-handoff.sh" || true
  if grep -qF -- "$4" "$LOG"; then echo "ok   $1"; else echo "FAIL $1"; cat "$LOG"; fails=1; fi
}
push='{"from":"desktop","to":"surface"}' pull='{"from":"surface","to":"desktop"}'
check "here only: push" "$on" "$off" "$push"
check "there only: pull" "$off" "$on" "$pull"
check "both: push" "$on" "$on" "$push"
check "paused here, playing there: pull" "$held" "$on" "$pull"
check "paused here: push" "$held" "$off" "$push"
check "idle: says so" "$off" "$off" "Nothing playing"
check "idle, peer down: says so" "$off" "$down" "Nothing playing"
REPLY_JSON='{"ok":false,"error":"surface could not play it"}' \
  check "a failure shows why" "$on" "$down" "surface could not play it"
exit $fails
