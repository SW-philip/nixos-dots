#!/usr/bin/env bash
set -euo pipefail

export WAYLAND_DISPLAY=${WAYLAND_DISPLAY:-wayland-0}
export XDG_RUNTIME_DIR=${XDG_RUNTIME_DIR:-/run/user/$(id -u)}

CACHE="$HOME/.cache/quantum_wifi"
mkdir -p "$CACHE"
FAVES="$CACHE/favorites"
touch "$FAVES"

# menu --dmenu: centered, flat, colours from ~/.config/rofi/colors.rasi.
launcher=(menu --dmenu --lines 14)

# A missing notification daemon must not abort the menu under set -e.
notify() { notify-send -a wifi "Wi-Fi" "$@" 2>/dev/null || true; }

WIFI_LOG=$(mktemp)
trap 'rm -f "$WIFI_LOG"' EXIT

active_ssid="$(nmcli -t -f active,ssid dev wifi | awk -F: '$1=="yes"{print $2}')"

# UUIDs of the saved Wi-Fi profiles. A profile's name can differ from its SSID
# ("Cafe 1"), so match on the SSID stored inside it.
saved_uuids() {
  nmcli -t -f UUID,TYPE connection show | awk -F: '$2=="802-11-wireless"{print $1}'
}
uuid_ssid() { nmcli -g 802-11-wireless.ssid connection show "$1"; }
profiles_for() {
  local u
  for u in $(saved_uuids); do
    [[ "$(uuid_ssid "$u")" == "$1" ]] && echo "$u"
  done
  return 0
}

forget() {
  local ssid=$1 u confirm
  confirm=$(printf 'cancel\nforget %s\n' "$ssid" | "${launcher[@]}" --prompt "🗑 really?") || exit 0
  [[ "$confirm" == "forget $ssid" ]] || exit 0
  for u in $(profiles_for "$ssid"); do
    if ! nmcli connection delete uuid "$u" >/dev/null 2>&1; then
      notify "❌ couldn't forget $ssid"
      exit 1
    fi
  done
  grep -vxF "$ssid" "$FAVES" > "$FAVES.tmp" || true
  mv "$FAVES.tmp" "$FAVES"
  notify "🗑 forgot $ssid"
}

bars() {
  local s=$1
  if   (( s < 25 )); then echo "▂   "
  elif (( s < 50 )); then echo "▂▄  "
  elif (( s < 75 )); then echo "▂▄▆ "
  else                    echo "▂▄▆█"
  fi
}

security_label() {
  case "$1" in
    *WPA3*) echo "WPA3" ;;
    *WPA2*) echo "WPA2" ;;
    *WEP*)  echo "WEP " ;;
    "")     echo "OPEN" ;;
    *)      echo "$1"   ;;
  esac
}

mapfile -t nets < <(
  nmcli -t -f SSID,SIGNAL,SECURITY dev wifi list --rescan no \
  | grep -v '^$' \
  | sort -t: -k2 -nr
)

choices=()

if [[ -n "$active_ssid" ]]; then
  choices+=("🔗  Connected: $active_ssid")
else
  choices+=("❌  Not connected")
fi

choices+=("🔁  Rescan networks")
choices+=("🗑  Forget a saved network")
choices+=("─────────────────────────────────")

for net in "${nets[@]}"; do
  ssid=$(echo "$net" | cut -d: -f1)
  signal=$(echo "$net" | cut -d: -f2)
  sec=$(echo "$net" | cut -d: -f3)

  [[ -z "$ssid" ]] && continue

  favmark=""
  grep -qxF "$ssid" "$FAVES" && favmark="⭐ "

  bar="$(bars "$signal")"
  seclabel="$(security_label "$sec")"
  safe_ssid=$(printf '%s' "$ssid" | sed 's/[<>&]/_/g')

  if [[ "$ssid" == "$active_ssid" ]]; then
    choices+=("📶  $favmark$safe_ssid  $bar  $signal%  $seclabel")
  else
    choices+=("📡  $favmark$safe_ssid  $bar  $signal%  $seclabel")
  fi
done

choice=$(printf '%s\n' "${choices[@]}" | "${launcher[@]}" --prompt '📡 wifi:')
[[ -z "$choice" ]] && exit 0

if [[ "$choice" == *"Rescan networks"* ]]; then
  notify "🔁 rescanning..."
  # List now uses --rescan no, so force a real scan here before re-opening.
  nmcli dev wifi list --rescan yes >/dev/null 2>&1 || true
  exec "$0"
fi

if [[ "$choice" == *"Forget a saved network"* ]]; then
  # Includes networks out of range, which the list below can't offer.
  saved=$(for u in $(saved_uuids); do uuid_ssid "$u"; done | sort -u)
  [[ -z "$saved" ]] && { notify "no saved networks"; exit 0; }
  ssid=$(printf '%s\n' "$saved" | "${launcher[@]}" --prompt '🗑 forget:') || exit 0
  [[ -n "$ssid" ]] && forget "$ssid"
  exit 0
fi

[[ "$choice" == "─"* ]] && exit 0
[[ "$choice" == "🔗"* ]] && exit 0
[[ "$choice" == "❌"* ]] && exit 0

# Extract SSID: strip leading emoji + spaces, then grab up to the signal bars
ssid=$(echo "$choice" | sed -E 's/^(📶|📡)  (⭐ )?//' | sed -E 's/  ▂.*//')

[[ -z "$ssid" ]] && exit 0

if [[ "$ssid" == "$active_ssid" ]]; then
  action=$(printf "disconnect\ntoggle favorite\nforget" | "${launcher[@]}" --prompt "🔗 $ssid:")
  [[ -z "$action" ]] && exit 0

  if [[ "$action" == "toggle favorite" ]]; then
    if grep -qxF "$ssid" "$FAVES"; then
      grep -vxF "$ssid" "$FAVES" > "$FAVES.tmp" && mv "$FAVES.tmp" "$FAVES"
      notify "Removed $ssid from favorites"
    else
      echo "$ssid" >> "$FAVES"
      notify "Added $ssid to favorites"
    fi
    exit 0
  fi

  if [[ "$action" == "forget" ]]; then
    forget "$ssid"
    exit 0
  fi

  nmcli con down "$ssid" || true
  notify "📴 disconnected from $ssid"
  exit 0
fi

# A saved network asks what to do; a new one connects on the click.
if [[ -n "$(profiles_for "$ssid")" ]]; then
  action=$(printf "connect\nforget" | "${launcher[@]}" --prompt "📡 $ssid:") || exit 0
  [[ "$action" == "forget" ]] && forget "$ssid"
  [[ "$action" == "connect" ]] || exit 0
fi

notify "connecting to $ssid..."

if nmcli -w 10 dev wifi connect "$ssid" >"$WIFI_LOG" 2>&1; then
  notify "✅ connected to $ssid"
  exit 0
fi

if grep -qi "Secrets were required" "$WIFI_LOG"; then
  pass=$(echo "" | "${launcher[@]}" --prompt "🔑 password for $ssid:")
  [[ -z "$pass" ]] && exit 0

  if nmcli dev wifi connect "$ssid" password "$pass"; then
    notify "✅ connected to $ssid"
  else
    notify "❌ authentication failed"
  fi
else
  notify "❌ failed to connect to $ssid"
fi
