#!/usr/bin/env bash
# Fixture tests for scripts/goodnight.sh: a real temp git repo with bare "origin" and "pi"
# remotes, fake ssh/hostname/systemctl/nixos-version, and a fake deploy-all.sh that records
# how it was called. No real host is touched.
set -uo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
SCRIPT=$ROOT/scripts/goodnight.sh
T=$(mktemp -d)
trap 'rm -rf "$T"' EXIT

fail=0
assert_eq() {
  if [[ "$2" != "$3" ]]; then echo "FAIL: $1 — expected '$2', got '$3'"; fail=1; else echo "PASS: $1"; fi
}
assert_has() { # name haystack needle
  if [[ "$2" != *"$3"* ]]; then echo "FAIL: $1 — missing '$3' in: $2"; fail=1; else echo "PASS: $1"; fi
}

mkdir -p "$T/boot" "$T/never-back" "$T/uptime" "$T/bin" "$T/down" "$T/rev" "$T/btrbk" "$T/units" "$T/escrow" "$T/state" "$T/jobs"

# ---- fakes ----------------------------------------------------------------
printf '#!/bin/sh\ncat %s/me 2>/dev/null || echo SWsurface\n' "$T" > "$T/bin/hostname"
# never a real sudo: a self-reboot test must not be able to reboot this machine
printf '#!/bin/sh\necho "$*" >> %s/self-reboot.log\n' "$T" > "$T/bin/sudo"
cat > "$T/bin/ssh" <<EOF
#!/usr/bin/env bash
T=$T
args=("\$@"); while [[ \${args[0]} == -o ]]; do args=("\${args[@]:2}"); done
host=\${args[0]#prepko@}; cmd=\${args[1]:-}
[[ -e \$T/down/\$host ]] && exit 255
case \$cmd in
  true) exit 0 ;;
  *boot_id*) cat "\$T/boot/\$host" 2>/dev/null || echo b0; exit 0 ;;
  *"systemctl reboot"*) echo "\$host" >> "\$T/reboot.log"; [[ -e \$T/sudo-refused ]] && exit 1
     [[ -e \$T/never-back/\$host ]] || echo "b\$(wc -l < "\$T/reboot.log")" > "\$T/boot/\$host"; exit 255 ;;
  "cut -d. -f1 /proc/uptime") cat "\$T/uptime/\$host" 2>/dev/null || echo 99999; exit 0 ;;
  *nixos-version*) cat "\$T/rev/\$host" 2>/dev/null; exit 0 ;;
  *"/mnt/backup/btrbk/"*) n=\$(sed -E 's#.*btrbk/([a-z]+).*#\1#' <<<"\$cmd"); cat "\$T/btrbk/\$n" 2>/dev/null; exit 0 ;;
  "cat /etc/goodnight/jobs.json"*) cat "\$T/jobs/\$host-system.json" 2>/dev/null; exit 0 ;;
  *"/.config/goodnight/jobs.json"*) cat "\$T/jobs/\$host-user.json" 2>/dev/null; exit 0 ;;
  *"start --wait"*) u=\${cmd##* }; u=\${u%.service}; echo "\$host \$u" >> "\$T/started.log"; exit \$(cat "\$T/units/\$host-\$u.rc" 2>/dev/null || echo 0) ;;
  *"show -p Result -p ExecMainExitTimestamp"*) u=\${cmd##* }; u=\${u%.service}; cat "\$T/units/\$host-\$u.sd" 2>/dev/null; exit 0 ;;
  *"show -p Result -p InvocationID"*) u=\${cmd##* }; echo "Result=\$(cat "\$T/units/\$host-\$u" 2>/dev/null || echo success)"; echo "InvocationID=inv-\${u%.service}"; exit 0 ;;
  *"journalctl"*"_SYSTEMD_INVOCATION_ID=inv-"*) echo "last words of \${cmd#*inv-}"; exit 0 ;;
  *key-escrow*) n=\$(grep -oE 'key-escrow/[A-Za-z]+' <<<"\$cmd" | cut -d/ -f2); cat "\$T/escrow/\$n" 2>/dev/null; exit 0 ;;
