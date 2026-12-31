#!/usr/bin/env bash
# goodnight: the nightly fleet batch. Runs on desktop from a user timer (home/goodnight.nix).
#   goodnight run [--dry-run] [phase...]   phases: wake deploy data upkeep reboot audit backups long (default: all)
#   goodnight status                       last run: what went wrong and why, hosts, jobs
#   goodnight now [--json]                 what is running, or how the last run ended
#   goodnight jobs [--json]                every overnight job and its state, from saved data (no ssh)
#   goodnight log [job]                    the newest run log, or a job's journal
#   goodnight retry [job]                  rerun the failed jobs, or the named one whatever its state
#   goodnight hold | release               skip (or stop skipping) tonight's deploy
#   goodnight skip | unskip <job|reboot>   the same for one job or the reboots; a skipped job stays due
# A job is host/unit, or the unit alone when only one host has it.
# Deploy only acts when GOODNIGHT_DEPLOY=1; otherwise it reports what it would do. It deploys the
# newest origin/main, never wip, and never touches a host already at or ahead of main (a host
# rebuilt from unshipped wip work is live work).
#   GOODNIGHT_STATE=dir      state dir (default ~/.local/state/goodnight)
#   GOODNIGHT_REPO=dir       the repo to fetch and take the main checkout from (default ~/nixos)
#   GOODNIGHT_WAKE_WAIT=s    how long to keep retrying an unreachable host (default 300)
#   GOODNIGHT_STREAM_WAIT=s  how long to wait out a live Sunshine stream before skipping (default 10800)
#   GOODNIGHT_NOTIFY=1       one summary notification at the end (critical when a phase failed)
#   GOODNIGHT_REBOOT=1       reboot the hosts the planner says are worth it (else the phase only reports)
#   GOODNIGHT_REBOOT_WAIT=s  how long a rebooted host has to come back before the run stops (default 600)
#   GOODNIGHT_REBOOT_SETTLE=s  pause after a host is back, before the next one goes down (default 120)
set -euo pipefail

state=${GOODNIGHT_STATE:-$HOME/.local/state/goodnight}
report=$state/report.json
jobs_state=$state/jobs.json
current=$state/current.json   # only while a run is going (or after one died)
history=$state/history
skips=$state/skip
fleet_status=${GOODNIGHT_FLEET_STATUS:-$HOME/.cache/fleet-status.json}
repo=${GOODNIGHT_REPO:-$HOME/nixos}
checkout=$state/main
wake_wait=${GOODNIGHT_WAKE_WAIT:-300}
stream_wait=${GOODNIGHT_STREAM_WAIT:-10800}
reboot_wait=${GOODNIGHT_REBOOT_WAIT:-600}
reboot_settle=${GOODNIGHT_REBOOT_SETTLE:-120}
reboot_poll=${GOODNIGHT_REBOOT_POLL:-5}
all_phases=(wake deploy data upkeep reboot audit backups long)

here=$(cd "$(dirname "$0")" && pwd)
FLEET_JSON=${FLEET_JSON:-/etc/fleet.json}
[[ -r $FLEET_JSON ]] || FLEET_JSON=$here/../hosts/inventory.json
fleet_self() { jq -r --arg n "${1,,}" 'to_entries[] | select(.key == $n or (.value.nick | ascii_downcase) == $n) | .key' "$FLEET_JSON" | head -n1; }
nick_of() { jq -r --arg h "$1" '.[$h].nick' "$FLEET_JSON"; }
me=$(fleet_self "$(hostname)")

audit_cmd=${GOODNIGHT_AUDIT:-$(command -v goodnight-audit || echo "$here/goodnight-audit.sh")}
reboot_cmd=${GOODNIGHT_REBOOT_PLAN:-$(command -v goodnight-reboot || echo "$here/goodnight-reboot.sh")}

run_on() { # host cmd — locally if it is this host
  if [[ $1 == "$me" ]]; then bash -c "$2"
  else ssh -o BatchMode=yes -o ConnectTimeout=8 "prepko@$1" "$2"; fi
}
reachable() { run_on "$1" true >/dev/null 2>&1; }

# Each phase leaves $sums/<name>.json = {status: ok|warn|fail|skipped, summary, details[]}.
sums=""
log=/dev/null
rank() { case $1 in fail) echo 3 ;; warn) echo 2 ;; ok) echo 1 ;; *) echo 0 ;; esac; }
finish() { # name status summary [detail...]
  local name=$1 status=$2 summary=$3; shift 3
  jq -n --arg s "$status" --arg m "$summary" '{status: $s, summary: $m, details: $ARGS.positional}' --args "$@" > "$sums/$name.json"
}

# edit a JSON file in place: jset <file> <filter> [jq args...]
jset() {
  local f=$1 filter=$2; shift 2
  [[ -s $f ]] || echo '{}' > "$f"
  jq "$@" "$filter" "$f" > "$f.tmp" && mv "$f.tmp" "$f"
}
# the live state is a convenience: failing to write it must never stop a run
track() { [[ ! -e $current ]] || jset "$current" "$@" || true; }

# 0 when <name> is to be skipped; a real run uses the skip up
take_skip() {
  grep -Fxq -- "$1" "$skips" 2>/dev/null || return 1
  [[ ${GOODNIGHT_DRY:-0} == 1 ]] || drop_skip "$1"
}
drop_skip() { [[ ! -e $skips ]] || { grep -Fxv -- "$1" "$skips" > "$skips.tmp" || true; mv "$skips.tmp" "$skips"; }; }

# git against GitHub with a read-only deploy key that has no passphrase, and no agent: through
# gcr-ssh-agent the GitHub key pops an "unlock key" dialog after every reboot, and goodnight waits
# on it all night. Every GitHub call in here must go through this.
gh_git() {
  SSH_AUTH_SOCK='' GIT_SSH_COMMAND="ssh -F /dev/null -i ${GOODNIGHT_GITHUB_KEY:-$HOME/.ssh/id_goodnight_github} -o IdentitiesOnly=yes -o BatchMode=yes -o ConnectTimeout=20" \
    timeout 120 git -C "$repo" "$@"
}

