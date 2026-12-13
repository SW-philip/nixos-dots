#!/usr/bin/env bash
set -euo pipefail

SNARK_FILE="$HOME/.config/waybar/snark.json"
# shellcheck source=/dev/null
source "$HOME/.config/waybar/palette.sh"

# shellcheck source=/dev/null
source "$(dirname "${BASH_SOURCE[0]}")/waybar-lib.sh"
snark_for() { waybar_snark network "$1" "${2:-}"; }

# Nerd Font glyph arsenal
ICON_WIFI="󰖩"
ICON_WIRED="󰈀"
ICON_OFFLINE="󰖪"
ICON_VPN="󰖂"
ICON_AIRPLANE="󰀝"

class="offline"
text="$ICON_OFFLINE"
compact="$ICON_OFFLINE"
tooltip=$(printf "<span foreground='${HAZE}'>Offline</span>\n<span foreground='${HAZE}'>────────────────────</span>\n<span foreground='${SUN}'>%s</span>" "$(snark_for offline 'communing with nature.')")

# Airplane mode = every radio blocked; one blocked radio (an unused wlan on a
# wired desktop) is not airplane mode.
if command -v rfkill >/dev/null; then
  rfkill_states=$(rfkill -n -o SOFT 2>/dev/null || true)
  if [ -n "$rfkill_states" ] && ! grep -qx "unblocked" <<<"$rfkill_states"; then
    jq -nc --arg text "$ICON_AIRPLANE" \
           --arg text_compact "$ICON_AIRPLANE" \
           --arg tooltip "$(waybar_unsnark "$(printf "<span foreground='${SPOT}'>Airplane mode</span>\n<span foreground='${HAZE}'>────────────────────</span>\n<span foreground='${SUN}'>%s</span>" "$(snark_for airplane 'Airplane mode engaged.')")")" \
           --arg class "airplane" \
           '{text:$text, text_compact:$text_compact, tooltip:$tooltip, class:$class}'
    exit 0
  fi
fi

# Measure network speed (bytes/s over 1s sample)
get_speed() {
  local iface="$1"
  local rx1 tx1 rx2 tx2
  rx1=$(cat /sys/class/net/"$iface"/statistics/rx_bytes 2>/dev/null || echo 0)
  tx1=$(cat /sys/class/net/"$iface"/statistics/tx_bytes 2>/dev/null || echo 0)
  sleep 1
  rx2=$(cat /sys/class/net/"$iface"/statistics/rx_bytes 2>/dev/null || echo 0)
  tx2=$(cat /sys/class/net/"$iface"/statistics/tx_bytes 2>/dev/null || echo 0)
  local rx_bps=$(( rx2 - rx1 ))
  local tx_bps=$(( tx2 - tx1 ))
  # Format as human-readable
  format_speed() {
    local b="$1"
    if (( b >= 1048576 )); then
      awk "BEGIN{printf \"%.1f MB/s\", $b/1048576}"
    elif (( b >= 1024 )); then
      awk "BEGIN{printf \"%.1f KB/s\", $b/1024}"
    else
      echo "${b} B/s"
    fi
  }
  echo "↓ $(format_speed $rx_bps)  ↑ $(format_speed $tx_bps)"
}

# VPN status
# Whichever tunnel the menu (vpn-toggle.sh) can switch: ghost's Secure Core units or prepko's.
[ "$(id -un)" = ghost ] && _prefix=ghost || _prefix=protonvpn
vpn_region=$(systemctl list-units --state=active "wg-quick-${_prefix}-*.service" --no-legend --plain 2>/dev/null \
  | awk 'NR==1 { sub(/^wg-quick-[^-]+-/, "", $1); sub(/\.service$/, "", $1); print toupper($1) }')

tailscale_on=false
systemctl is-active --quiet tailscaled.service 2>/dev/null && tailscale_on=true

if [ -n "$vpn_region" ]; then
  vpn_status="<span foreground='${SUN}'>VPN on (${vpn_region})</span>"
elif $tailscale_on; then
  vpn_status="<span foreground='${MOON}'>Tailscale on</span>"
else
  vpn_status="<span foreground='${HAZE}'>VPN off</span>"
fi

# Detect active network interface dynamically
active_iface=$(ip route get 1.1.1.1 2>/dev/null | awk '{for(i=1;i<=NF;i++) if($i=="dev") {print $(i+1); exit}}')

