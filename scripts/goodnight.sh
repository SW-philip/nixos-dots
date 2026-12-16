#!/usr/bin/env bash
# goodnight: the nightly fleet batch. Runs on desktop from a user timer (home/goodnight.nix).
#   goodnight run [--dry-run] [phase...]   phases: wake deploy data upkeep reboot audit backups long (default: all)
#   goodnight status                       last report: hosts and phases
#   goodnight hold | release               skip (or stop skipping) tonight's deploy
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
  local plans lines=() would=() waiting=() notes=() h again
  if ! plans=$("$reboot_cmd" plan --json 2>>"$log"); then
    finish reboot fail "the reboot planner itself failed (see log)"
    return 0
  fi
  mapfile -t lines < <(jq -r '.[] | "\(.host): \(.action)" + (if .action == "skip" then " (\(.blocks | join(", ")))"
    elif .action == "fine" then " (up \(.facts.uptime_days)d)"
    else " (\(.reasons | join("; ")))" + (if (.blocks | length) > 0 then " [blocked: \(.blocks | join(", "))]" else "" end) end)' <<<"$plans")
  mapfile -t would < <(jq -r '.[] | select(.action == "reboot") | .host' <<<"$plans")
  mapfile -t waiting < <(jq -r '.[] | select(.action == "wait") | .host' <<<"$plans")

  if [[ ${GOODNIGHT_REBOOT:-0} != 1 || ${GOODNIGHT_DRY} == 1 ]]; then
    finish reboot ok "would reboot: ${would[*]:-none}; blocked tonight: ${waiting[*]:-none} (report only, nothing rebooted)" "${lines[@]}"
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
  finish reboot ok "rebooted: ${rebooted[*]:-none}${waiting[*]:+; blocked tonight: ${waiting[*]}}" "${lines[@]}" "${notes[@]}"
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