# One checkout of origin/main to deploy from; never the working tree.
ensure_checkout() {
  # explicit `|| return 1`: callers use this in an `if`, where set -e does not apply
  gh_git fetch -q origin main || return 1
  local target
  target=$(git -C "$repo" rev-parse origin/main) || return 1
  # a deleted state dir leaves the worktree registered, and `worktree add` then refuses forever
  git -C "$repo" worktree prune || return 1
  if [[ -e $checkout/.git ]]; then
    git -C "$checkout" checkout -q --detach "$target" || return 1
  else
    git -C "$repo" worktree add -q --detach "$checkout" "$target" || return 1
  fi
  echo "$target"
}

phase_wake() {
  local down=() h deadline
  for h in pi retro desktop surface; do
    [[ $h == "$me" ]] && continue
    deadline=$((SECONDS + wake_wait))
    until reachable "$h"; do
      if (( SECONDS >= deadline )); then down+=("$h"); break; fi
      sleep 30
    done
  done
  printf '%s\n' "${down[@]}" > "$sums/unreachable"
  if (( ${#down[@]} == 0 )); then
    finish wake ok "every host answered"
  else
    finish wake warn "unreachable after ${wake_wait}s: ${down[*]} (none of these wake over Wi-Fi; they catch up when next seen)" "${down[@]}"
  fi
}

phase_deploy() {
  if [[ -e $state/hold ]]; then
    rm -f "$state/hold"
    finish deploy skipped "held (goodnight hold); the hold is now cleared"
    return 0
  fi
  local target
  if ! target=$(ensure_checkout 2>&1); then
    finish deploy fail "could not fetch origin/main or prepare the checkout" "$target"
    return 0
  fi

  local need=() notes=() h rev
  for h in pi retro desktop surface; do
    if grep -qx "$h" "$sums/unreachable" 2>/dev/null; then notes+=("$h: unreachable, pending"); continue; fi
    rev=$(run_on "$h" 'nixos-version --configuration-revision' 2>/dev/null || true)
    rev=${rev%-dirty}
    if [[ ! $rev =~ ^[0-9a-f]{40}$ ]]; then
      need+=("$h"); notes+=("$h: no revision stamp, will deploy")
    elif ! git -C "$repo" cat-file -e "$rev^{commit}" 2>/dev/null; then
      notes+=("$h: running ${rev:0:8}, not in this repo (unshipped work?), left alone")
    elif [[ $rev == "$target" ]]; then
      notes+=("$h: current")
    elif git -C "$repo" merge-base --is-ancestor "$target" "$rev"; then
      notes+=("$h: ahead of main at ${rev:0:8}, left alone")
    else
      need+=("$h"); notes+=("$h: ${rev:0:8} -> ${target:0:8}")
    fi
  done

  if (( ${#need[@]} == 0 )); then
    finish deploy ok "nothing to deploy (main is ${target:0:8})" "${notes[@]}"
    return 0
  fi
  if [[ ${GOODNIGHT_DRY:-0} == 1 ]]; then
    if "$checkout/scripts/deploy-all.sh" --build-only "${need[@]}" >> "$log" 2>&1; then
      finish deploy ok "dry run: ${need[*]} build cleanly, nothing activated" "${notes[@]}"
    else
      finish deploy fail "dry run: build FAILED for ${need[*]} (see log)" "${notes[@]}"
    fi
    return 0
  fi
  if [[ ${GOODNIGHT_DEPLOY:-0} != 1 ]]; then
    finish deploy skipped "deploy disabled (goodnight.deploy.enable); would deploy: ${need[*]}" "${notes[@]}"
    return 0
  fi

  local deadline=$((SECONDS + stream_wait)) rc
  while :; do
    rc=0
    NONINTERACTIVE=1 "$checkout/scripts/deploy-all.sh" "${need[@]}" >> "$log" 2>&1 || rc=$?
    [[ $rc -eq 4 ]] || break
    if (( SECONDS >= deadline )); then
      finish deploy skipped "postponed: a Sunshine stream stayed live for ${stream_wait}s" "${notes[@]}"
      return 0
    fi
    echo "deploy: stream live, retrying in 10 min" >> "$log"
    sleep 600
  done
  if (( rc == 0 )); then
    finish deploy ok "deployed ${need[*]} to ${target:0:8}" "${notes[@]}"
  else
    finish deploy fail "deploy FAILED (exit $rc); the summary at the end of the log says where it stopped" "${notes[@]}" "$(tail -n 12 "$log")"
  fi
}

# 0 = the host answered with a new boot id within reboot_wait. A sudo refusal exits 1 at once; a
# dropped ssh connection (255) is just the reboot taking the link down.
reboot_and_wait() {
  local h=$1 before after rc=0
  before=$(run_on "$h" 'cat /proc/sys/kernel/random/boot_id' 2>/dev/null) || return 1
  run_on "$h" "${GOODNIGHT_REBOOT_CMD:-sudo -n /run/current-system/sw/bin/systemctl reboot}" >>"$log" 2>&1 || rc=$?
  (( rc == 0 || rc == 255 )) || return 1
  local deadline=$((SECONDS + reboot_wait))
  while (( SECONDS < deadline )); do
    sleep "$reboot_poll"
    after=$(run_on "$h" 'cat /proc/sys/kernel/random/boot_id' 2>/dev/null) || continue
    if [[ -n $after && $after != "$before" ]]; then sleep "$reboot_settle"; return 0; fi
  done
  return 1
}

# Hosts go one at a time, each back and settled before the next goes down: surface and desktop
# hang each other's soft NFS mounts when they are down together. This host goes last, after the
# report is written (see cmd_run), because rebooting it ends the run.
phase_reboot() {
  local plans lines=() would=() waiting=() manual=() notes=() h again byhand
  if ! plans=$("$reboot_cmd" plan --json 2>>"$log"); then
    finish reboot fail "the reboot planner itself failed (see log)"
    return 0
  fi
  mapfile -t lines < <(jq -r '.[] | "\(.host): \(.action)" + (if .action == "skip" then " (\(.blocks | join(", ")))"
    elif .action == "fine" then " (up \(.facts.uptime_days)d)"
    else " (\(.reasons | join("; ")))" + (if (.blocks | length) > 0 then " [blocked: \(.blocks | join(", "))]" else "" end) end)' <<<"$plans")
  mapfile -t would < <(jq -r '.[] | select(.action == "reboot") | .host' <<<"$plans")
  mapfile -t waiting < <(jq -r '.[] | select(.action == "wait") | .host' <<<"$plans")
  mapfile -t manual < <(jq -r '.[] | select(.action == "manual") | .host' <<<"$plans")
  byhand=${manual[*]:+; needs a reboot by hand: ${manual[*]}}

  if [[ ${GOODNIGHT_REBOOT:-0} != 1 || ${GOODNIGHT_DRY} == 1 ]]; then
    finish reboot ok "would reboot: ${would[*]:-none}; blocked tonight: ${waiting[*]:-none}$byhand (report only, nothing rebooted)" "${lines[@]}"
    return 0
  fi

  if take_skip reboot; then
    finish reboot skipped "skipped (goodnight skip reboot); the skip is now cleared" "${lines[@]}"
    return 0
  fi

  local rebooted=()
  for h in "${would[@]}"; do
    if [[ $h == "$me" ]]; then : > "$sums/self-reboot"; continue; fi
    # the plan is minutes old by now: a deploy or a stream may have changed the answer
    again=$("$reboot_cmd" plan --json "$h" 2>>"$log" | jq -r '.[0].action // "unknown"')
    if [[ $again != reboot ]]; then notes+=("$h: not rebooted, now $again"); continue; fi
    if reboot_and_wait "$h"; then rebooted+=("$h"); notes+=("$h: rebooted and back")
    else
      finish reboot fail "$h did not come back within ${reboot_wait}s; no further host rebooted" "${lines[@]}" "${notes[@]}" "$h: rebooted, no answer (or sudo refused; see log)"
      return 0
    fi
  done
  [[ ! -e $sums/self-reboot ]] || notes+=("$me: reboots after the report is written")
  finish reboot ok "rebooted: ${rebooted[*]:-none}${waiting[*]:+; blocked tonight: ${waiting[*]}}$byhand" "${lines[@]}" "${notes[@]}"
}

# Last act of a run. Only reached with the report already on disk, and only when the reboot phase
# did not fail; refuses while another host is still booting (surface's NFS mounts of this host).
# surface is a laptop, so no answer from it means it is away and has nothing to wait for.
reboot_self() {
  [[ -e $sums/self-reboot ]] || return 0
  local h up
  [[ $(rank "$(jq -r .status "$sums/reboot.json")") -lt 3 ]] || return 0
  [[ $("$reboot_cmd" plan --json "$me" 2>>"$log" | jq -r '.[0].action // "unknown"') == reboot ]] \
    || { echo "goodnight: $me no longer worth rebooting, left up"; return 0; }
  for h in $(jq -r 'keys[]' "$FLEET_JSON"); do
    [[ $h == "$me" ]] && continue
    up=$(run_on "$h" 'cut -d. -f1 /proc/uptime' 2>/dev/null || echo "")
    [[ -z $up && $h == surface ]] && continue
    if [[ -z $up ]] || (( up < reboot_settle )); then
      echo "goodnight: $me not rebooted: $h is down or still booting"; return 0
    fi
  done
  echo "goodnight: rebooting $me"
  sudo -n /run/current-system/sw/bin/systemctl reboot || echo "goodnight: reboot refused"
}

phase_audit() {
  local rc=0
  "$audit_cmd" >> "$log" 2>&1 || rc=$?
  case $rc in
    0) finish audit ok "no new failures (details in the report's hosts)" ;;
    1) finish audit fail "new failing findings on at least one host" ;;
    *) finish audit fail "the audit itself broke (exit $rc)" ;;
  esac
}

# The overnight jobs (modules/goodnight-jobs.nix, home/goodnight-jobs.nix), one stage per phase:
# every due job of that stage on every reachable host, one at a time. Due is judged from the
# last success, ours or a hand-started run systemd still remembers, so a missed night catches up.
job_age() { case $1 in day) echo 72000 ;; week) echo 561600 ;; month) echo 2505600 ;; esac; }
job_late() { case $1 in day) echo 172800 ;; week) echo 1209600 ;; month) echo 5184000 ;; esac; }