if [[ -z "$active_iface" ]]; then
  mode="offline"
  iface_ip=""
  iface_speed=""
else
  case "$active_iface" in
    wl*) mode="wifi" ;;
    en*|eth*) mode="wired" ;;
    tun*|wg*|vpn*|*vpn*) mode="vpn" ;;
    *) mode="wired" ;;
  esac
  iface_ip=$(ip addr show "$active_iface" 2>/dev/null \
    | awk '/inet /{print $2; exit}')
  iface_speed=$(get_speed "$active_iface")
  if demo_mode; then iface_ip=hidden; fi
fi

case "$mode" in
  wifi)
    if command -v nmcli >/dev/null; then
      signal="$(nmcli -t -f active,signal dev wifi 2>/dev/null \
        | awk -F: '$1=="yes"{print $2}' | head -n1)"
      ssid="$(nmcli -t -f active,ssid dev wifi 2>/dev/null \
        | awk -F: '$1=="yes"{print $2}' | head -n1)"
    else
      signal=""
      ssid=""
    fi

    signal="${signal:-0}"
    ssid="${ssid:-unknown}"
    if demo_mode; then ssid=hidden; fi

    if   (( signal < 25 )); then text="▂";    class="wifi low";  bucket="low"
    elif (( signal < 50 )); then text="▂▄";   class="wifi mid";  bucket="mid"
    elif (( signal < 75 )); then text="▂▄▆";  class="wifi high"; bucket="high"
    else                        text="▂▄▆█"; class="wifi full"; bucket="full"
    fi

    text="$ICON_WIFI $text"
    compact="$ICON_WIFI"
    tooltip=$(printf "<span foreground='${HAZE}'>Wi-Fi:</span> <span foreground='${MOON}'>%s%%</span> signal\n<span foreground='${HAZE}'>Network:</span> <span foreground='${LIGHT}'>%s</span>\n<span foreground='${HAZE}'>IP:</span> <span foreground='${LIGHT}'>%s</span>\n%s\n<span foreground='${HAZE}'>%s</span>\n<span foreground='${HAZE}'>────────────────────</span>\n<span foreground='${SUN}'>%s</span>" \
      "$signal" "$ssid" "${iface_ip:-no IP}" "$vpn_status" "$iface_speed" \
      "$(snark_for "$bucket" 'Signal present.')")
    ;;

  wired)
    text="$ICON_WIRED"
    class="wired"
    compact="$ICON_WIRED"
    tooltip=$(printf "<span foreground='${LIGHT}'>Wired</span>\n<span foreground='${HAZE}'>IP:</span> <span foreground='${LIGHT}'>%s</span>\n%s\n<span foreground='${HAZE}'>%s</span>\n<span foreground='${HAZE}'>────────────────────</span>\n<span foreground='${SUN}'>%s</span>" \
      "${iface_ip:-no IP}" "$vpn_status" "$iface_speed" \
      "$(snark_for wired 'unbothered, unstoppable.')")
    ;;

  vpn)
    text="$ICON_VPN"
    class="vpn"
    compact="$ICON_VPN"
    tooltip=$(printf "<span foreground='${SUN}'>VPN active</span>\n<span foreground='${HAZE}'>IP:</span> <span foreground='${LIGHT}'>%s</span>\n<span foreground='${HAZE}'>%s</span>\n<span foreground='${HAZE}'>────────────────────</span>\n<span foreground='${SUN}'>%s</span>" \
      "${iface_ip:-no IP}" "$iface_speed" \
      "$(snark_for vpn 'anonymous-ish hero mode.')")
    ;;

  *)
    text="$ICON_OFFLINE"
    class="offline"
    compact="$ICON_OFFLINE"
    tooltip=$(printf "<span foreground='${HAZE}'>Offline</span>\n<span foreground='${HAZE}'>────────────────────</span>\n<span foreground='${SUN}'>%s</span>" "$(snark_for offline 'touching grass.')")
    ;;
esac

tooltip=$(waybar_unsnark "$tooltip")

jq -nc \
  --arg text "$text" \
  --arg text_compact "$compact" \
  --arg tooltip "$tooltip" \
  --arg class "$class" \
  '{text:$text, text_compact:$text_compact, tooltip:$tooltip, class:$class}'
