#!/usr/bin/env bash
# lock-sync: surface drives desktop's hyprlock (lock and unlock) while both sit behind the same
# gateway; desktop never sends. `watch` runs on surface and forwards lock edges to desktop over
# ssh; `recv <lock|unlock|gw>` is what desktop runs. Tailscale reachability is only the control
# channel, never the test for "same network" — that is the default gateway (IP + MAC) matching on
# both ends. Everything worth knowing goes to the journal: `journalctl -t lock-sync`.
set -euo pipefail

SELF=${LOCK_SYNC_SELF:-$(uname -n)}
PEER=${LOCK_SYNC_PEER:-desktop}
KEY=${LOCK_SYNC_KEY:-$HOME/.ssh/id_locksync}
RUN=${XDG_RUNTIME_DIR:-/run/user/$UID}
# pid of the hyprlock that a synced lock started; only that lock may be synced-unlocked
OWNER=$RUN/lock-sync.owner
# -F /dev/null: the fleet ssh config would also offer id_fleet, an unrestricted shell key.
# timeout: ConnectTimeout only bounds the connect, not a peer that accepts and then stalls.
SSH=(timeout 8 ssh -n -F /dev/null -i "$KEY" -o IdentitiesOnly=yes -o IdentityAgent=none
     -o BatchMode=yes -o StrictHostKeyChecking=yes -o ConnectTimeout=3)
# The waiting idle steps each poll every 15 s: they share one connection. Not for push: the watch
# unit's sandbox can't create the socket. ServerAlive drops a connection that died in suspend.
POLL_SSH=("${SSH[@]}" -o ControlMaster=auto -o ControlPersist=40 -o "ControlPath=$RUN/lock-sync-%C"
          -o ServerAliveInterval=5 -o ServerAliveCountMax=2)

log() { logger -t lock-sync -- "$*"; }

# gateway IP and MAC: two hosts agree on both only when they're on the same LAN
gw_id() {
  local gw mac
  gw=$(ip -4 route show default 2>/dev/null | awk '{print $3; exit}')
  [[ -n $gw ]] || return 1
  mac=$(ip neigh show "$gw" 2>/dev/null | awk '/lladdr/ {print $5; exit}')
  [[ -n $mac ]] || return 1
  echo "$gw $mac"
}

hyprlock_pid() { pidof -s hyprlock gtklock 2>/dev/null || true; }
is_locked()    { [[ -n $(hyprlock_pid) ]]; }

# desktop's hypridle flips this marker (`mark idle <secs>|active`); a locked desktop counts as idle.
# Its mtime is backdated to the last input, so `idle` can say how long desktop has been idle.
IDLE_MARK=$RUN/lock-sync.idle
peer_state() {
  if is_locked || [[ -e $IDLE_MARK ]]; then echo idle; else echo active; fi
}
idle_secs() {
  local since
  since=$(stat -c %Y "$IDLE_MARK" 2>/dev/null) || { echo 0; return; }
  echo $(( $(date +%s) - since ))
}

recv() {
  local sid pid
  case ${1:-} in
    lock)
      if is_locked; then log "recv lock: already locked, not taking ownership"; return 0; fi
      # `if`, not `[[ ]] && echo`: a failed test on the manager/tty sessions would trip pipefail
      sid=$(loginctl list-sessions --no-legend | awk -v u="$USER" '$3 == u {print $1}' | while read -r s; do
              if [[ $(loginctl show-session "$s" -p Type --value) == wayland ]]; then echo "$s"; fi
            done | head -n1)
      if [[ -z $sid ]]; then log "recv lock: no wayland session for $USER"; return 1; fi
      loginctl lock-session "$sid"
      for _ in 1 2 3 4 5 6; do
        pid=$(hyprlock_pid); [[ -n $pid ]] && break; sleep 0.5
      done
      if [[ -n $pid ]]; then echo "$pid" > "$OWNER"; log "recv lock: locked (hyprlock $pid)"
      else log "recv lock: asked session $sid to lock but no hyprlock appeared"; return 1; fi ;;
    unlock)
      pid=$(hyprlock_pid)
      if [[ -z $pid ]]; then rm -f "$OWNER"; log "recv unlock: not locked"; return 0; fi
      # a lock the user made here (or one that relocked since) has a different pid
      if [[ ! -r $OWNER || $(cat "$OWNER") != "$pid" ]]; then
        log "recv unlock: refused, hyprlock $pid wasn't started by a synced lock"; return 1
      fi
      rm -f "$OWNER"
      kill -USR1 "$pid"
      log "recv unlock: unlocked (hyprlock $pid)" ;;
    gw) gw_id ;;
    idle) echo "$(gw_id) $(peer_state) $(idle_secs) $(is_locked && echo locked || echo unlocked)" ;;
    *) echo "usage: lock-sync recv lock|unlock|gw|idle" >&2; return 2 ;;
  esac
}