# Bring jobs.json in line with a host's list. Entries from before `scope` was recorded are only
# dropped on the user pass of a host whose system list was read too ($legacy).
sync_jobs() { # host scope list legacy
  # shellcheck disable=SC2016 # jq variables
  jset "$jobs_state" 'with_entries(select(
      (.key | startswith($h + "/") | not)
      or ((.key | ltrimstr($h + "/")) as $u | $l | has($u))
      or (.value.scope != $sc and (.value.scope != null or ($legacy | not)))))
    | reduce ($l | to_entries[]) as $e (.; .["\($h)/\($e.key)"] |=
        ((. // {}) + {scope: $sc, stage: $e.value.stage, every: $e.value.every} | .seen //= $now))' \
    --arg h "$1" --arg sc "$2" --argjson l "$3" --argjson legacy "$4" --argjson now "$(date +%s)"
}

# A host's own job list for one scope. No file means no jobs; no answer fails, since the list is
# then unknown and nothing may be forgotten.
read_jobs() { # host scope
  local f=/etc/goodnight/jobs.json list
  # shellcheck disable=SC2016 # $HOME expands on the host that runs it
  [[ $2 == system ]] || f='$HOME/.config/goodnight/jobs.json'
  list=$(run_on "$1" "cat $f 2>/dev/null || echo '{}'" </dev/null 2>/dev/null) || return 1
  jq -e 'type == "object"' <<<"$list" >/dev/null 2>&1 || return 1
  echo "$list"
}

# Start one job, wait, record how it went. Uses the caller's note(), lines, ran and bad.
run_job() { # host scope unit stage
  local h=$1 scope=$2 unit=$3 stage=$4 key=$1/$3 sc="" rc=0 t0=$SECONDS secs dur res="" inv="" out jcmd k v
  [[ $scope == system ]] || sc="--user"
  echo "jobs: $h $unit" >> "$log"
  # shellcheck disable=SC2016 # jq variables
  track '.job = {host: $h, unit: $u, started: $now}' --arg h "$h" --arg u "$unit" --argjson now "$(date +%s)"
  out=$(run_on "$h" "systemctl $sc start --wait $unit.service" </dev/null 2>&1) || rc=$?
  [[ -z $out ]] || printf '%s\n' "$out" >> "$log"
  secs=$((SECONDS - t0)); dur=$(fmt_secs "$secs"); ran=$((ran + 1))
  while IFS='=' read -r k v; do
    case $k in Result) res=$v ;; InvocationID) inv=$v ;; esac
  done < <(run_on "$h" "systemctl $sc show -p Result -p InvocationID $unit.service" </dev/null 2>/dev/null || echo Result=unreachable)
  if (( rc == 0 )); then
    res=ok
    note ok "$h $unit: ok in $dur"
  else
    # systemd can call the unit a success although the start failed (ssh dropped, start refused)
    [[ -n $res && $res != success ]] || res="exit $rc"
    bad=$((bad + 1))
    # refused, so there is no run to look up (an InvocationID would be an older run's)
    if [[ $out == *"Failed to start "* ]]; then
      inv=""
      note warn "$h $unit: NOT STARTED: $(grep -m1 -F 'Failed to start ' <<<"$out")"
    else
      if [[ -n $inv ]]; then jcmd="journalctl ${sc:+$sc }_SYSTEMD_INVOCATION_ID=$inv"; else jcmd="journalctl ${sc:+$sc }-u $unit"; fi
      note warn "$h $unit: FAILED ($res) after $dur; $([[ $h == "$me" ]] || echo "ssh $h ")$jcmd"
      # the run's last words, where a unit leaves its hint (home/archive.nix)
      if [[ -n $inv ]]; then
        while IFS= read -r v; do lines+=("  | ${v:0:200}"); done \
          < <(run_on "$h" "$jcmd -n 3 -o cat --no-pager" </dev/null 2>/dev/null)
      fi
    fi
  fi
  # shellcheck disable=SC2016 # jq variables
  jset "$jobs_state" '.[$k] |= (. + {last: $now, result: $r, secs: $s, inv: $i} | if $r == "ok" then .ok = $now else . end)' \
    --arg k "$key" --arg r "$res" --arg i "$inv" --argjson s "$secs" --argjson now "$(date +%s)"
  # shellcheck disable=SC2016 # jq variables
  track '.job = null | .jobs += [{host: $h, unit: $u, stage: $st, result: $r, secs: $s}]' \
    --arg h "$h" --arg u "$unit" --arg st "$stage" --arg r "$res" --argjson s "$secs"
}