run_stage() { # stage
  local stage=$1 lines=() worst=ok h scope sc f unit every key last sd res inv jcmd k v rc t0 dur ran=0 bad=0 jobs=()
  note() { lines+=("$2"); [[ $(rank "$1") -gt $(rank "$worst") ]] && worst=$1; return 0; }
  [[ -r $jobs_state ]] || echo '{}' > "$jobs_state"
  for h in pi retro desktop surface; do
    grep -qx "$h" "$sums/unreachable" 2>/dev/null && continue
    if [[ $stage == long && $h == "$me" && -e $sums/self-reboot ]]; then
      note ok "$h: long jobs wait for a night $h is not rebooting"; continue
    fi
    for scope in system user; do
      # shellcheck disable=SC2016 # $HOME expands on the host that runs it
      if [[ $scope == system ]]; then sc=""; f=/etc/goodnight/jobs.json; else sc="--user"; f='$HOME/.config/goodnight/jobs.json'; fi
      mapfile -t jobs < <(run_on "$h" "cat $f 2>/dev/null" </dev/null | jq -r --arg s "$stage" 'to_entries[]? | select(.value.stage == $s) | "\(.key) \(.value.every)"' 2>/dev/null)
      for unit in "${jobs[@]}"; do
        [[ -n $unit ]] || continue
        every=${unit#* }; unit=${unit%% *}; key="$h/$unit"
        last=$(jq -r --arg k "$key" '.[$k].ok // 0' "$jobs_state")
        sd=$(run_on "$h" "systemctl $sc show -p Result -p ExecMainExitTimestamp --timestamp=unix --value $unit.service" </dev/null 2>/dev/null | paste -sd' ' || true)
        # kept, since systemd forgets it at the next boot
        if [[ $sd =~ ^success\ @([0-9]+) ]] && (( BASH_REMATCH[1] > last )); then
          last=${BASH_REMATCH[1]}
          jq --arg k "$key" --argjson t "$last" '.[$k].ok = $t' "$jobs_state" > "$jobs_state.tmp" && mv "$jobs_state.tmp" "$jobs_state"
        fi
        (( $(date +%s) - last >= $(job_age "$every") )) || continue
        if [[ ${GOODNIGHT_DRY} == 1 ]]; then note ok "$h $unit: due (dry run, not started)"; continue; fi
        t0=$SECONDS; rc=0
        echo "jobs: $h $unit" >> "$log"
        run_on "$h" "systemctl $sc start --wait $unit.service" </dev/null >> "$log" 2>&1 || rc=$?
        dur=$(fmt_secs $((SECONDS - t0))); ran=$((ran + 1))
        if (( rc == 0 )); then
          note ok "$h $unit: ok in $dur"
          jq --arg k "$key" --argjson now "$(date +%s)" '.[$k].ok = $now' "$jobs_state" > "$jobs_state.tmp" && mv "$jobs_state.tmp" "$jobs_state"
        else
          bad=$((bad + 1)); res="" inv=""
          while IFS='=' read -r k v; do
            case $k in Result) res=$v ;; InvocationID) inv=$v ;; esac
          done < <(run_on "$h" "systemctl $sc show -p Result -p InvocationID $unit.service" </dev/null 2>/dev/null || echo Result=unreachable)
          if [[ -n $inv ]]; then jcmd="journalctl ${sc:+$sc }_SYSTEMD_INVOCATION_ID=$inv"; else jcmd="journalctl ${sc:+$sc }-u $unit"; fi
          note warn "$h $unit: FAILED (${res:-exit $rc}) after $dur; $([[ $h == "$me" ]] || echo "ssh $h ")$jcmd"
          # the run's last words, where a unit leaves its hint (home/archive.nix)
          if [[ -n $inv ]]; then
            while IFS= read -r v; do lines+=("  | ${v:0:200}"); done \
              < <(run_on "$h" "$jcmd -n 3 -o cat --no-pager" </dev/null 2>/dev/null)
          fi
        fi
      done
    done
  done
  if (( ${#lines[@]} == 0 )); then finish "$stage" ok "nothing due"
  elif (( bad == 0 )); then finish "$stage" ok "$ran job(s) ran" "${lines[@]}"
  else finish "$stage" "$worst" "$bad of $ran job(s) failed" "${lines[@]}"; fi
}
phase_data() { run_stage data; }
phase_upkeep() { run_stage upkeep; }
phase_long() { run_stage long; }

fmt_secs() { local s=$1; if (( s >= 3600 )); then printf '%dh%02dm' $((s / 3600)) $((s % 3600 / 60)); elif (( s >= 60 )); then printf '%dm%02ds' $((s / 60)) $((s % 60)); else printf '%ds' "$s"; fi; }

# `age_hours` of a YYYYMMDDTHHMM stamp
age_hours() { local d=$1; echo $(( ($(date +%s) - $(date -d "${d:0:4}-${d:4:2}-${d:6:2} ${d:9:2}:${d:11:2}" +%s)) / 3600 )); }

phase_backups() {
  local lines=() worst=ok d name newest hrs
  note() { lines+=("$1: $2"); [[ $(rank "$1") -gt $(rank "$worst") ]] && worst=$1; return 0; }

  # btrbk: judge by the newest snapshot on the backup disk, not the unit (a lock clash leaves
  # the unit failed until its next run although the data is fine).
  for name in home persist; do
    newest=$(run_on desktop "ls -1 /mnt/backup/btrbk/$name 2>/dev/null | sort | tail -n1" 2>/dev/null || true)
    if [[ $newest =~ \.([0-9]{8}T[0-9]{4})$ ]]; then
      hrs=$(age_hours "${BASH_REMATCH[1]}")
      if (( hrs > 48 )); then note fail "btrbk $name: newest backup snapshot is ${hrs}h old"
      elif (( hrs > 30 )); then note warn "btrbk $name: newest backup snapshot is ${hrs}h old"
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

print_status() {
  "$audit_cmd" --report
  [[ -r $report ]] || return 0
  jq -r '(.phases // {}) | to_entries[] | "  [\(.value.status)] \(.key): \(.value.summary)"' "$report"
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
  log=$state/log/$(date +%Y%m%dT%H%M%S).log
  sums=$(mktemp -d)
  trap 'rm -rf "$sums"' EXIT
  : > "$sums/unreachable"
  echo "goodnight $(date) on $me; log: $log"
  [[ ${GOODNIGHT_DRY} == 1 ]] && echo "(dry run: nothing is activated)"

  local ph worst=ok
  for ph in "${phases[@]}"; do
    echo "== $ph"
    "phase_$ph" || finish "$ph" fail "the phase script itself failed"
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
  hold) mkdir -p "$state"; touch "$state/hold"; echo "goodnight: tonight's deploy is on hold" ;;
  release) rm -f "$state/hold"; echo "goodnight: hold released" ;;
  *) echo "usage: goodnight run [--dry-run] [phase...] | status | hold | release" >&2; exit 2 ;;
esac
