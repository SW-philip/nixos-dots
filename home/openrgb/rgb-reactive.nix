{ config, pkgs, ... }:
let
  openrgb = "${pkgs.openrgb-with-all-plugins}/bin/openrgb";

  rgb-reactive = pkgs.writeShellScriptBin "rgb-reactive" ''
    # waybar/palette.sh: the file drmis actually keeps live on every
    # "drmis set" — theme/palette.sh is a stale, unrelated file frozen
    # to whatever theme was hardcoded into home/waybar/default.nix.
    PALETTE="$HOME/.config/waybar/palette.sh"
    [[ -f "$PALETTE" ]] || exit 0
    # shellcheck source=/dev/null
    source "$PALETTE"

    STATE="/run/user/$(id -u)/rgb-reactive.state"

    hex()   { printf '%s' "''${1:1}"; }
    lerp()  { echo $(( $1 + ($2 - $1) * $3 / 100 )); }
    clamp() { local v=$1; (( v < $2 )) && v=$2; (( v > $3 )) && v=$3; echo $v; }

    # openrgb's own config, with every detector but the RAM's off: probing for all ~1900 devices
    # takes 50 s, pokes the mouse receiver and can crash on exit. openrgb adds any detector it
    # doesn't find in the file, switched on, so they are switched off again before each run.
    CONF="''${XDG_STATE_HOME:-$HOME/.local/state}/rgb-reactive"
    only_ram() {
      mkdir -p "$CONF"
      [[ -s "$CONF/OpenRGB.json" ]] || echo '{}' > "$CONF/OpenRGB.json"
      ${pkgs.jq}/bin/jq '.Detectors.detectors |= ((. // {}) | map_values(false) | ."Corsair DRAM" = true)' \
        "$CONF/OpenRGB.json" > "$CONF/new" && mv "$CONF/new" "$CONF/OpenRGB.json"
    }

    # Only when the wanted result changed. Colours are in the key, so a theme switch re-applies.
    apply() {
      local key="$*"
      [[ "$(cat "$STATE" 2>/dev/null)" == "$key" ]] && return 0
      for _ in 1 2 3; do  # about one start in seven doesn't find the sticks
        only_ram
        if ${openrgb} --config "$CONF" --noautoconnect "$@" >/dev/null; then
          echo "$key" > "$STATE"
          return 0
        fi
      done
      echo "rgb-reactive: openrgb failed three times" >&2
    }

    # interpolate between two #RRGGBB colors, t=0..100
    interp() {
      local a="''${1:1}" b="''${2:1}" t=$3 r g bl
      r=$(lerp  "0x''${a:0:2}" "0x''${b:0:2}" $t)
      g=$(lerp  "0x''${a:2:2}" "0x''${b:2:2}" $t)
      bl=$(lerp "0x''${a:4:2}" "0x''${b:4:2}" $t)
      printf '%02x%02x%02x' $r $g $bl
    }

    # ── sensors ──────────────────────────────────────────────────────────────
    CPU_TEMP=$(cat /sys/class/hwmon/hwmon*/temp*_input 2>/dev/null | sort -rn | head -1)
    CPU_TEMP=$(( ''${CPU_TEMP:-45000} / 1000 ))

    read -r RAM_TOTAL RAM_AVAIL < <(
      awk '/MemTotal/{t=$2} /MemAvailable/{a=$2} END{print t" "a}' /proc/meminfo
    )
    RAM_PCT=$(( (RAM_TOTAL - RAM_AVAIL) * 100 / RAM_TOTAL ))

    # ── thresholds ────────────────────────────────────────────────────────────
    TEMP_IDLE=50   # °C — below this AND ram idle → firmware effect
    TEMP_HOT=82    # °C — full FLARE red
    RAM_IDLE=35    # % — below this AND temp idle → firmware effect

    ACTIVE=0
    (( CPU_TEMP >= TEMP_IDLE || RAM_PCT >= RAM_IDLE )) && ACTIVE=1

    ARGS=()

    # ── idle: firmware effect, then bail ──────────────────────────────────────
    if (( ACTIVE == 0 )); then
      for d in 0 1 2 3; do
        ARGS+=(--device $d --mode "Color Pulse" --color "$(hex "$MOON"),$(hex "$STAR")")
      done
      apply "''${ARGS[@]}"
      exit 0
    fi

    # ── active: heat map per stick ────────────────────────────────────────────
    # temp → hue: MOON (cool) → SPOT (warm) → FLARE (hot), two-segment gradient
    T=$(clamp $(( (CPU_TEMP - TEMP_IDLE) * 100 / (TEMP_HOT - TEMP_IDLE) )) 0 100)
    T=$(( T / 10 * 10 ))  # coarse steps, or every degree is another openrgb run
    if (( T <= 50 )); then
      HEAT=$(interp "$MOON" "$SPOT" $(( T * 2 )))
    else
      HEAT=$(interp "$SPOT" "$FLARE" $(( (T - 50) * 2 )))
    fi

    # very faint STAR tint for unfilled quartile sticks
    DIM=$(interp "#000000" "$STAR" 12)

    # sticks 0-3 fill left-to-right with RAM usage (each stick = one 25% quartile)
    for d in 0 1 2 3; do
      lo=$(( d * 25 ))
      hi=$(( (d + 1) * 25 ))
      if (( RAM_PCT >= hi )); then
        COLOR=$HEAT
      elif (( RAM_PCT >= lo )); then
        partial=$(( (RAM_PCT - lo) * 4 / 20 * 20 ))
        COLOR=$(interp "#$DIM" "#$HEAT" $partial)
      else
        COLOR=$DIM
      fi
      ARGS+=(--device $d --mode Direct --color "$COLOR")
    done
    apply "''${ARGS[@]}"
  '';
in
{
  home.packages = [ rgb-reactive ];

  systemd.user.services.rgb-reactive = {
    Unit = config.lib.session.unit { wayland = false; pinnacle = true; } {
      Description = "Hardware-reactive RAM RGB";
    };
    Service = {
      Type = "oneshot";
      ExecStart = "${rgb-reactive}/bin/rgb-reactive";
    };
  };

  systemd.user.timers.rgb-reactive = {
    Unit = {
      Description = "Hardware-reactive RAM RGB timer";
    };
    Timer = {
      OnBootSec = "30s";
      OnUnitActiveSec = "15s";
      AccuracySec = "5s";
    };
    Install = {
      WantedBy = [ "timers.target" ];
    };
  };
}