esac
exit 0
EOF
printf '#!/bin/sh\ncat %s/rev/surface 2>/dev/null\n' "$T" > "$T/bin/nixos-version"
cat > "$T/bin/systemctl" <<EOF
#!/bin/sh
u=\$(echo "\$@" | awk '{print \$NF}')
cat $T/units/surface-\$u 2>/dev/null || echo success
EOF
printf '#!/bin/sh\necho "NOTIFY: $*" >> %s/notify.log\n' "$T" > "$T/bin/notify-send"
cat > "$T/audit-stub" <<EOF
#!/bin/sh
[ "\$1" = --report ] && { echo "audit report stub"; exit 0; }
exit \$(cat $T/audit.rc 2>/dev/null || echo 0)
EOF
chmod +x "$T"/bin/* "$T/audit-stub"
echo 0 > "$T/audit.rc"

# ---- repo: A <- B (main). origin and pi mirror both at B ------------------
git init -q --bare "$T/origin.git"; git init -q --bare "$T/pi.git"
git init -q -b main "$T/repo"
git -C "$T/repo" config user.email t@t; git -C "$T/repo" config user.name t
mkdir -p "$T/repo/scripts"
cat > "$T/repo/scripts/deploy-all.sh" <<EOF
#!/usr/bin/env bash
echo "NONINTERACTIVE=\${NONINTERACTIVE:-} args=\$*" >> $T/deploy.log
rc=\$(cat $T/deploy.rc 2>/dev/null || echo 0); exit \$rc
EOF
chmod +x "$T/repo/scripts/"*.sh
echo a > "$T/repo/f"; git -C "$T/repo" add -A; git -C "$T/repo" commit -qm A
A=$(git -C "$T/repo" rev-parse HEAD)
echo b >> "$T/repo/f"; git -C "$T/repo" commit -qam B
B=$(git -C "$T/repo" rev-parse HEAD)
git -C "$T/repo" remote add origin "$T/origin.git"; git -C "$T/repo" remote add pi "$T/pi.git"
git -C "$T/repo" push -q origin main; git -C "$T/repo" push -q pi main
echo c >> "$T/repo/f"; git -C "$T/repo" commit -qam C-unshipped
C=$(git -C "$T/repo" rev-parse HEAD)   # ahead of main, only local (wip)

stamp() { date -d "$1 hours ago" +%Y%m%dT%H%M; }
fresh_world() {
  rm -rf "$T/me" "$T/self-reboot.log" "${T:?}/boot"/* "$T/never-back"/* "$T/uptime"/* "$T/reboot.log" "$T/sudo-refused" "$T/down"/* "$T/rev"/* "$T/units"/* "$T/deploy.log" "$T/deploy.rc" "$T/notify.log" "$T/state"/* "$T/escrow"/* "$T/jobs"/* "$T/started.log"
  for h in pi retro desktop surface; do echo "$A" > "$T/rev/$h"; done   # everyone one commit behind main
  { echo "home.$(stamp 3)"; } > "$T/btrbk/home"; { echo "persist.$(stamp 3)"; } > "$T/btrbk/persist"
  date +%s > "$T/escrow/SWphil"; date +%s > "$T/escrow/SWsurface"
  echo 0 > "$T/audit.rc"
}
gn() { # args... ; runs goodnight against the fixture, prints combined output
  PATH="$T/bin:$PATH" GOODNIGHT_STATE="$T/state" GOODNIGHT_REPO="$T/repo" GOODNIGHT_WAKE_WAIT=0 GOODNIGHT_STREAM_WAIT=0 \
    GOODNIGHT_AUDIT="$T/audit-stub" GOODNIGHT_NOTIFY=1 FLEET_JSON="$ROOT/hosts/inventory.json" \
    bash "$SCRIPT" "$@" 2>&1
}
# a planner stub: canned plan per host from $T/plan/<host> (default fine)
mkdir -p "$T/plan"
cat > "$T/plan-stub" <<STUB
#!/usr/bin/env bash
shift; [ "\${1:-}" = --json ] && shift
if [ \$# -gt 0 ]; then hosts="\$*"; else hosts="surface retro pi desktop"; fi
for h in \$hosts; do a=\$(cat $T/plan/\$h 2>/dev/null || echo fine); printf '{"host":"%s","action":"%s","reasons":["test"],"blocks":[],"facts":{"uptime_days":1}}\\n' "\$h" "\$a"; done | jq -s .
STUB
chmod +x "$T/plan-stub"
gnr() { echo SWphil > "$T/me"; GOODNIGHT_REBOOT_PLAN="$T/plan-stub" GOODNIGHT_REBOOT_WAIT=3 GOODNIGHT_REBOOT_SETTLE=${SETTLE:-0} GOODNIGHT_REBOOT_POLL=1 gn "$@"; }
phase_status() { jq -r ".phases.$1.status" "$T/state/report.json"; }

# ---- 1. deploy disabled: reports, never calls deploy-all -------------------
fresh_world
out=$(gn run deploy); rc=$?
assert_eq "disabled: rc 0" 0 "$rc"
assert_eq "disabled: status skipped" skipped "$(phase_status deploy)"
assert_has "disabled: lists hosts it would deploy" "$out" "would deploy: pi retro desktop surface"
[[ ! -e $T/deploy.log ]] && echo "PASS: disabled: deploy-all not called" || { echo "FAIL: disabled: deploy-all was called"; fail=1; }

# ---- 2. enabled: non-interactive, only hosts that need it ------------------
fresh_world
echo "$B" > "$T/rev/retro"            # current
echo "$C" > "$T/rev/desktop"          # ahead of main: unshipped work
echo "$(printf 'f%.0s' {1..40})" > "$T/rev/pi"   # commit this repo has never seen
out=$(GOODNIGHT_DEPLOY=1 gn run deploy); rc=$?
assert_eq "enabled: rc 0" 0 "$rc"
assert_eq "enabled: status ok" ok "$(phase_status deploy)"
assert_eq "enabled: only surface deployed, non-interactively" "NONINTERACTIVE=1 args=surface" "$(cat "$T/deploy.log")"
assert_has "enabled: ahead host left alone" "$out" "desktop: ahead of main"
assert_has "enabled: unknown commit left alone" "$out" "pi: running ffffffff, not in this repo"
assert_has "enabled: current host noted" "$out" "retro: current"

# ---- 3. unreachable host is excluded and reported by wake -------------------
fresh_world; touch "$T/down/retro"
out=$(GOODNIGHT_DEPLOY=1 gn run wake deploy)
assert_eq "wake: warn" warn "$(phase_status wake)"
assert_has "wake: names the host" "$out" "unreachable after 0s: retro"
assert_eq "wake: deploy skips retro" "NONINTERACTIVE=1 args=pi desktop surface" "$(cat "$T/deploy.log")"
assert_has "wake: pending note" "$out" "retro: unreachable, pending"

# ---- 4. hold skips once and clears itself -----------------------------------
fresh_world
gn hold >/dev/null
out=$(GOODNIGHT_DEPLOY=1 gn run deploy)
assert_has "hold: skipped" "$out" "held (goodnight hold)"
[[ ! -e $T/deploy.log && ! -e $T/state/hold ]] && echo "PASS: hold: nothing deployed, hold cleared" || { echo "FAIL: hold: deploy ran or hold remains"; fail=1; }

# ---- 5. live stream (exit 4) postpones; failure (exit 1) fails and notifies -
fresh_world; echo 4 > "$T/deploy.rc"
out=$(GOODNIGHT_DEPLOY=1 gn run deploy); rc=$?
assert_eq "stream: rc 0 (postponed is not a failure)" 0 "$rc"
assert_has "stream: postponed" "$out" "postponed: a Sunshine stream stayed live"
fresh_world; echo 1 > "$T/deploy.rc"
out=$(GOODNIGHT_DEPLOY=1 gn run deploy); rc=$?
assert_eq "failure: rc 1" 1 "$rc"
assert_eq "failure: status fail" fail "$(phase_status deploy)"
assert_has "failure: notification sent" "$(cat "$T/notify.log")" "goodnight: a phase failed"

# ---- 6. dry run builds only --------------------------------------------------
fresh_world
out=$(gn run --dry-run deploy)
assert_has "dry-run: build-only call" "$(cat "$T/deploy.log")" "args=--build-only pi retro desktop surface"
assert_has "dry-run: announces itself" "$out" "dry run: pi retro desktop surface build cleanly"

# ---- 7. backups ---------------------------------------------------------------
fresh_world
out=$(gn run backups)
assert_eq "backups: all fresh = ok" ok "$(phase_status backups)"
fresh_world; echo "home.$(stamp 60)" > "$T/btrbk/home"; rm "$T/escrow/SWsurface"
git -C "$T/repo" push -q --force pi "$A:refs/heads/main"     # mirror now behind GitHub
out=$(gn run backups)
assert_eq "backups: stale + missing = fail" fail "$(phase_status backups)"
assert_has "backups: stale btrbk" "$out" "btrbk home: newest backup snapshot is 60h old"
assert_has "backups: mirror mismatch" "$out" "mirror: pi main"
assert_has "backups: missing escrow" "$out" "key-escrow surface: no bundle on the pi"
git -C "$T/repo" push -q --force pi "$B:refs/heads/main"

# ---- 8. jobs --------------------------------------------------------------------
jobs_world() {
  fresh_world; echo SWnone > "$T/me"   # every host over the fake ssh
  echo '{"btrbk-daily":{"every":"day","stage":"data"},"btrfs-scrub@-":{"every":"month","stage":"long"}}' > "$T/jobs/desktop-system.json"
  echo '{"icloud-pull":{"every":"day","stage":"data"}}' > "$T/jobs/desktop-user.json"
  echo '{"nix-gc":{"every":"week","stage":"upkeep"},"git-maintain":{"every":"week","stage":"upkeep"}}' > "$T/jobs/pi-system.json"
}
jobs_world
out=$(gn run data)
assert_eq "jobs: data stage runs only data jobs, system then user" "desktop btrbk-daily
desktop icloud-pull" "$(cat "$T/started.log")"
assert_eq "jobs: all ok" ok "$(phase_status data)"
rm -f "$T/started.log"; out=$(gn run data)
[[ ! -e $T/started.log ]] && echo "PASS: jobs: a job that just succeeded is not due" || { echo "FAIL: jobs: reran $(cat "$T/started.log")"; fail=1; }
assert_has "jobs: nothing due" "$out" "nothing due"

jobs_world; printf 'success\n@%s\n' "$(date +%s)" > "$T/units/pi-nix-gc.sd"
out=$(gn run upkeep)
assert_eq "jobs: a hand-run success counts, the other weekly job runs" "pi git-maintain" "$(cat "$T/started.log")"
rm -f "$T/started.log" "$T/units/pi-nix-gc.sd"; gn run upkeep >/dev/null
[[ ! -e $T/started.log ]] && echo "PASS: jobs: a success systemd reported outlives a reboot" || { echo "FAIL: jobs: reran $(cat "$T/started.log")"; fail=1; }

jobs_world; echo 3 > "$T/units/desktop-btrbk-daily.rc"; echo exit-code > "$T/units/desktop-btrbk-daily.service"
out=$(gn run data); rc=$?
assert_eq "jobs: a failed job warns, the run goes on" "warn 0" "$(phase_status data) $rc"
assert_has "jobs: names the failure" "$out" "desktop btrbk-daily: FAILED (exit-code)"
assert_has "jobs: points at the run's journal" "$out" "; ssh desktop journalctl _SYSTEMD_INVOCATION_ID=inv-btrbk-daily"
assert_has "jobs: quotes the run's last words" "$out" "| last words of btrbk-daily"
assert_has "jobs: later jobs still ran" "$(cat "$T/started.log")" "desktop icloud-pull"
rm -f "$T/started.log" "$T/units/desktop-btrbk-daily.rc"; gn run data >/dev/null
assert_eq "jobs: a failed job is due again" "desktop btrbk-daily" "$(cat "$T/started.log")"

jobs_world; out=$(gn run --dry-run data)
[[ ! -e $T/started.log ]] && echo "PASS: jobs: dry run starts nothing" || { echo "FAIL: jobs: dry run started $(cat "$T/started.log")"; fail=1; }
assert_has "jobs: dry run lists what is due" "$out" "desktop btrbk-daily: due (dry run"

jobs_world; echo SWphil > "$T/me"; rm -f "$T/plan"/*; echo reboot > "$T/plan/desktop"
out=$(GOODNIGHT_REBOOT=1 gnr run reboot long)
assert_has "jobs: long jobs wait while this host reboots itself" "$out" "desktop: long jobs wait"
[[ ! -e $T/started.log ]] && echo "PASS: jobs: no long job started" || { echo "FAIL: jobs: started $(cat "$T/started.log")"; fail=1; }
jobs_world
out=$(gn run long)
assert_eq "jobs: long jobs run on an ordinary night" "desktop btrfs-scrub@-" "$(cat "$T/started.log")"

jobs_world; out=$(gn run data)
assert_has "notify: one summary on an ok night" "$(cat "$T/notify.log")" "goodnight: all ok"
echo '{"phases": {"housekeeping": {"status": "ok"}}}' > "$T/state/report.json"; gn run data >/dev/null
assert_eq "report: retired phases drop out" null "$(phase_status housekeeping)"

# ---- 9. audit phase and report merge ---------------------------------------------
fresh_world; echo '{"generated_at": 1, "hosts": {"surface": {"grade": "A"}}}' > "$T/state/report.json"
echo 1 > "$T/audit.rc"
out=$(gn run audit); rc=$?
assert_eq "audit: new failures -> rc 1" 1 "$rc"
assert_eq "audit: phase fail" fail "$(phase_status audit)"
assert_eq "report keeps the audit's hosts" A "$(jq -r .hosts.surface.grade "$T/state/report.json")"
fresh_world
gn run wake >/dev/null; gn run audit >/dev/null
assert_eq "a later partial run keeps earlier phases" "ok ok" "$(phase_status wake) $(phase_status audit)"

# ---- 6. reboot phase (desktop drives, as at 02:30) --------------------------
fresh_world; echo SWphil > "$T/me"
fresh_world; rm -f "$T/plan"/*; echo reboot > "$T/plan/surface"; echo reboot > "$T/plan/pi"
out=$(gnr run reboot); rc=$?
assert_eq "reboot off: nothing rebooted" "" "$(cat "$T/reboot.log" 2>/dev/null)"
assert_has "reboot off: report only" "$out" "would reboot: surface pi"

fresh_world; rm -f "$T/plan"/*; echo reboot > "$T/plan/surface"; echo reboot > "$T/plan/pi"
out=$(GOODNIGHT_REBOOT=1 gnr run reboot); rc=$?
assert_eq "reboot on: rc 0" 0 "$rc"
assert_eq "reboot on: one at a time, in plan order" "surface pi" "$(tr '\n' ' ' < "$T/reboot.log" | sed 's/ $//')"
assert_has "reboot on: summary" "$out" "rebooted: surface pi"

fresh_world; rm -f "$T/plan"/*; echo reboot > "$T/plan/surface"; echo reboot > "$T/plan/pi"; touch "$T/never-back/surface"
out=$(GOODNIGHT_REBOOT=1 gnr run reboot); rc=$?
assert_eq "no-show: rc 1" 1 "$rc"
assert_eq "no-show: stops the chain" "surface" "$(tr '\n' ' ' < "$T/reboot.log" | sed 's/ $//')"
assert_has "no-show: says which host" "$out" "surface did not come back"

fresh_world; rm -f "$T/plan"/*; echo reboot > "$T/plan/pi"; touch "$T/sudo-refused"
out=$(GOODNIGHT_REBOOT=1 gnr run reboot); rc=$?
assert_eq "sudo refused: fails fast, rc 1" 1 "$rc"

fresh_world; rm -f "$T/plan"/*; echo reboot > "$T/plan/pi"
out=$(GOODNIGHT_REBOOT=1 gnr run --dry-run reboot)
assert_eq "dry run: nothing rebooted" "" "$(cat "$T/reboot.log" 2>/dev/null)"

# the driving host reboots last, after the report, and only with every other host settled
fresh_world; echo SWphil > "$T/me"; rm -f "$T/plan"/*; echo reboot > "$T/plan/surface"; echo reboot > "$T/plan/desktop"
out=$(GOODNIGHT_REBOOT=1 gnr run reboot)
assert_eq "self: others first" "surface" "$(cat "$T/reboot.log")"
assert_has "self: reboot issued last" "$(cat "$T/self-reboot.log")" "systemctl reboot"
assert_eq "self: report written first" ok "$(phase_status reboot)"
fresh_world; echo SWphil > "$T/me"; rm -f "$T/plan"/*; echo reboot > "$T/plan/desktop"; echo 30 > "$T/uptime/surface"
out=$(GOODNIGHT_REBOOT=1 SETTLE=120 gnr run reboot)
assert_has "self: waits out a host still booting" "$out" "surface is down or still booting"
[[ ! -s $T/self-reboot.log ]] && echo "PASS: self: not rebooted" || { echo "FAIL: self rebooted over a booting host"; fail=1; }

# surface is a laptop: away from home is not "still booting"
fresh_world; echo SWphil > "$T/me"; rm -f "$T/plan"/*; echo reboot > "$T/plan/desktop"; touch "$T/down/surface"
out=$(GOODNIGHT_REBOOT=1 SETTLE=120 gnr run reboot)
[[ -s $T/self-reboot.log ]] && echo "PASS: self: an absent surface does not block" || { echo "FAIL: self: an absent surface blocked the reboot"; fail=1; }

fresh_world; echo SWphil > "$T/me"; rm -f "$T/plan"/*; echo reboot > "$T/plan/desktop"; touch "$T/down/pi"
out=$(GOODNIGHT_REBOOT=1 SETTLE=120 gnr run reboot)
[[ ! -s $T/self-reboot.log ]] && echo "PASS: self: an unreachable pi still blocks" || { echo "FAIL: self rebooted with pi unreachable"; fail=1; }

exit $fail
