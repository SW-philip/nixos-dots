{ config, pkgs, lib, ... }:

let
  isDesktop = config.myConfig.isDesktop;

  # Top-bar thickness per host.
  desktopBarThickness = 48;
  tvBarThickness       = 53;
  surfaceBarThickness  = 46;

  # Status modules grouped into pills, one chip each (style.nix): connectivity,
  # background sync, and the two audio-ish controls. Volume ends the row so it
  # sits in the screen corner.
  pills = {
    "group/pill-conn"  = { orientation = "horizontal"; modules = [ "custom/network" "custom/bluetooth" ]; };
    "group/pill-sys"   = { orientation = "horizontal"; modules = [ "custom/fleet" "custom/sync" "custom/kdeconnect" ] ++ lib.optional config.waybar.tether.enable "custom/tether"; };
    "group/pill-audio" = { orientation = "horizontal"; modules = [ "custom/notification" "custom/volume" ]; };
  };
  pillMods = lib.concatMap (g: g.modules) (lib.attrValues pills);
  # sqlch leads modules-right (its outermost/left edge): the track title
  # resizes it constantly, and as the left-most right module only its own
  # left edge moves, so the rest stay pinned to the screen edge.
  statusRight = [ "custom/sqlch" "group/pill-conn" "group/pill-sys" "group/pill-audio" ];

  # waybar can't tell the two identical desktop monitors apart (it sees
  # "make - model - connector", no serial), and the connector changes when a
  # cable moves port. Configs carry these tokens; the launcher fills in the
  # ports of the moment (lib/monitors.nix).
  monitorLeft  = "@MONITOR_LEFT@";
  monitorRight = "@MONITOR_RIGHT@";
  monitorPort  = (import ../../lib/monitors.nix { inherit pkgs; }).port;

  waybarLauncher = pkgs.writeShellScript "waybar-launcher" ''
    CFG="''${XDG_CONFIG_HOME:-$HOME/.config}/waybar"

    # A monitor that isn't connected resolves to "none": its bar just doesn't show.
    ports() {
      ${lib.optionalString isDesktop ''
        left=$(${monitorPort}/bin/monitor-port left) || left=none
        right=$(${monitorPort}/bin/monitor-port right) || right=none
        out="''${XDG_RUNTIME_DIR:-/run/user/$(id -u)}/waybar-$(basename "$1")"
        ${pkgs.gnused}/bin/sed -e "s/${monitorLeft}/$left/g" -e "s/${monitorRight}/$right/g" "$1" > "$out"
        set -- "$out"
      ''}
      printf '%s' "$1"
    }

    # Only the Rose-Pine family ships a real installed GTK theme; every other
    # drmis-picked theme (Custom, Rose-Pine, ...) has no matching gtk-4.0
    # widget theme, so leave GTK_THEME unset and let apps fall back to the
    # actual system default (dconf gtk-theme) instead of forcing a mismatched
    # one that silently breaks things like GTK4 tooltip rendering.
    case "$(cat "$HOME/.local/state/theme" 2>/dev/null)" in
      midnight-rose)    export GTK_THEME=rose-pine ;;
      indigo-rose)      export GTK_THEME=rose-pine-moon ;;
      cream-terracotta) export GTK_THEME=rose-pine-dawn ;;
    esac

    MODE=$(cat "$HOME/.local/state/waybar-mode" 2>/dev/null)
    if [ "$MODE" = "single-dp2" ]; then
      exec ${pkgs.waybar}/bin/waybar -c "$(ports "$CFG/config-single-dp2")"
    elif [ "$MODE" = "portrait" ] && [ -e "$CFG/config-surface-portrait" ]; then
      exec ${pkgs.waybar}/bin/waybar -c "$CFG/config-surface-portrait"
    else
      exec ${pkgs.waybar}/bin/waybar -c "$(ports "${config.xdg.configFile."waybar/config-main".source}")"
    fi
  '';

