# Niri session utility scripts — shell derivations for Wayland tools, screen capture,
# MPRIS, and waybar mode. Extracted from home/theme/default.nix for modularity.
{ pkgs, lib, animatePit ? false }:
rec {
  pitLauncher = pkgs.writeShellScript "pit-launcher" ''
    # the overview pit; the `card` awww daemon draws the real wallpaper inside the workspaces
    img="$HOME/.local/state/wallpaper-pit.png"
    ${lib.optionalString animatePit ''
      # pit-fall lets squares fade, dissolve and fall; a still swaybg pit if it can't start
      if [ -e "$img" ] && [ -e "''${img%.png}.json" ]; then
        ${pkgs.pit-fall}/bin/pit-fall "''${img%.png}.json" && exit 0
        echo "pit-fall failed; falling back to swaybg" >&2
      fi
    ''}
    [ -e "$img" ] || img="$(cat "$HOME/.local/state/wallpaper")"
    exec ${pkgs.swaybg}/bin/swaybg -o '*' -i "$img" -m fill
  '';

  wallpaperFollow = pkgs.writeShellApplication {
    name = "wallpaper-follow";
    runtimeInputs = with pkgs; [ awww niri jq coreutils ];
    text = builtins.readFile ../../scripts/wallpaper-follow.sh;
  };

  workspaceStep = pkgs.writeShellApplication {
    name = "niri-workspace-step";
    runtimeInputs = with pkgs; [ niri jq ];
    text = builtins.readFile ../../scripts/niri-workspace-step.sh;
  };

  toggleDisplayMode = pkgs.writeShellScriptBin "toggle-display-mode" ''
    STATE="$HOME/.local/state/monitor-mode"
    mkdir -p "$HOME/.local/state"
    CURRENT=$(cat "$STATE" 2>/dev/null || echo "dual")

    if [ "$CURRENT" = "dual" ]; then
      kanshictl switch desktop-solo && echo "single" > "$STATE"
    else
      kanshictl switch desktop-dual && echo "dual" > "$STATE"
    fi
  '';

  mprisWatch = pkgs.writeShellScriptBin "mpris-watch" ''
    export PATH="${lib.makeBinPath [ pkgs.playerctl pkgs.jq pkgs.coreutils pkgs.gnused ]}:$PATH"

    SNARK_FILE="$HOME/.config/waybar/snark.json"
    SNARK_CACHE="''${XDG_RUNTIME_DIR:-/tmp}/mpris-watch-snark"

    STATUS=$(playerctl status 2>/dev/null)
    TITLE=$(playerctl metadata --format '{{title}}' 2>/dev/null)
    ARTIST=$(playerctl metadata --format '{{artist}}' 2>/dev/null)

    if [[ "$STATUS" == "Playing" || "$STATUS" == "Paused" ]] && [[ -n "$TITLE" ]]; then
      rm -f "$SNARK_CACHE"

      _icy_f1='^title="([^"]*)".*,artist="([^"]*)"'
      _icy_spot=' song_spot="([^"]*)"'
      _icy_text=' text="([^"]*)"'
      is_ad=false
      if [[ "$TITLE" =~ $_icy_f1 ]]; then
        TITLE="''${BASH_REMATCH[1]}"
        [[ -z "$ARTIST" ]] && ARTIST="''${BASH_REMATCH[2]}"
      elif [[ "$TITLE" =~ song_spot= || "$TITLE" =~ MediaBaseId= ]]; then
        icy_spot=""; [[ "$TITLE" =~ $_icy_spot ]] && icy_spot="''${BASH_REMATCH[1]}"
        icy_text=""; [[ "$TITLE" =~ $_icy_text ]] && icy_text="''${BASH_REMATCH[1]}"
        icy_pre="$(echo "$TITLE" | sed 's/ [A-Za-z_][A-Za-z0-9_]*=.*//')"
        icy_pre="''${icy_pre% -}"; icy_pre="''${icy_pre% }"
        if [[ "$icy_spot" == "M" ]]; then
          TITLE="''${icy_text:-$icy_pre}"
          [[ -z "$ARTIST" && -n "$icy_pre" ]] && ARTIST="$icy_pre"
        else
          TITLE="$icy_pre"
          [[ -z "$ARTIST" && -n "$icy_text" ]] && ARTIST="$icy_text"
          is_ad=true
        fi
      fi

      if [[ -z "$ARTIST" && "$TITLE" == *" - "* ]]; then
        ARTIST="''${TITLE%% - *}"
        TITLE="''${TITLE#* - }"
      fi

      AD_MARK=""
      [[ "$is_ad" == true ]] && AD_MARK=" ·ad"

      case "$STATUS" in
        Playing) echo "󰎆 $TITLE — $ARTIST''${AD_MARK}" ;;
        Paused)  echo "󰏤 $TITLE — $ARTIST''${AD_MARK}" ;;
      esac
    else
      if [[ -e "''${XDG_STATE_HOME:-$HOME/.local/state}/snark-off" ]]; then
        echo ""
      else
        if [[ ! -f "$SNARK_CACHE" ]]; then
          jq -r '.mpris.stopped[]' "$SNARK_FILE" 2>/dev/null | shuf -n1 \
            > "$SNARK_CACHE" || echo "The silence judges you." > "$SNARK_CACHE"
        fi
        cat "$SNARK_CACHE"
      fi
    fi
  '';

  # Manual show/hide for squeekboard (notif-center search bar button, Mod+Shift+W, three-finger tap);
  # "hide" is for the focus policy (leaving a browser). No-op unless squeekboard.service is up, i.e.
  # unless the Type Cover is detached.
  toggleOsk = pkgs.writeShellScriptBin "toggle-osk" ''
    SC=${pkgs.systemd}/bin/systemctl
    BC=${pkgs.systemd}/bin/busctl

    visible() {
      $BC --user get-property sm.puri.OSK0 /sm/puri/OSK0 sm.puri.OSK0 Visible 2>/dev/null | grep -q true
    }

    if [ "$1" = status ]; then
      $SC --user is-active --quiet squeekboard.service && visible && echo true || echo false
      exit 0
    fi

    if [ "$1" = hide ]; then
      $SC --user is-active --quiet squeekboard.service || exit 0
      exec $BC --user call sm.puri.OSK0 /sm/puri/OSK0 sm.puri.OSK0 SetVisible b false
    fi

    # Desktop mode leaves squeekboard stopped; asking for it by hand starts it.
    if ! $SC --user is-active --quiet squeekboard.service; then
      $SC --user start squeekboard.service 2>/dev/null || exit 0
      for _ in 1 2 3 4 5 6 7 8 9 10; do sleep 0.2; $BC --user status sm.puri.OSK0 >/dev/null 2>&1 && break; done
      exec $BC --user call sm.puri.OSK0 /sm/puri/OSK0 sm.puri.OSK0 SetVisible b true
    fi
    if visible; then want=false; else want=true; fi
    exec $BC --user call sm.puri.OSK0 /sm/puri/OSK0 sm.puri.OSK0 SetVisible b $want
  '';

  # Four-finger tap (osk-gesture.py) with Pegasus focused: touchscreens have no
  # keyboard to quit with. Ask first via a menu dmenu (touch-tappable), then
  # close the window. Any other focused window: do nothing.
  pegasusExit = pkgs.writeShellScriptBin "pegasus-exit" ''
    confirmed() {
      ${pkgs.procps}/bin/pgrep -x rofi >/dev/null && return 1
      pick=$(printf 'Quit Pegasus\nCancel\n' | ${(import ../rofi/menu.nix { inherit pkgs; })}/bin/menu --dmenu --prompt 'Leave Pegasus? ')
      [ "$pick" = "Quit Pegasus" ]
    }

    if [ "''${XDG_CURRENT_DESKTOP:-}" = pinnacle ]; then
      export PATH="${pkgs.protobuf}/bin:$PATH"
      lua() { /run/current-system/sw/bin/pinnacle client -e "dofile('${../pegasus/pegasus-home.lua}').$1"; }
      id=$(lua 'focused()' | ${pkgs.gnused}/bin/sed -n 's/^pegasus-id=//p')
      [ -n "$id" ] && confirmed && lua "quit($id)"
      exit 0
    fi

    NIRI=/run/current-system/sw/bin/niri
    win=$($NIRI msg --json focused-window 2>/dev/null) || exit 0
    id=$(echo "$win" | ${pkgs.jq}/bin/jq -r '.id // empty')
    echo "$win" | ${pkgs.jq}/bin/jq -e '(.app_id // "") | ascii_downcase | contains("pegasus")' >/dev/null || exit 0
    confirmed && exec $NIRI msg action close-window --id "$id"
  '';

  # Tablet mode (cover detached) is a notch bulkier: 2.4 divides eDP-1's 2736x1824
  # into whole logical pixels (1140x760). Live niri setting, not persisted.
  surfaceScale = pkgs.writeShellScriptBin "surface-scale" ''
    state="''${XDG_RUNTIME_DIR:-/run/user/$(id -u)}/surface-cover"
    scale=2.0
    [ "$(cat "$state" 2>/dev/null)" = detached ] && scale=2.4
    exec "''${NIRI:-${pkgs.niri}/bin/niri}" msg output eDP-1 scale "$scale"
  '';

  # Swaps waybar for the eww tablet strip while the Type Cover is detached
  # (see ./tablet-shell.sh). Called by surface-kbd-monitor and eww.service.
  tabletShell = pkgs.writeShellScriptBin "tablet-shell" ''
    export TABLET_EWW=${pkgs.eww}/bin/eww
    export TABLET_SYSTEMCTL=${pkgs.systemd}/bin/systemctl
    export PATH="${lib.makeBinPath [ pkgs.coreutils pkgs.gnugrep ]}:$PATH"
    exec ${pkgs.bash}/bin/bash ${./tablet-shell.sh}
  '';

  # Crossfade over the tablet-mode switchover: pkgs/theme-fade (layer-shell overlay, exclusive zone -1).
  tabletFade = pkgs.writeShellScriptBin "tablet-fade" ''
    exec ${pkgs.theme-fade}/bin/theme-fade "$@"
  '';

  # Single writer of the surface-cover state file: hardware (Type Cover present) unless
  # surface-mode forces desktop, which reads as "attached" so every consumer (waybar,
  # scale, squeekboard, firefox UA) takes the desktop layout. `fade` crossfades on change.
  # flock: the udev loop and surface-mode can fire together. Children run with fd 9
  # closed (9>&-): tablet-shell's `eww open` can become a long-lived daemon, and one that
  # inherits the lock blocks every later update (re-attach never switched back).
  surfaceCoverUpdate = pkgs.writeShellScriptBin "surface-cover-update" ''
    export PATH="${lib.makeBinPath [ pkgs.coreutils pkgs.gnugrep pkgs.util-linux ]}:$PATH"
    SC=${pkgs.systemd}/bin/systemctl
    run="''${XDG_RUNTIME_DIR:-/run/user/$(id -u)}"
    state="$run/surface-cover"
    exec 9>"$run/surface-cover.lock"
    flock 9
    if grep -qlF "Type Cover Keyboard" /sys/class/input/*/name 2>/dev/null; then cover=1; else cover=0; fi
    # Pinnacle has no tablet shell: only the keyboard follows the cover. No state
    # file either, or the launcher would open niri's tile grid.
    if [ "''${XDG_CURRENT_DESKTOP:-}" = pinnacle ]; then
      rm -f "$state"
      if [ "$cover" = 1 ]; then verb=stop; else verb=start; fi
      exec $SC --user $verb squeekboard.service 9>&-
    fi
    if [ "$cover" = 1 ] || [ "$(cat "$run/surface-mode" 2>/dev/null)" = desktop ]; then want=attached
    else want=detached; fi
    prev=$(cat "$state" 2>/dev/null || true)
    do_fade=0
    if [ "''${1:-}" = fade ] && [ "$prev" != "$want" ]; then do_fade=1; fi
    if [ "$do_fade" = 1 ]; then ${tabletFade}/bin/tablet-fade out 9>&- || true; fi
    echo "$want" > "$state"
    # the OSK follows the physical cover, not the layout: desktop mode still needs typing
    if [ "$cover" = 1 ]; then
      $SC --user stop squeekboard.service 9>&- 2>/dev/null || true
    else
      $SC --user start squeekboard.service 9>&- 2>/dev/null || true
    fi
    ${surfaceScale}/bin/surface-scale 9>&- || true
    ${tabletShell}/bin/tablet-shell 9>&- || true
    if [ "$do_fade" = 1 ]; then ${tabletFade}/bin/tablet-fade in 9>&- || true; fi
  '';

  # With the Type Cover off, tablet mode is automatic; this pins the desktop layout
  # (tablet as a plain third screen). Not persisted: a new login returns to auto.
  surfaceMode = pkgs.writeShellScriptBin "surface-mode" ''
    f="''${XDG_RUNTIME_DIR:-/run/user/$(id -u)}/surface-mode"
    cur=auto; [ "$(cat "$f" 2>/dev/null)" = desktop ] && cur=desktop
    case "''${1:-toggle}" in
      status)  [ "$cur" = desktop ] && echo true || echo false; exit 0 ;;
      desktop) want=desktop ;;
      auto)    want=auto ;;
      toggle)  [ "$cur" = desktop ] && want=auto || want=desktop ;;
      *) echo "usage: surface-mode [toggle|desktop|auto|status]" >&2; exit 2 ;;
    esac
    if [ "$want" = desktop ]; then echo desktop > "$f"; else rm -f "$f"; fi
    exec ${surfaceCoverUpdate}/bin/surface-cover-update fade
  '';

  # Cover detached: the tablet tile grid (eww window launcher-tablet). Otherwise menu's
  # drun list, with a random dry placeholder line. Desktop has no cover-state file, so it
  # always gets the menu. PATH is appended so a caller's own PATH wins (tests stub menu
  # that way); menu lives in the user profile. Rofi isn't single-instance, so a second
  # press kills the open one (toggle).
  launcher = pkgs.writeShellScriptBin "launcher" ''
    export PATH="$PATH:/etc/profiles/per-user/$(id -un)/bin"
    state="''${XDG_RUNTIME_DIR:-/run/user/$(id -u)}/surface-cover"
    if [ "$(cat "$state" 2>/dev/null)" = detached ]; then
      exec "''${LAUNCHER_EWW:-${pkgs.eww}/bin/eww}" open --toggle launcher-tablet
    fi
    pkill -x rofi && exit 0
    # Full drun list: rofi floats recently used apps to the top, and every
    # .desktop entry (and its Keywords) is searchable. The curated favs list
    # is the tablet grid's alone.
    exec menu --placeholder "$(shuf -n1 ${../../assets/launcher-lines.txt})"
  '';

  shootAnnotate = pkgs.writeShellScriptBin "shoot-annotate" ''
    export PATH="${lib.makeBinPath [ pkgs.grim pkgs.slurp pkgs.satty pkgs.coreutils ]}:$PATH"
    geom=$(slurp) || exit 0
    grim -g "$geom" - | satty --filename - --copy-command wl-copy \
      --output-filename "$HOME/Pictures/Screenshots/annotated-$(date +%Y%m%d-%H%M%S).png"
  '';

  screenRecordToggle = pkgs.writeShellScriptBin "screen-record-toggle" ''
    # Helpers go in PATH; gpu-screen-recorder is left to resolve from the system
    # PATH so it uses the setuid-wrapped build (its gsr-kms-server needs it).
    export PATH="${lib.makeBinPath [ pkgs.procps pkgs.coreutils pkgs.libnotify pkgs.losslesscut-bin ]}:$PATH"
    # Match the command line, not -x: comm truncates to 15 chars
    # ("gpu-screen-reco") so -x against the 19-char name never matched and
    # every press started a new recorder instead of stopping the running one.
    if pkill -INT -f 'gpu-screen-recorder -w screen'; then
      notify-send -a recording "Screen recording" "Stopped — opening in LosslessCut"
      exit 0
    fi
    out="$HOME/Videos/recording-$(date +%Y%m%d-%H%M%S).mp4"
    notify-send -a recording "Screen recording" "Started"
    gpu-screen-recorder -w screen -f 60 -a default_output -o "$out"
    losslesscut "$out"
  '';

  # Resolve a PipeWire sink by node.name and make it the default. kanshi fires
  # this on display hotplug (home/niri/default.nix): the NVIDIA HDMI sink only
  # exists while the TV is connected — and can linger as a phantom default when
  # it isn't — so the DP-monitor profiles fire it too, to revert to S/PDIF.
  setDefaultSink = pkgs.writeShellScript "set-default-sink" ''
    export PATH="${lib.makeBinPath [ pkgs.wireplumber pkgs.pipewire pkgs.jq pkgs.coreutils ]}:$PATH"
    target="$1"
    # `settings` → Audio → Pin output. Path must match PIN_FILE in scripts/settings/lib.sh.
    pin="''${XDG_RUNTIME_DIR:-/run/user/$(id -u)}/audio-output-pinned"
    if [ -e "$pin" ]; then
      echo "set-default-sink: output pinned — leaving default alone" >&2
      exit 0
    fi
    # The ALSA sink can lag the display hotplug by a beat — retry briefly.
    for _ in $(seq 1 10); do
      id=$(pw-dump 2>/dev/null | jq -r --arg n "$target" \
        '.[] | select(.type == "PipeWire:Interface:Node"
                      and .info.props."media.class" == "Audio/Sink"
                      and .info.props."node.name" == $n) | .id' | head -n1)
      [ -n "$id" ] && break
      sleep 0.5
    done
    if [ -z "$id" ]; then
      echo "set-default-sink: '$target' not present — leaving default alone" >&2
      exit 0
    fi
    wpctl set-default "$id"
    echo "set-default-sink: default sink -> $target (id $id)" >&2
  '';

  # niri-bridge pairs edges by id, and an edge is live only if its output exists
  # on BOTH hosts — so the desktop's "default" edge must follow whichever output
  # kanshi's current profile leaves leftmost. config.toml is daemon-owned (not
  # home-manager-managed), so stop → edit → validate → start rather than
  # racing the daemon's own rewrites. Idempotent; leaves the service stopped if
  # it wasn't running (the next start reads the updated file).
  # $1: left|right (resolved to today's connector, see lib/monitors.nix) or a
  # connector name such as HDMI-A-1.
  setBridgeEdge = pkgs.writeShellScript "niri-bridge-edge" ''
    export PATH="${lib.makeBinPath [ pkgs.coreutils pkgs.gnused pkgs.gnugrep pkgs.niri-bridge (import ../../lib/monitors.nix { inherit pkgs; }).port ]}:$PATH"
    cfg="$HOME/.config/niri-bridge/config.toml"
    sysctl=/run/current-system/sw/bin/systemctl
    [ -f "$cfg" ] || exit 0
    case "$1" in
      left|right) port=$(monitor-port "$1") || exit 0; set -- "$port" ;;
    esac
    grep -qE "^[[:space:]]*output[[:space:]]*=[[:space:]]*\"$1\"" "$cfg" && exit 0

    was_active=0
    $sysctl --user is-active --quiet niri-bridge.service && was_active=1
    [ "$was_active" = 1 ] && $sysctl --user stop niri-bridge.service

    cp "$cfg" "$cfg.prev"
    sed -i -E "s|^([[:space:]]*output[[:space:]]*=[[:space:]]*).*|\1\"$1\"|" "$cfg"
    if ! niri-bridge check-config --config "$cfg" >/dev/null 2>&1; then
      echo "niri-bridge-edge: '$1' rejected by check-config — restoring previous config" >&2
      mv "$cfg.prev" "$cfg"
    else
      echo "niri-bridge-edge: edge output -> $1" >&2
    fi
    [ "$was_active" = 1 ] && $sysctl --user start niri-bridge.service
    exit 0
  '';

  # Writes waybar mode state and restarts waybar. Idempotent: skips restart if mode unchanged.
  setWaybarMode = pkgs.writeShellScript "waybar-set-mode" ''
    MODE_FILE="$HOME/.local/state/waybar-mode"
    [ "$(cat "$MODE_FILE" 2>/dev/null)" = "$1" ] && exit 0
    mkdir -p "$(dirname "$MODE_FILE")"
    printf '%s' "$1" > "$MODE_FILE"
    /run/current-system/sw/bin/systemctl --user restart waybar
  '';
}
