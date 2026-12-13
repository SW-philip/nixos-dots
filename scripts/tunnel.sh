#!/usr/bin/env bash
# ssh-tunnel — pick a host and port in the menu, forward localhost:<port> to it over ssh, open the browser.
# Re-run to close a running tunnel. Tunnels are transient user units named tunnel-<host>-<port>.
# "Ports" lists listening ports here and checks a typed number against them and the flake.
# The subcommands (hosts, active, open, close, ports) are the Pinnacle panel's Tunnels page.
set -euo pipefail

FLEET_JSON=${FLEET_JSON:-/etc/fleet.json}
# the pi first: its AdGuard UI is the usual target
mapfile -t HOSTS < <(jq -r 'keys | (map(select(. == "pi")) + map(select(. != "pi")))[]' "$FLEET_JSON")
DEFAULT_PORT=${TUNNEL_DEFAULT_PORT:?set by home/tunnel.nix from hosts/ports.nix}
menu=(menu --dmenu --width 42)
# port rows run to ~74 columns with an IPv6 address; the rest is window padding
wide_menu=(menu --dmenu --width 90)
FLAKE=${NH_FLAKE:-$HOME/nixos}
# polkit gates this on every run (modules/port-viewer.nix); root's ss sees every process name
PKEXEC=/run/wrappers/bin/pkexec
HELPER=/run/current-system/sw/bin/port-viewer-root