push() {
  local mine theirs
  if [[ ! -r $KEY ]]; then log "push $1: no key at $KEY"; return 0; fi
  mine=$(gw_id) || { log "push $1: no gateway on this network, not syncing"; return 0; }
  theirs=$("${SSH[@]}" "$PEER" gw 2>/dev/null) || { log "push $1: desktop unreachable or refused gw"; return 0; }
  if [[ $mine != "$theirs" ]]; then log "push $1: different network (here '$mine', desktop '$theirs'), not syncing"; return 0; fi
  if "${SSH[@]}" "$PEER" "$1" >/dev/null 2>&1; then log "push $1: synced"
  else log "push $1: desktop failed (see its journal: journalctl -t lock-sync)"; fi
}

# surface's idle-lock listener: hold the lock while desktop is being used, so working there
# doesn't lock surface (and, via watch, desktop). Any doubt (no key, other network, desktop
# unreachable) locks as before. hypridle's on-resume runs `cancel-defer`.
DEFER_PID=$RUN/lock-sync.defer
# desktop's `idle` reply: gateway IP, MAC, active|idle, seconds idle, locked|unlocked
peer_report() {
  local mine theirs gw mac rest
  [[ -r $KEY ]] || return 1
  mine=$(gw_id) || return 1
  theirs=$("${POLL_SSH[@]}" "$PEER" idle 2>/dev/null) || return 1
  read -r gw mac rest <<< "$theirs"
  [[ "$gw $mac" == "$mine" ]] || return 1
  echo "$rest"
}
peer_active() {
  local report state
  report=$(peer_report) || return 1
  read -r state _ <<< "$report"
  [[ $state == active ]]
}

# The desktop's pointer has crossed over on niri-bridge: Pinnacle's tablet.lua keeps this flag
# (never while the Surface is a handheld tablet) and drops it 30 s after the bridge goes.
# While it's up, surface's idle steps wait for desktop to have slept as far first.
FOLLOW=$RUN/bridge-follow
following() { [[ -e $FOLLOW ]] && systemctl --user -q is-active niri-bridge; }

# desktop still awake by one step's measure: idle under $1 seconds or, with $2=locked, not locked
# yet. Any doubt counts as asleep, so surface's own timer wins.
peer_awake() {
  local report state secs locked
  report=$(peer_report) || return 1
  read -r state secs locked <<< "$report"
  [[ $state == active ]] && return 0
  [[ $secs =~ ^[0-9]+$ ]] || return 1 # a desktop on the old script says only idle|active
  (( secs < $1 )) && return 0
  [[ ${2:-} == locked && $locked != locked ]]
}

claim() {
  local old
  old=$(cat "$1" 2>/dev/null || true)
  if [[ -n $old && $old != "$$" ]]; then kill "$old" 2>/dev/null || true; fi
  echo $$ > "$1"
}
cancel() {
  if [[ -r $1 ]]; then kill "$(cat "$1")" 2>/dev/null || true; rm -f "$1"; fi
}

