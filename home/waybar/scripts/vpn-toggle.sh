#!/usr/bin/env bash
# Network › menu: one tunnel at a time, plus Tailscale (prepko) or the kill switch (ghost).
# Tunnels are read from systemd, so the list follows modules/protonvpn.nix and
# modules/ghost-vpn.nix instead of a copy kept here.
#   prepko: wg-quick-protonvpn-<region>, sudo NOPASSWD (modules/protonvpn.nix)
#   ghost:  wg-quick-ghost-<region> (Secure Core), polkit, no sudo (modules/ghost-vpn.nix)

set -uo pipefail

SYSTEMCTL="/run/current-system/sw/bin/systemctl"
SUDO="/run/wrappers/bin/sudo"

if [ "$(id -un)" = ghost ]; then
  ghost=true; prefix=ghost; prompt="Secure Core › "
  run() { $SYSTEMCTL "$@"; }
else
  ghost=false; prefix=protonvpn; prompt="Network › "
  run() { $SUDO -n $SYSTEMCTL "$@"; }
fi

label_for() {
  case "$1" in
    au) echo "Brisbane, AU" ;;
    ca) echo "Canada" ;;
    ny) echo "New York" ;;
    oh) echo "Ohio (P2P)" ;;
    sr) echo "Smart routing" ;;
    *)  echo "${1^^}" ;;
  esac
}

# Regions in unit-name order: wg-quick-<prefix>-<region>.service
regions=()
while read -r unit _; do
  r=${unit#wg-quick-$prefix-}; regions+=("${r%.service}")
done < <($SYSTEMCTL list-unit-files "wg-quick-$prefix-*.service" --no-legend --plain 2>/dev/null)

declare -A REGION_OF=()
active_region=""
for r in "${regions[@]}"; do
  REGION_OF["$(label_for "$r")"]=$r
  [ -z "$active_region" ] && $SYSTEMCTL is-active --quiet "wg-quick-$prefix-$r.service" && active_region=$r
done
svc_of() { echo "wg-quick-$prefix-$1.service"; }

entries=()
for r in "${regions[@]}"; do
  l=$(label_for "$r")
  if [ "$r" = "$active_region" ]; then entries+=("󰖂  $l  [on]"); else entries+=("    $l"); fi
done

if $ghost; then
  if $SYSTEMCTL is-active --quiet ghost-killswitch.service; then
    armed=true;  entries+=("󰒃  Kill switch  [on]")
  else
    armed=false; entries+=("󰦞  Kill switch  [off]")
  fi
else
  tailscale_on=false
  $SYSTEMCTL is-active --quiet tailscaled.service 2>/dev/null && tailscale_on=true
  if $tailscale_on; then entries+=("󰒄  Tailscale  [on]"); else entries+=("    Tailscale"); fi
fi
entries+=("󰖪  Disconnect")

# --rows prints the entries; --pick <entry> acts on one without the menu (the Pinnacle panel).
case "${1:-}" in
  --rows) printf '%s\n' "${entries[@]}"; exit 0 ;;
  --pick) choice=${2:-} ;;
  *)
    choice=$(printf '%s\n' "${entries[@]}" \
      | menu --dmenu --prompt "$prompt" --width 30 --lines $(( ${#entries[@]} < 8 ? ${#entries[@]} : 8 ))) || exit 0
    ;;
esac
[ -z "$choice" ] && exit 0

if [[ "$choice" == *"Disconnect"* ]]; then
  [ -n "$active_region" ] && run stop "$(svc_of "$active_region")" 2>/dev/null
  ! $ghost && $tailscale_on && run stop tailscaled.service 2>/dev/null
  if $ghost && $armed; then
    notify-send -a vpn "Secure Core" "Disconnected — offline until a region is picked" -i network-vpn-off
  else
    notify-send -a vpn "Network" "Disconnected" -i network-vpn-off
  fi
  exit 0
fi

# ghost: "all clear" lifts the block (traffic may leave without the tunnel); picking it again re-arms.
if [[ "$choice" == *"Kill switch"* ]]; then
  if $armed; then
    run stop ghost-killswitch.service && \
      notify-send -a vpn "Kill switch" "Off — all clear, traffic can leave without the tunnel" -i network-vpn-off || \
      notify-send -a vpn "Kill switch" "Couldn't turn it off" -i network-error
  else
    run start ghost-killswitch.service && \
      notify-send -a vpn "Kill switch" "On — only the tunnel" -i network-vpn-symbolic || \
      notify-send -a vpn "Kill switch" "Couldn't re-arm it" -i network-error
  fi
  exit 0
fi

if [[ "$choice" == *"Tailscale"* ]]; then
  if $tailscale_on; then
    run stop tailscaled.service && \
      notify-send -a vpn "Tailscale" "Disconnected" -i network-vpn-off || \
      notify-send -a vpn "Tailscale" "Disconnect failed" -i network-error
  else
    run start tailscaled.service && \
      notify-send -a vpn "Tailscale" "Connected" -i network-vpn-symbolic || \
      notify-send -a vpn "Tailscale" "Connect failed" -i network-error
  fi
  exit 0
fi

# Region pick — strip icon prefix and [on] suffix to recover the label
selected_label=$(echo "$choice" | sed 's/^[^A-Za-z]*//' | sed 's/  \[on\]$//')
target=${REGION_OF[$selected_label]:-}
[ -z "$target" ] && exit 1
iface="$prefix-$target"

if [ "$target" = "$active_region" ]; then
  run stop "$(svc_of "$target")" && \
    notify-send -a vpn "VPN" "Disconnected — $selected_label" -i network-vpn-off || \
    notify-send -a vpn "VPN" "Disconnect failed" -i network-error
  exit 0
fi

# ghost's region units Conflict= each other, so start alone switches. prepko's don't.
# Tailscale stays up: the ip rules in modules/protonvpn.nix keep the tailnet off the tunnel.
! $ghost && [ -n "$active_region" ] && run stop "$(svc_of "$active_region")" 2>/dev/null

if ! run start "$(svc_of "$target")"; then
  notify-send -a vpn "VPN" "Connect failed — service wouldn't start" -i network-error
  exit 1
fi

# systemctl start succeeding only means wg-quick set up the interface — it does NOT mean the
# peer answered. Bytes received on the interface mean it did (readable without root, unlike
# wg show). prepko's full tunnel carries the whole system's traffic; ghost's carries only
# ghost's, so ping the in-tunnel resolver to make it handshake.
handshake=0
for i in $(seq 1 20); do
  $ghost && (( i % 4 == 1 )) && ping -c1 -W1 10.2.0.1 >/dev/null 2>&1 &
  rx=$(cat "/sys/class/net/$iface/statistics/rx_bytes" 2>/dev/null)
  if [ -n "$rx" ] && [ "$rx" != "0" ]; then
    handshake=1
    break
  fi
  sleep 0.5
done

if [ "$handshake" = "1" ]; then
  notify-send -a vpn "VPN" "Connected — $selected_label" -i network-vpn-symbolic
elif $ghost; then
  # Taking it down wouldn't bring ghost back online (kill switch): leave it to keep trying.
  notify-send -a vpn "Secure Core" "No handshake yet from $selected_label — still trying" -i network-error
else
  run stop "$(svc_of "$target")" 2>/dev/null
  notify-send -a vpn "VPN" "Connect failed — no handshake from $selected_label" -i network-error
  exit 1
fi
