#!/usr/bin/env bash
# Fixture tests for scripts/demo-mode.sh and home/zsh/demo.zsh.
# shellcheck disable=SC2016
set -uo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
mkdir -p "$T/shim" "$T/run" "$T/cfg"
export XDG_RUNTIME_DIR="$T/run" XDG_CONFIG_HOME="$T/cfg" LOG="$T/log" DND="$T/dnd" PATH="$T/shim:$PATH"
echo false > "$DND"
for c in niri systemctl; do printf '#!/usr/bin/env bash\necho "%s $*" >> "$LOG"\n' "$c" > "$T/shim/$c"; done
cat > "$T/shim/swaync-client" <<'S'
#!/usr/bin/env bash
echo "swaync $*" >> "$LOG"
case "$1" in -D) cat "$DND" ;; -dn) echo true > "$DND" ;; -df) echo false > "$DND" ;; esac
S
chmod +x "$T"/shim/*
D="$ROOT/scripts/demo-mode.sh"; fail=0
eq() { if [[ "$2" == "$3" ]]; then echo "PASS: $1"; else echo "FAIL: $1: expected '$2', got '$3'"; fail=1; fi; }

eq "starts off" "demo mode: off" "$(bash "$D")"
eq "on" "demo mode: on" "$(bash "$D" on)"
eq "dnd on" true "$(cat "$DND")"
eq "rules written" yes "$([[ -s $T/cfg/niri/demo.kdl ]] && echo yes)"
eq "clipboard stopped" 1 "$(grep -c 'systemctl --user stop cliphist' "$LOG")"
bash "$D" on >/dev/null
eq "second on keeps the saved dnd" false "$(cat "$T/run/demo-mode")"
eq "off" "demo mode: off" "$(bash "$D" off)"
eq "dnd restored" false "$(cat "$DND")"
eq "rules gone" no "$([[ -e $T/cfg/niri/demo.kdl ]] && echo yes || echo no)"
echo true > "$DND"; bash "$D" on >/dev/null; bash "$D" off >/dev/null
eq "dnd left on if it was on" true "$(cat "$DND")"
bash "$D" on >/dev/null; rm "$T/run/demo-mode"; bash "$D" clean
eq "clean removes stale rules" no "$([[ -e $T/cfg/niri/demo.kdl ]] && echo yes || echo no)"
bash "$D" bogus 2>/dev/null; eq "bad arg" 2 $?

if command -v zsh >/dev/null; then
  out=$(zsh -f -c '
    HISTFILE=$XDG_RUNTIME_DIR/hist; HISTSIZE=100; SAVEHIST=100
    _atuin_preexec() { :; }; preexec_functions=(_atuin_preexec keep)
    source '"$ROOT"'/home/zsh/demo.zsh
    print -s "secret command"
    touch $_demo_flag; _demo_precmd_check
    print "in:$(fc -l 1 2>/dev/null | grep -c secret):${(j.,.)preexec_functions}"
    rm $_demo_flag; _demo_precmd_check
    print "out:$(fc -l 1 | grep -c secret):${(j.,.)preexec_functions}"' 2>&1)
  eq "zsh hides then restores" $'in:0:keep\nout:1:_atuin_preexec,keep' "$out"
fi
exit "$fail"