defer_lock() {
  # Called off is success: hypridle.nix runs `defer-lock || <lock>`, so dying of cancel's TERM
  # would lock the screen at the very moment someone came back to it.
  trap 'exit 0' TERM
  claim "$DEFER_PID"
  following && log "defer-lock: desktop's pointer was here, locking after desktop does"
  while ! is_locked; do
    if following; then peer_awake 0 locked || break
    else peer_active || break; fi
    sleep 15 & wait $! # in the background, or bash holds the TERM until it ends
  done
  rm -f "$DEFER_PID"
  is_locked || ${LOCK_SYNC_LOCK_CMD:-hyprlock}
}

# hold <name> <secs> [locked] -- <cmd...>: a hypridle step on surface. Runs cmd now, unless the
# desktop's pointer has crossed over: then only once desktop has been idle <secs> (and locked).
# hypridle's on-resume runs `cancel <name>`.
hold() {
  local name=$1 secs=$2 need=""
  shift 2
  if [[ ${1:-} == locked ]]; then need=locked; shift; fi
  [[ ${1:-} == -- ]] && shift
  claim "$RUN/lock-sync.hold-$name"
  following && log "hold $name: desktop's pointer was here, waiting for desktop"
  while following && peer_awake "$secs" "$need"; do sleep 15; done
  rm -f "$RUN/lock-sync.hold-$name"
  exec "$@"
}

# is_locked for the once-a-second loop: no forks, and no function call per process, which is
# most of the cost. comm is cut at 15 characters, and gtklock runs as its wrapped name.
find_locker() {
  local d comm
  for d in /proc/[0-9]*; do
    comm=""
    read -r comm < "$d/comm" || continue
    case $comm in hyprlock|.hyprlock-wrapp|gtklock|.gtklock-wrappe) return 0 ;; esac
  done 2>/dev/null
  return 1
}

watch_loop() {
  local prev=unlock cur last="" tick
  # a pipe nobody writes to: `read -t` on it is a sleep that doesn't fork
  exec {tick}<> <(:)
  find_locker && prev=lock
  log "watching (hyprlock ${prev}ed)"
  while true; do
    read -r -t 1 -u "$tick" || true
    if find_locker; then cur=lock; else cur=unlock; fi
    [[ $cur == "$prev" ]] && continue
    prev=$cur
    # one push at a time: a quick lock+unlock must reach desktop in that order
    if [[ -n $last ]]; then wait "$last" 2>/dev/null || true; fi
    push "$cur" &
    last=$!
  done
}

case ${1:-watch} in
  watch) [[ $SELF == SWsurface ]] || { echo "lock-sync: watch only runs on surface" >&2; exit 1; }
         watch_loop ;;
  mark)  case ${2:-} in
           idle) touch -d "@$(( $(date +%s) - ${3:-0} ))" "$IDLE_MARK" ;;
           active) rm -f "$IDLE_MARK" ;;
           *) echo "usage: lock-sync mark idle|active" >&2; exit 2 ;;
         esac ;;
  defer-lock) defer_lock ;;
  cancel-defer) cancel "$DEFER_PID" ;;
  hold)  shift; hold "$@" ;;
  cancel) cancel "$RUN/lock-sync.hold-${2:?usage: lock-sync cancel <name>}" ;;
  recv)  shift; recv "${1:-}" ;;
  # forced command of the authorized key: the client's words are data, only these four pass
  recv-ssh) case ${SSH_ORIGINAL_COMMAND:-} in
              lock|unlock|gw|idle) recv "$SSH_ORIGINAL_COMMAND" ;;
              *) log "refused command from ${SSH_CLIENT%% *}: ${SSH_ORIGINAL_COMMAND:0:40}"; exit 1 ;;
            esac ;;
  *) echo "usage: lock-sync [watch|mark idle [secs]|active|defer-lock|cancel-defer|hold <name> <secs> [locked] -- <cmd>|cancel <name>|recv lock|unlock|gw|idle|recv-ssh]" >&2; exit 2 ;;
esac