# ss -tulnpH on stdin -> "port  proto  process  address" rows, one per listener
format_ports() {
  awk '{
    n = split($5, a, ":"); port = a[n]; addr = substr($5, 1, length($5) - length(port) - 1)
    proc = "-"
    if (match($7, /\(\("[^"]+"/)) proc = substr($7, RSTART + 3, RLENGTH - 4)
    printf "%-6s %-4s %-22s %s\n", port, $1, proc, addr
  }' | sort -n -u
}

# where the flake already claims a port, so a free-right-now number isn't taken in config
flake_hits() {
  grep -rnwI --include='*.nix' -- "$1" "$FLAKE"/home "$FLAKE"/hosts "$FLAKE"/modules "$FLAKE"/roles 2>/dev/null \
    | grep -iE 'port|listen|address|bind' | sed "s|$FLAKE/||" | cut -c1-110 | head -5 || true
}

check_port() {
  local port=$1 live hits out=()
  live=$(ss -tulnH | awk -v p="$port" '{n = split($5, a, ":"); if (a[n] == p) print $1}' | sort -u | paste -sd,)
  hits=$(flake_hits "$port")
  if [ -n "$live" ]; then out+=("in use here ($live)"); else out+=("free here right now"); fi
  if [ -n "$hits" ]; then
    out+=("mentioned in the flake:")
    while read -r l; do out+=("  $l"); done <<<"$hits"
  else
    out+=("not mentioned in the flake")
  fi
  printf '%s\n' "${out[@]}" | "${wide_menu[@]}" --lines "${#out[@]}" --prompt "Port $port › " >/dev/null || true
}

# A restarted polkitd (every nrs activation, plus its own idle exits) forgets the agent, and
# pkexec then fails instantly with no dialog. Re-register the agent when polkitd is newer than
# it, and retry once only on an instant failure: a failure after a dialog (wrong password,
# cancel) is the user's answer, not a missing agent. The failure reason goes to ROOT_ERR_FILE
# (root_ports runs in a $(...) subshell).
ROOT_ERR_FILE=$(mktemp)
trap 'rm -f "$ROOT_ERR_FILE"' EXIT
root_ports() {
  local out rc t0 errf pk ag attempt
  errf=$(mktemp)
  pk=$(systemctl show -p ActiveEnterTimestampMonotonic --value polkit.service)
  ag=$(systemctl --user show -p ActiveEnterTimestampMonotonic --value polkit-agent.service)
  if [ "${pk:-0}" -gt "${ag:-0}" ]; then
    systemctl --user restart polkit-agent.service
    sleep 1
  fi
  for attempt in 1 2; do
    rc=0
    t0=$EPOCHREALTIME
    out=$("$PKEXEC" "$(readlink -f "$HELPER")" 2>"$errf") || rc=$?
    [ "$rc" = 0 ] && break
    # under 1.5s = no dialog was ever shown
    if [ "$attempt" = 1 ] && (( ${EPOCHREALTIME/./} - ${t0/./} < 1500000 )); then
      systemctl --user restart polkit-agent.service
      sleep 1
    else
      break
    fi
  done
  echo "exit $rc: $(tr '\n' ' ' <"$errf" | cut -c1-120)" >"$ROOT_ERR_FILE"
  rm -f "$errf"
  [ "$rc" = 0 ] || return "$rc"
  printf '%s\n' "$out"
}

ports_menu() {
  local rows listing sel port
  rows=$(ss -tulnpH | format_ports)
  while true; do
    listing=$(printf '%s\n' "󰌾  Show system processes (password)" "$rows")
    sel=$(printf '%s\n' "$listing" | "${wide_menu[@]}" --lines 10 --prompt "Ports (type a number to check) › ") || return 0
    [ -z "$sel" ] && return 0
    if [[ "$sel" == 󰌾* ]]; then
      if root=$(root_ports); then
        rows=$(format_ports <<<"$root")
      else
        notify-send -a tunnel "Ports" "Authentication failed ($(cat "$ROOT_ERR_FILE"))" -i network-error
      fi
      continue
    fi
    port=${sel%% *}
    if [[ "$port" =~ ^[0-9]+$ ]] && ((port >= 1 && port <= 65535)); then
      check_port "$port"
    fi
  done
}

active_tunnels() {
  systemctl --user list-units 'tunnel-*.service' --state=active --plain --no-legend 2>/dev/null \
    | awk '{print $1}' | sed -E 's/^tunnel-//; s/\.service$//' || true
}

close_tunnel() {
  systemctl --user stop "tunnel-$1.service"
  notify-send -a tunnel "Tunnel" "Closed — $1" -i network-vpn-off
}

# host port: forward localhost:port to the host's port, then open it in the browser
open_tunnel() {
  local host=$1 port=$2 unit
  if ! [[ "$port" =~ ^[0-9]+$ ]] || ((port < 1 || port > 65535)); then
    notify-send -a tunnel "Tunnel" "Bad port: $port" -i network-error
    return 1
  fi
  unit="tunnel-$host-$port"
  if ss -tln "sport = :$port" | grep -q LISTEN; then
    notify-send -a tunnel "Tunnel" "localhost:$port is already in use" -i network-error
    return 1
  fi

  systemd-run --user --quiet --unit "$unit" \
    ssh -N -o BatchMode=yes -o ExitOnForwardFailure=yes -L "$port:localhost:$port" "$host"

  for _ in $(seq 1 20); do
    ss -tln "sport = :$port" | grep -q LISTEN && break
    sleep 0.25
  done
  if ! ss -tln "sport = :$port" | grep -q LISTEN; then
    systemctl --user stop "$unit.service" 2>/dev/null || true
    notify-send -a tunnel "Tunnel" "Couldn't reach $host" -i network-error
    return 1
  fi

  notify-send -a tunnel "Tunnel" "$host → localhost:$port" -i network-vpn-symbolic
  xdg-open "http://localhost:$port"
}

known_host() { local h; for h in "${HOSTS[@]}"; do [ "$h" = "$1" ] && return 0; done; return 1; }

case ${1:-} in
  hosts) printf '%s\n' "${HOSTS[@]}"; exit 0 ;;
  active) active_tunnels; exit 0 ;;
  open)
    known_host "${2:-}" || { echo "ssh-tunnel: unknown host: ${2:-}" >&2; exit 2; }
    open_tunnel "$2" "${3:-}"; exit ;;
  close)
    [[ "${2:-}" =~ ^[A-Za-z0-9._-]+-[0-9]+$ ]] || { echo "ssh-tunnel: bad tunnel name: ${2:-}" >&2; exit 2; }
    close_tunnel "$2"; exit ;;
  ports)
    if [ "${2:-}" = --root ]; then
      root=$(root_ports) || { cat "$ROOT_ERR_FILE" >&2; exit 1; }
      format_ports <<<"$root"
    else
      ss -tulnpH | format_ports
    fi
    exit 0 ;;
  "") ;;
  *) echo "usage: ssh-tunnel [hosts | active | open <host> <port> | close <host>-<port> | ports [--root]]" >&2; exit 2 ;;
esac

active=$(active_tunnels)

entries=("󰐕  New tunnel…" "󰒍  Ports")
while read -r t; do
  [ -n "$t" ] && entries+=("󰖂  $t  [on]")
done <<<"$active"

choice=$(printf '%s\n' "${entries[@]}" | "${menu[@]}" --lines "${#entries[@]}" --prompt "Tunnel › ") || exit 0
[ -z "$choice" ] && exit 0

if [[ "$choice" == *"Ports" ]]; then
  ports_menu
  exit 0
fi

if [[ "$choice" == *"[on]" ]]; then
  close_tunnel "$(sed -E 's/^[^A-Za-z]*//; s/  \[on\]$//' <<<"$choice")"
  exit 0
fi

[[ "$choice" == *"New tunnel"* ]] || exit 0

host=$(printf '%s\n' "${HOSTS[@]}" | "${menu[@]}" --lines "${#HOSTS[@]}" --prompt "Host › ") || exit 0
[ -z "$host" ] && exit 0
port=$(printf '%s\n' "$DEFAULT_PORT" | "${menu[@]}" --lines 1 --prompt "Port › ") || exit 0
[ -z "$port" ] && exit 0
open_tunnel "$host" "$port"
