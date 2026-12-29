#!/usr/bin/env bash
# lock-sync defer-lock as hypridle.nix runs it: `defer-lock || lock`. Fake ssh, ip, logger, pidof.
set -uo pipefail

SCRIPT="${LOCK_SYNC_SCRIPT:-$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)/lock-sync.sh}"
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
mkdir -p "$T/shim" "$T/run"; touch "$T/key"
fail=0
check() { if [[ $2 == "$3" ]]; then echo "PASS: $1"; else echo "FAIL: $1: expected '$2', got '$3'"; fail=1; fi; }
shim() { { echo '#!/usr/bin/env bash'; cat; } > "$T/shim/$1"; chmod +x "$T/shim/$1"; }
shim ssh <<'S'
echo "10.0.0.1 aa:bb $(cat "$T/desktop")"
S
shim ip <<'S'
[[ $* == *route* ]] && echo "default via 10.0.0.1 dev x" || echo "10.0.0.1 dev x lladdr aa:bb REACHABLE"
S
shim pidof <<'S'
exit 1
S
shim logger </dev/null
shim lock <<'S'
echo locked >> "$T/locks"
S
export T PATH="$T/shim:$PATH" XDG_RUNTIME_DIR="$T/run" LOCK_SYNC_KEY="$T/key" LOCK_SYNC_LOCK_CMD=lock
locks() { cat "$T/locks" 2>/dev/null | wc -l; }

echo "active 0 unlocked" > "$T/desktop"
sh -c "bash '$SCRIPT' defer-lock || lock" & job=$!
sleep 1; check "waits while desktop is in use" 0 "$(locks)"
bash "$SCRIPT" cancel-defer
for _ in {1..20}; do kill -0 $job 2>/dev/null || break; sleep 0.1; done
kill -0 $job 2>/dev/null; check "cancel ends it at once" 1 $?
check "coming back doesn't lock" 0 "$(locks)"

echo "idle 900 locked" > "$T/desktop"
sh -c "bash '$SCRIPT' defer-lock || lock"
check "idle desktop: locks once" 1 "$(locks)"
exit $fail