in
{
  imports = [
    ./battery.nix
    ./clock.nix
    ./bluetooth.nix
    ./netstatus.nix
    ./fleet.nix
    ./sync.nix
    ./volume.nix
    ./weather.nix
    ./sqlch.nix
    ./lix-logout.nix
    ./ember-mug.nix
    ./jbl-speaker.nix
    ./kdeconnect.nix
    ./tether.nix
    ./niri-workspace.nix
    ./notification.nix
  ];

  programs.waybar = {
    enable = true;
    systemd.enable = true;
    settings = {
      # ── Desktop Bars ──────────────────────────────────────────────────
      # Desktop splits the surface's single bar across the two monitors:
      # media/connectivity on the left screen, the rest on the right.
      leftBar = lib.mkIf isDesktop (pills // {
        name = "top-left";
        layer = "top";
        position = "top";
        output = monitorLeft;
        height = desktopBarThickness;
        modules-left   = [ ];
        modules-center = [ ];
        modules-right  = statusRight;
      });

      # Desktop has no battery module (charge is an eww widget).
      rightBar = lib.mkIf isDesktop {
        name = "right";
        layer = "top";
        position = "top";
        output = monitorRight;
        height = desktopBarThickness;
        # Weather follows the workspace indicator on the fixed left edge; the
        # clock stays alone in modules-center so its width swings just re-centre it.
        modules-left   = [ "custom/niri-workspace" "custom/weather" ];
        modules-center = [ "custom/clock" ];
        # The bell lives in the left bar's audio pill, beside volume.
        modules-right  = [ ];
      };

      # ── TV Bar (HDMI-A-1 — 65" Samsung 4K, scale 3.0 handled by niri) ──
      tvTopBar = lib.mkIf isDesktop ({
        inherit (pills) "group/pill-conn" "group/pill-audio";
        name = "tv-top";
        layer = "top";
        position = "top";
        output = "HDMI-A-1";
        height = tvBarThickness;
        # See leftBar above — weather follows the workspace indicator, clock
        # stays alone in modules-center.
        modules-left   = [ "custom/niri-workspace" "custom/weather" "custom/launch-ghostty" ];
        modules-center = [ "custom/clock" ];
        # No sys pill: fleet/sync/kdeconnect aren't configured on this bar.
        modules-right  = [ "custom/sqlch" "group/pill-conn" "group/pill-audio" ];
        "custom/clock"       = config.programs.waybar.settings.rightBar."custom/clock" or {};
        "custom/weather"     = config.programs.waybar.settings.rightBar."custom/weather" or {};
        "custom/volume"      = config.programs.waybar.settings.leftBar."custom/volume" or {};
        "custom/sqlch"       = config.programs.waybar.settings.leftBar."custom/sqlch" or {};
        # Mouse-clickable terminal: niri keybinds don't survive the wayvnc
        # modifier-desync over VNC, but the pointer path does.
        "custom/launch-ghostty" = {
          format = "";
          on-click = "ghostty";
          tooltip-format = "Terminal (ghostty)";
        };
      });

      # ── Surface Bars ──────────────────────────────────────────────────
      surfaceTopBar = lib.mkIf (!isDesktop) (pills // {
        name = "surface-top";
        layer = "top";
        position = "top";
        output = "eDP-1";
        height = surfaceBarThickness;
        # See leftBar above — weather follows the workspace indicator, clock
        # stays alone in modules-center. Battery leads the row (surface only —
        # desktop's charge readout is an eww widget instead, it has no battery here).
        modules-left   = [ "custom/battery" "custom/niri-workspace" "custom/weather" ];
        modules-center = [ "custom/clock" ];
        modules-right  = statusRight;
      });

    };
  };

  xdg.configFile."waybar/config-main".text = builtins.toJSON (
    builtins.filter (b: b != {}) [
      (config.programs.waybar.settings.leftBar or {})
      (config.programs.waybar.settings.rightBar or {})
      (config.programs.waybar.settings.tvTopBar or {})
      (config.programs.waybar.settings.surfaceTopBar or {})
    ]
  );

  # The right monitor alone (streaming, or Mod+Ctrl+S): one bar carrying both screens' modules.
  xdg.configFile."waybar/config-single-dp2" = lib.mkIf isDesktop {
    text = builtins.toJSON [
      ({
        name = "single-desktop";
        layer = "top";
        position = "top";
        output = monitorRight;
        height = desktopBarThickness;
        modules-left   = [ "custom/niri-workspace" "custom/weather" ];
        modules-center = [ "custom/clock" ];
        modules-right  = statusRight;
      }
      // pills
      // lib.genAttrs [ "custom/niri-workspace" "custom/weather" "custom/clock" ]
           (m: config.programs.waybar.settings.rightBar.${m} or {})
      // lib.genAttrs ([ "custom/sqlch" ] ++ pillMods)
           (m: config.programs.waybar.settings.leftBar.${m} or {}))
    ];
  };

  # Portrait is 912px wide: split surface-top's modules over two stacked bars.
  xdg.configFile."waybar/config-surface-portrait" = lib.mkIf (!isDesktop) {
    text =
      let
        s = config.programs.waybar.settings.surfaceTopBar;
        pick = mods: lib.genAttrs mods (m: s.${m} or {});
        base = { layer = "top"; position = "top"; output = "eDP-1"; height = surfaceBarThickness; };
        topLeft = [ "custom/battery" "custom/niri-workspace" ];
        topRight = [ "group/pill-conn" "group/pill-sys" ];
        botLeft = [ "custom/weather" "group/pill-audio" ];
        topPillMods = pills."group/pill-conn".modules ++ pills."group/pill-sys".modules;
        botPillMods = pills."group/pill-audio".modules;
      in builtins.toJSON [
        (base // {
          name = "surface-portrait-top";
          modules-left = topLeft;
          modules-center = [ "custom/clock" ];
          modules-right = topRight;
        } // { inherit (pills) "group/pill-conn" "group/pill-sys"; } // pick (topLeft ++ [ "custom/clock" ] ++ topPillMods))
        (base // {
          name = "surface-portrait-bottom";
          modules-left = botLeft;
          modules-center = [ ];
          modules-right = [ "custom/sqlch" ];
        } // { inherit (pills) "group/pill-audio"; } // pick ([ "custom/weather" "custom/sqlch" ] ++ botPillMods))
      ];
  };

  # ── Systemd Service Overrides ─────────────────────────────────────
  systemd.user.services.waybar = {
    Unit = {
      Description = lib.mkForce "Waybar status bar";
      After = [ "graphical-session.target" ];
      PartOf = [ "graphical-session.target" ];
    };
    Service = {
      Environment = [
        "PATH=${pkgs.lib.makeBinPath [
          pkgs.bash
          pkgs.bluez
          (import ../rofi/menu.nix { inherit pkgs; })
          pkgs.coreutils
          pkgs.procps
          pkgs.util-linux
          pkgs.jq
          pkgs.python3
          pkgs.gnused
          pkgs.gawk
          pkgs.gnugrep
          pkgs.findutils
        ]}:${config.home.homeDirectory}/.config/waybar/scripts:${config.home.homeDirectory}/.nix-profile/bin:/etc/profiles/per-user/${config.home.username}/bin:/run/current-system/sw/bin:/run/wrappers/bin"
        "XDG_CURRENT_DESKTOP=niri"
        "XDG_SESSION_TYPE=wayland"
        "GIO_USE_VFS=local"
        "G_MESSAGES_DEBUG=none"
        "DCONF_PROFILE=/dev/null"
      ];
      ExecStart = lib.mkForce "${waybarLauncher}";
      ExecStopPost = "${config.lib.session.crashToast "waybar"}";
      Restart = "on-failure";
      RestartSec = 2;
    };
  };

  systemd.user.services.waybar-orient = lib.mkIf (!isDesktop) {
    Unit = config.lib.session.unit { wayland = false; } {
      Description = "Switch waybar layout on screen rotation";
    };
    Service = {
      Type = "simple";
      Environment = [ "PATH=${lib.makeBinPath [ pkgs.bash pkgs.coreutils pkgs.jq pkgs.systemd pkgs.eww (import ../session/scripts.nix { inherit pkgs lib; }).tabletShell ]}:/run/current-system/sw/bin" ];
      ExecStart = "${pkgs.bash}/bin/bash ${./scripts/waybar-orient.sh}";
      Restart = "on-failure";
      RestartSec = "3s";
    };
    Install.WantedBy = [ "graphical-session.target" ];
  };

  # ── File Resources ────────────────────────────────────────────────
  # Shared read-only snark pool: `<module>.<state>[]` arrays, picked with `shuf`
  # by battery.sh/netstatus.sh/protonvpn-status.sh. Separate from
  # niri-workspace-snark.json (writable per-workspace-tooltip pool, seeded once,
  # deterministic csum pick — see home/waybar/niri-workspace.nix).
  xdg.configFile."waybar/snark.json".source = ./snark.json;
  xdg.configFile."waybar/scripts" = {
    source = ./scripts;
    recursive = true;
  };
  xdg.configFile."systemd/user/waybar.service.d/session-guard.conf".text = ''
    [Unit]
    ConditionEnvironment=XDG_CURRENT_DESKTOP=niri
  '';

  # Waybar stays down while the cover is detached (the eww tablet strip is the
  # bar then), unless the strip failed to come up. ExecCondition exit 1 is a
  # silent skip, so waybar-orient's `restart` on rotation cannot resurrect it.
  xdg.configFile."systemd/user/waybar.service.d/cover-guard.conf" = lib.mkIf (!isDesktop) {
    text = ''
      [Service]
      ExecCondition=/bin/sh -c '! { grep -qx detached %t/surface-cover 2>/dev/null && [ ! -e %t/tablet-strip-failed ]; }'
    '';
  };

  # ── Module Enablement ─────────────────────────────────────────────
  waybar = {
    battery.enable = true;
    clock.enable = true;
    bluetooth.enable = true;
    netstatus.enable = true;
    fleet.enable = true;
    sync.enable = true;
    volume.enable = true;
    weather.enable = true;
    sqlch.enable = true;
    lixLogout.enable = true;
    emberMug.enable = true;
    jblSpeaker.enable = true;
    kdeconnect.enable = true;
    tether.enable = true;
  };
}