run_stage() { # stage
  local stage=$1 lines=() worst=ok h scope sc list legacy wait unit every key last seen sd now ran=0 bad=0 late=0 jobs=()
  note() { lines+=("$2"); [[ $(rank "$1") -gt $(rank "$worst") ]] && worst=$1; return 0; }
  for h in pi retro desktop surface; do
    grep -qx "$h" "$sums/unreachable" 2>/dev/null && continue
    wait=0 legacy=false
    if [[ $stage == long && $h == "$me" && -e $sums/self-reboot ]]; then
      note ok "$h: long jobs wait for a night $h is not rebooting"; wait=1
    fi
    for scope in system user; do
      if [[ $scope == system ]]; then sc=""; else sc="--user"; fi
      list=$(read_jobs "$h" "$scope") || continue
      sync_jobs "$h" "$scope" "$list" "$legacy"
      legacy=true
      mapfile -t jobs < <(jq -r --arg s "$stage" 'to_entries[] | select(.value.stage == $s) | "\(.key) \(.value.every)"' <<<"$list")
      for unit in "${jobs[@]}"; do
        [[ -n $unit ]] || continue
        every=${unit#* }; unit=${unit%% *}; key="$h/$unit"
        read -r last seen < <(jq -r --arg k "$key" '.[$k] | "\(.ok // 0) \(.seen // 0)"' "$jobs_state")
        sd=$(run_on "$h" "systemctl $sc show -p Result -p ExecMainExitTimestamp --timestamp=unix --value $unit.service" </dev/null 2>/dev/null | paste -sd' ' || true)
        # kept, since systemd forgets it at the next boot
        if [[ $sd =~ ^success\ @([0-9]+) ]] && (( BASH_REMATCH[1] > last )); then
          last=${BASH_REMATCH[1]}
          # shellcheck disable=SC2016 # jq variables
          jset "$jobs_state" '.[$k] |= (.ok = $t | if (.last // 0) < $t then .last = $t | .result = "ok" | del(.secs, .inv) else . end)' \
            --arg k "$key" --argjson t "$last"
        fi
        now=$(date +%s)
        if take_skip "$key"; then note ok "$h $unit: skipped (goodnight skip)"; continue; fi
        (( now - last >= $(job_age "$every") )) || continue
        if (( wait )); then
          if (( now - (last > seen ? last : seen) > $(job_late "$every") )); then
            late=$((late + 1))
            note warn "$h $unit: overdue, $( ((last)) && echo "last succeeded $(date -d "@$last" +%F)" || echo "never succeeded")"
          fi
          continue
        fi
        if [[ ${GOODNIGHT_DRY} == 1 ]]; then note ok "$h $unit: due (dry run, not started)"; continue; fi
        run_job "$h" "$scope" "$unit" "$stage"
      done
    done
  done
  if (( ${#lines[@]} == 0 )); then finish "$stage" ok "nothing due"
  elif (( bad == 0 )); then finish "$stage" "$worst" "$ran job(s) ran$( ((late)) && echo ", $late overdue")" "${lines[@]}"
  else finish "$stage" "$worst" "$bad of $ran job(s) failed" "${lines[@]}"; fi
}
phase_data() { run_stage data; }
phase_upkeep() { run_stage upkeep; }
phase_long() { run_stage long; }

fmt_secs() { local s=$1; if (( s >= 3600 )); then printf '%dh%02dm' $((s / 3600)) $((s % 3600 / 60)); elif (( s >= 60 )); then printf '%dm%02ds' $((s / 60)) $((s % 60)); else printf '%ds' "$s"; fi; }

# `age_hours` of a YYYYMMDDTHHMM stamp
age_hours() { local d=$1; echo $(( ($(date +%s) - $(date -d "${d:0:4}-${d:4:2}-${d:6:2} ${d:9:2}:${d:11:2}" +%s)) / 3600 )); }

phase_backups() {
  local lines=() worst=ok d name newest hrs warn_h fail_h
  note() { lines+=("$1: $2"); [[ $(rank "$1") -gt $(rank "$worst") ]] && worst=$1; return 0; }

  # btrbk: judge by the newest snapshot on the backup disk, not the unit (a lock clash leaves
  # the unit failed until its next run although the data is fine).
  # The surface's are fetched when it is awake (modules/surface-backup-pull.nix), and it travels.
  for name in home persist surface-home surface-persist; do
    case $name in surface-*) warn_h=96 fail_h=336 ;; *) warn_h=30 fail_h=48 ;; esac
    newest=$(run_on desktop "ls -1 /mnt/backup/btrbk/$name 2>/dev/null | sort | tail -n1" 2>/dev/null || true)
    if [[ $newest =~ \.([0-9]{8}T[0-9]{4})$ ]]; then
      hrs=$(age_hours "${BASH_REMATCH[1]}")
      if (( hrs > fail_h )); then note fail "btrbk $name: newest backup snapshot is ${hrs}h old"
      elif (( hrs > warn_h )); then note warn "btrbk $name: newest backup snapshot is ${hrs}h old"
      else note ok "btrbk $name: newest backup snapshot ${hrs}h old"; fi
    else
      note fail "btrbk $name: no backup snapshots found (is /mnt/backup mounted?)"
    fi
  done

  # The pi mirror is the failsafe if GitHub is unreachable; main must match.
  local gh pi
  gh=$(gh_git ls-remote origin refs/heads/main 2>/dev/null | cut -f1)
  pi=$(GIT_SSH_COMMAND="ssh -o BatchMode=yes -o ConnectTimeout=20" timeout 60 git -C "$repo" ls-remote pi refs/heads/main 2>/dev/null | cut -f1)
  if [[ -z $gh && -z $pi ]]; then note warn "mirror: could not read either remote"
  elif [[ -z $gh || -z $pi ]]; then note warn "mirror: could not read ${gh:+pi}${pi:+GitHub}"
  elif [[ $gh == "$pi" ]]; then note ok "mirror: pi main == GitHub main (${gh:0:8})"
  else note warn "mirror: pi main ${pi:0:8} differs from GitHub main ${gh:0:8}"; fi

  # Key bundles need a passphrase to open, so an unattended check can only prove they exist and are fresh.
  local h nick mt age
  for h in ${GOODNIGHT_ESCROW_HOSTS:-desktop surface}; do
    nick=$(nick_of "$h")
    mt=$(ssh -o BatchMode=yes -o ConnectTimeout=8 prepko@pi "f=\$(ls -1t key-escrow/$nick-*.tar.age 2>/dev/null | head -n1); [ -n \"\$f\" ] && stat -c %Y \"\$f\"" 2>/dev/null || true)
    if [[ -z $mt ]]; then note fail "key-escrow $h: no bundle on the pi (run scripts/key-escrow.sh on $h)"
    else
      age=$(( ($(date +%s) - mt) / 86400 ))
      if (( age > 90 )); then note warn "key-escrow $h: newest bundle is ${age}d old"
      else note ok "key-escrow $h: newest bundle ${age}d old"; fi
    fi
  done

  local count_bad
  count_bad=$(printf '%s\n' "${lines[@]}" | grep -cv '^ok:' || true)
  finish backups "$worst" "$count_bad of ${#lines[@]} backup checks need attention" "${lines[@]}"
}

# The last night at a glance, problems first with their reasons. Saved data only, no ssh.
print_status() {
  [[ ! -e $current ]] || cmd_now | head -n 2
  jq -e .phases "$report" >/dev/null 2>&1 || { echo "goodnight: no report yet"; return 0; }
  local last=null f next='' found='{}' h ts fleet='{}' none='{}'
  while IFS= read -r f; do
    [[ $(jq -r .dry "$f") == false ]] || continue
    last=$(cat "$f"); break
  done < <(find "$history" -name '*.json' 2>/dev/null | sort -r)
  next=$(systemctl --user show goodnight.timer -p NextElapseUSecRealtime --value 2>/dev/null || true)
  next=$(date -d "${next:-none}" '+%a %H:%M' 2>/dev/null || true)
  # the report only counts the findings that stay open; the audit files have their text
  while read -r h ts; do
    f=$state/audits/$h/$ts.json
    [[ ! -r $f ]] || found=$(jq -c --arg h "$h" --slurpfile a "$f" '.[$h] = [$a[0].findings[] | select(.level == "warn" or .level == "fail")]' <<<"$found")
  done < <(jq -r '.hosts // {} | to_entries[] | select(.value.ts) | "\(.key) \(.value.ts)"' "$report")
  fleet=$(jq -c . "$fleet_status" 2>/dev/null) || fleet=$none
  # shellcheck disable=SC2016 # jq variables
  jq -r --argjson last "$last" --arg next "$next" --argjson found "$found" --argjson fleet "${fleet:-$none}" \
    --argjson jobs "$(jobs_view)" --argjson order "$(jq -nc '$ARGS.positional' --args "${all_phases[@]}")" '
    def dur: if . >= 3600 then "\(. / 3600 | floor)h\(. % 3600 / 60 | floor | tostring | if length < 2 then "0" + . else . end)m"
      elif . >= 60 then "\(. / 60 | floor)m" else "\(.)s" end;
    def day: strflocaltime("%a %b %d %H:%M");
    def stamp: if . == null then "never" else (strptime("%Y%m%dT%H%M%S") | strftime("%a %b %d %H:%M")) end;
    def pad($n): . + " " * ([$n - length, 0] | max);
    def isjobs: IN("data", "upkeep", "long");
    . as $r
    | [$order[] as $n | $r.phases[$n] | select(.) | . + {name: $n,
        # a partial run leaves the other phases as they were
        old: (if $last and .ts and .ts < $last.started then " (from \(.ts | day))" else "" end)}] as $ph
    | [$ph[] | select(.status != "ok")] as $bad
    | (if $last then "last run: \($last.started | day)" + (if $last.ended then " to \($last.ended | strflocaltime("%H:%M")) (\($last.ended - $last.started | dur))"
          else ", interrupted during \($last.at.phase // "startup")" end) else "last run: unknown" end)
        + (if $next != "" then ", next \($next)" else "" end),
      (if $bad == [] then "\nevery phase ok" else "\nneeds a look" end),
      ($bad[] | . as $p
        | "  [\(.status)] \(.name): \(.summary)"
          + (if (.name | isjobs) and (.summary | test("failed$")) and ([$jobs[] | select(.stage == $p.name and .state == "failed")] == [])
             then ", all fine since" else "" end) + .old,
          # wake repeats its summary, and failed jobs have their own list below
          (if .name == "wake" or (.name | isjobs) then empty else .details[]?
            | select(test("^ok: |: current$|: fine|: skip") | not) | split("\n")[] | "         \(.)" end)),
      ([$ph[] | select(.status == "ok") | "\(.name)\(if .secs then " " + (.secs | dur) else "" end)\(.old)"]
        | if . == [] then empty else "  [ok] " + join(", ") end),
      "\nhosts",
      ($r.hosts // {} | to_entries[] | .key as $h | .value as $v
        | "  " + ($h | pad(9)) + (if $v.status == "unreachable" then
              "unreachable at the audit, last audited \($v.last_ok | stamp)"
              + ([$fleet.hosts[]? | select(.host == $h and .up and $fleet.generated_at > $r.generated_at)]
                 | if . == [] then "" else "; up again as of \($fleet.generated_at | strflocaltime("%H:%M"))" end)
            else ($v.grade | sub(" — .*"; "")) + (if $v.resolved > 0 then ", \($v.resolved) resolved" else "" end)
              + (if $v.unchecked > 0 then ", \($v.unchecked) unchecked" else "" end) end),
          ($r.phases.reboot.details[]? | select(startswith("\($h): manual"))
            | "           ~ needs a reboot by hand" + ltrimstr("\($h): manual")),
          ($found[$h][]? | . as $f | "           " + (if .level == "fail" then "✗ " else "~ " end)
            + (if any($v.new[]?; .section == $f.section and .text == $f.text) then "NEW " else "" end) + "\(.section): \(.text)")),
      ([$jobs[] | select(.state == "ok")] | length) as $ok
      | "\njobs: \($ok) of \($jobs | length) ok",
      ($jobs[] | select(.state | IN("failed", "overdue", "never")) | . as $j
        | "  \(.state)  \(.host)/\(.unit): "
          + (if .state == "failed" then "\(.result) \(.last | day)" + (if .secs then " after \(.secs | dur)" else "" end) + ", " else "" end)
          + (if .ok then "last ok \(.ok | day)" else "never succeeded" end)
          + (if .state == "failed" then "  (goodnight log \(.host)/\(.unit))" else "" end),
          # its last words, unless it was retried after the report
          ($r.phases[$j.stage // ""] | select($j.state == "failed" and . != null and (.ts // 0) >= $j.last)
            | reduce .details[]? as $l ({on: false, out: []};
                if $l | startswith("  | ") then (if .on then .out += [$l] else . end)
                else .on = ($l | startswith("\($j.host) \($j.unit): ")) end)
            | .out[] | "        \(.)")),
      ([$jobs[] | select(.state == "due") | "\(.host)/\(.unit)"] | if . == [] then empty else "  due next run: " + join(", ") end)
    ' "$report"
  [[ ! -e $state/hold ]] || echo "tonight's deploy is on hold"
  [[ ! -s $skips ]] || echo "skipping next run: $(paste -sd' ' "$skips")"
}

# Move current.json into history: file_run <ended|null> <interrupted>
file_run() {
  [[ -e $current ]] || return 0
  mkdir -p "$history"
  local name
  name=$(date -d "@$(jq -r .started "$current")" +%Y%m%dT%H%M%S) || { rm -f "$current"; return 0; }
  jq --argjson e "$1" --argjson i "$2" '{started, ended: $e, dry, interrupted: $i, requested: .phases, phases: .done, jobs}
    + (if $i then {at: {phase: .phase.name, job: .job}} else {} end)' "$current" > "$history/$name.tmp"
  mv "$history/$name.tmp" "$history/$name.json"
  rm -f "$current"
  find "$history" -name '*.json' | sort | head -n -60 | xargs -r rm --
}
# Only with the lock held: whatever current.json is there belongs to a run that died.
bury_dead_run() { file_run null true || rm -f "$current"; }

# boot id as well as pid: after a reboot the pid can be anyone's
run_is_live() {
  [[ -e $current ]] && [[ $(jq -r .boot_id "$current") == "$(cat /proc/sys/kernel/random/boot_id)" ]] \
    && kill -0 "$(jq -r .pid "$current")" 2>/dev/null
}

cmd_now() {
  local live=false cur=null last=null f held=false now
  now=$(date +%s)
  run_is_live && live=true
  [[ ! -e $current ]] || cur=$(cat "$current")
  while IFS= read -r f; do
    [[ $(jq -r .dry "$f") == false ]] || continue
    last=$(cat "$f"); break
  done < <(find "$history" -name '*.json' 2>/dev/null | sort -r)
  [[ ! -e $state/hold ]] || held=true
  if [[ ${1:-} == --json ]]; then
    jq -n --argjson live "$live" --argjson c "$cur" --argjson l "$last" --argjson h "$held" --arg s "$(cat "$skips" 2>/dev/null)" \
      '{running: $live, interrupted: ($c != null and ($live | not)), current: $c, last: $l, hold: $h, skip: ($s | split("\n") | map(select(. != "")))}'
    return 0
  fi
  if [[ $live == true ]]; then
    local ph pt job jt st
    IFS=$'\t' read -r ph pt st job jt < <(jq -r '[.phase.name // "starting", .phase.started // .started, .started,
      (if .job then "\(.job.host)/\(.job.unit)" else "-" end), .job.started // 0] | @tsv' "$current")
    echo "running: $ph for $(fmt_secs $((now - pt))) (run started $(date -d "@$st" +%H:%M))"
    [[ $job == - ]] || echo "  $job for $(fmt_secs $((now - jt)))"
  elif [[ $cur != null ]]; then
    jq -r '"interrupted during \(.phase.name // "startup")" + (if .job then " (\(.job.host)/\(.job.unit))" else "" end)
      + ", run started \(.started | strflocaltime("%a %H:%M"))"' <<<"$cur"
  elif [[ $last != null ]]; then
    jq -r 'if .interrupted then "last run was interrupted during \(.at.phase // "startup")"
      else "last run finished \(.ended | strflocaltime("%a %H:%M"))" end,
      (.phases | to_entries[] | select(.value.status != "ok") | "  [\(.value.status)] \(.key): \(.value.summary)")' <<<"$last"
  else
    echo "no run recorded yet"
  fi
  [[ $held == false ]] || echo "tonight's deploy is on hold"
  [[ ! -s $skips ]] || echo "skipping next run: $(paste -sd' ' "$skips")"
}

jobs_view() {
  local s='{}'
  [[ ! -s $jobs_state ]] || s=$(cat "$jobs_state")
  # shellcheck disable=SC2016 # jq variables
  jq --argjson now "$(date +%s)" --arg skip "$(cat "$skips" 2>/dev/null)" '
    {day: [72000, 172800], week: [561600, 1209600], month: [2505600, 5184000]} as $t
    | ($skip | split("\n")) as $sk
    | [to_entries[] | .key as $k | .value as $v | $t[$v.every // ""] as $a
      | {host: ($k | split("/")[0]), unit: ($k | sub("^[^/]*/"; ""))} + $v
      + {skip: ($sk | index($k) != null),
         state: (if $v.result != null and $v.result != "ok" then "failed"
           elif $v.ok == null then "never"
           elif $a == null then "ok" # recorded before intervals were; the next run fills it in
           elif $now - ([$v.ok, $v.seen // 0] | max) > $a[1] then "overdue"
           elif $now - $v.ok >= $a[0] then "due" else "ok" end)}]' <<<"$s"
}

cmd_jobs() {
  if [[ ${1:-} == --json ]]; then jobs_view; return 0; fi
  { printf 'STATE\tJOB\tSTAGE\tEVERY\tLAST OK\tTOOK\n'
    jobs_view | jq -r '.[] | [.state + (if .skip then " (skip)" else "" end), "\(.host)/\(.unit)", .stage // "-", .every // "-",
      (if .ok then (.ok | strflocaltime("%b %d %H:%M")) else "-" end), (.secs // "-")] | @tsv' \
      | while IFS=$'\t' read -r a b c d e f; do
          [[ $f == - ]] || f=$(fmt_secs "$f")
          printf '%s\t%s\t%s\t%s\t%s\t%s\n' "$a" "$b" "$c" "$d" "$e" "$f"
        done
  } | column -t -s $'\t'
}

# host/unit for a full or bare job name; exits 2 when it is unknown or ambiguous
job_key() {
  local found=()
  [[ ! -s $jobs_state ]] || mapfile -t found < <(jq -r --arg n "$1" 'keys[] | select(. == $n or (sub("^[^/]*/"; "") == $n))' "$jobs_state")
  case ${#found[@]} in
    1) echo "${found[0]}" ;;
    0) echo "goodnight: no job called $1 (see goodnight jobs)" >&2; exit 2 ;;
    *) echo "goodnight: $1 runs on several hosts, pick one: ${found[*]}" >&2; exit 2 ;;
  esac
}

cmd_log() {
  local key h unit scope inv sc=""
  if [[ -z ${1:-} ]]; then
    local newest
    newest=$(find "$state/log" -name '*.log' 2>/dev/null | sort | tail -n 1)
    [[ -n $newest ]] || { echo "goodnight: no log yet"; return 0; }
    echo "# $newest"; cat "$newest"; return 0
  fi
  key=$(job_key "$1") || exit 2
  h=${key%%/*} unit=${key#*/}
  IFS=$'\t' read -r scope inv < <(jq -r --arg k "$key" '.[$k] | [.scope // "system", .inv // ""] | @tsv' "$jobs_state")
  [[ $scope == system ]] || sc="--user "
  if [[ -n $inv ]]; then run_on "$h" "journalctl ${sc}_SYSTEMD_INVOCATION_ID=$inv --no-pager" </dev/null
  else run_on "$h" "journalctl ${sc}-u $unit -n 100 --no-pager" </dev/null; fi
}

cmd_retry() {
  local keys=() key h scope stage list legacy lines=() ran=0 bad=0 named=""
  note() { lines+=("$2"); }
  if [[ -n ${1:-} ]]; then named=$(job_key "$1") || exit 2; fi
  mkdir -p "$state/log"
  exec 9>"$state/lock"
  flock -n 9 || { echo "goodnight: a run is going on, try again after it"; exit 1; }
  bury_dead_run
  if [[ -n $named ]]; then keys=("$named")
  else mapfile -t keys < <(jobs_view | jq -r '.[] | select(.state == "failed") | "\(.host)/\(.unit)"'); fi
  (( ${#keys[@]} )) || { echo "goodnight: nothing to retry"; return 0; }
  log=$state/log/$(date +%Y%m%dT%H%M%S).log
  for key in "${keys[@]}"; do
    h=${key%%/*}
    if ! reachable "$h"; then echo "$key: $h is unreachable, left as it was"; bad=$((bad + 1)); continue; fi
    # the record may outlive the job
    legacy=false
    for scope in system user; do
      list=$(read_jobs "$h" "$scope") || continue
      sync_jobs "$h" "$scope" "$list" "$legacy"; legacy=true
    done
    if ! jq -e --arg k "$key" 'has($k)' "$jobs_state" >/dev/null; then
      echo "$key: no longer one of $h's jobs, record dropped"; continue
    fi
    IFS=$'\t' read -r scope stage < <(jq -r --arg k "$key" '.[$k] | [.scope // "system", .stage // "-"] | @tsv' "$jobs_state")
    echo "$key: running"
    lines=()
    run_job "$h" "$scope" "${key#*/}" "$stage"
    printf '%s\n' "${lines[@]}"
  done
  (( bad == 0 ))
}

cmd_skip() { # skip|unskip name
  local key=$2
  [[ $key == reboot ]] || key=$(job_key "$2") || exit 2
  mkdir -p "$state"
  drop_skip "$key"
  if [[ $1 == skip ]]; then echo "$key" >> "$skips"; echo "goodnight: $key is skipped next run"
  else echo "goodnight: $key runs as usual"; fi
}

cmd_run() {
  GOODNIGHT_DRY=0
  local phases=() a
  for a in "$@"; do
    case $a in
      --dry-run) GOODNIGHT_DRY=1 ;;
      wake|deploy|data|upkeep|reboot|audit|backups|long) phases+=("$a") ;;
      *) echo "goodnight: unknown argument: $a" >&2; exit 2 ;;
    esac
  done
  export GOODNIGHT_DRY
  [[ ${#phases[@]} -gt 0 ]] || phases=("${all_phases[@]}")

  mkdir -p "$state/log"
  exec 9>"$state/lock"
  flock -n 9 || { echo "goodnight: already running"; exit 0; }
  bury_dead_run
  local started ph_t0
  started=$(date +%s)
  log=$state/log/$(date -d "@$started" +%Y%m%dT%H%M%S).log
  sums=$(mktemp -d)
  trap 'rm -rf "$sums"' EXIT
  : > "$sums/unreachable"
  echo "goodnight $(date) on $me; log: $log"
  [[ ${GOODNIGHT_DRY} == 1 ]] && echo "(dry run: nothing is activated)"
  jq -n --argjson pid $$ --arg b "$(cat /proc/sys/kernel/random/boot_id)" --argjson t "$started" --argjson dry "$GOODNIGHT_DRY" \
    '{pid: $pid, boot_id: $b, started: $t, dry: ($dry == 1), phases: $ARGS.positional, phase: null, job: null, done: {}, jobs: []}' \
    --args "${phases[@]}" > "$current.tmp" && mv "$current.tmp" "$current" || true

  local ph worst=ok
  for ph in "${phases[@]}"; do
    echo "== $ph"
    ph_t0=$(date +%s)
    # shellcheck disable=SC2016 # jq variables
    track '.phase = {name: $n, started: $t}' --arg n "$ph" --argjson t "$ph_t0"
    "phase_$ph" || finish "$ph" fail "the phase script itself failed"
    # shellcheck disable=SC2016 # jq variables
    jset "$sums/$ph.json" '.secs = $s' --argjson s $(( $(date +%s) - ph_t0 ))
    # shellcheck disable=SC2016 # jq variables
    track '.done[$n] = $v[0] | .job = null' --arg n "$ph" --slurpfile v "$sums/$ph.json"
    jq -r '"  [\(.status)] \(.summary)", (.details[]? | "      " + .)' "$sums/$ph.json"
    [[ $(rank "$(jq -r .status "$sums/$ph.json")") -gt $(rank "$worst") ]] && worst=$(jq -r .status "$sums/$ph.json")
  done

  # merge into the report the audit keeps; phases not run tonight keep their last result
  local base='{}'
  jq -e . "$report" >/dev/null 2>&1 && base=$(cat "$report")
  local ph_json='{}' f
  for f in "$sums"/*.json; do
    [[ -e $f ]] || continue
    ph_json=$(jq -c --arg n "$(basename "$f" .json)" --slurpfile v "$f" --argjson now "$(date +%s)" '.[$n] = ($v[0] + {ts: $now})' <<<"$ph_json")
  done
  # phases that no longer exist (housekeeping) drop out
  jq -n --argjson base "$base" --argjson ph "$ph_json" --args '$base + {phases: (($base.phases // {} | with_entries(select(.key | IN($ARGS.positional[])))) + $ph)}' "${all_phases[@]}" > "$report.tmp"
  mv "$report.tmp" "$report"
  file_run "$(date +%s)" false || true

  find "$state/log" -name '*.log' | sort | head -n -30 | xargs -r rm --
  if [[ ${GOODNIGHT_NOTIFY:-} == 1 ]] && command -v notify-send >/dev/null; then
    local urgency=low title="goodnight: all ok" body
    case $worst in fail) urgency=critical title="goodnight: a phase failed" ;; warn) urgency=normal title="goodnight: needs a look" ;; esac
    body=$(for ph in "${phases[@]}"; do jq -r --arg n "$ph" '"\(.status)  \($n): \(.summary)"' "$sums/$ph.json"; done)
    notify-send -a goodnight -u "$urgency" "$title" "$body" || true
  fi
  reboot_self
  [[ $worst != fail ]]
}

case ${1:-} in
  run) shift; cmd_run "$@" ;;
  status) print_status ;;
  now) cmd_now "${2:-}" ;;
  jobs) cmd_jobs "${2:-}" ;;
  log) cmd_log "${2:-}" ;;
  retry) cmd_retry "${2:-}" ;;
  skip|unskip) [[ -n ${2:-} ]] || { echo "usage: goodnight $1 <job|reboot>" >&2; exit 2; }; cmd_skip "$1" "$2" ;;
  hold) mkdir -p "$state"; touch "$state/hold"; echo "goodnight: tonight's deploy is on hold" ;;
  release) rm -f "$state/hold"; echo "goodnight: hold released" ;;
  *) echo "usage: goodnight run [--dry-run] [phase...] | status | now | jobs | log [job] | retry [job] | skip <job|reboot> | unskip <job|reboot> | hold | release" >&2; exit 2 ;;
esac
