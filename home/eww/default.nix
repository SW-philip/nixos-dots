{ config, osConfig, pkgs, lib, inventory, ... }:

let
  isDesktop = config.myConfig.isDesktop;
  hasTouch  = config.myConfig.hasTouch;
  scriptDir = "${config.home.homeDirectory}/.config/eww/scripts";
  connector = if isDesktop then "DP-2" else "eDP-1";
  scripts   = [ "context" "vitals" "storage" "boot" "snark"
                "purity" "net" "bt" "power" "mug" "myln" "launcher-favs" "sparkle-picks" "feed" ];

  # tablet/osk feeds: inotify on the Type Cover state file and squeekboard's
  # D-Bus signals, instead of a bash loop forking every 1 s / 0.5 s.
  feedPython = pkgs.python3.withPackages (ps: [ ps.dbus-fast ps.inotify-simple ]);
  surfaceFeed = pkgs.writeShellScript "eww-surface-feed" ''
    exec ${feedPython}/bin/python3 ${./scripts/surface_feed.py} "$@"
  '';

  # Nix-baked defaults for the eww panel edge config -- only take effect the
  # first time a host boots this config, via the copy-iff-absent activation
  # block below. Once `eww-panel-edge` has been run once for a slot, its
  # state file is the source of truth and these defaults are never consulted
  # again for that slot, rebuild or not.
  #
  # Surface defaults to a left-docked wing: NiriBridge's cross-machine
  # pointer-capture boundary is also on the right edge of surface's screen
  # (home/niri-bridge's per-host config, edge = "right"), and the two
  # right-edge hover/capture zones fought each other.
  wingEdge     = if isDesktop then "right" else "left";
  wingEdgeTv   = "right";
  ledgerEdge   = "bottom";
  ledgerEdgeTv = "bottom";

  wingEdgeSeed     = pkgs.writeText "eww-panel-edge-wing-seed" wingEdge;
  wingEdgeTvSeed   = pkgs.writeText "eww-panel-edge-wing-tv-seed" wingEdgeTv;
  ledgerEdgeSeed   = pkgs.writeText "eww-panel-edge-ledger-seed" ledgerEdge;
  ledgerEdgeTvSeed = pkgs.writeText "eww-panel-edge-ledger-tv-seed" ledgerEdgeTv;

  panelEdgeBin = pkgs.writeShellScriptBin "eww-panel-edge" ''
    export PATH="${lib.makeBinPath [ pkgs.eww pkgs.coreutils ]}:$PATH"
    exec ${pkgs.bash}/bin/bash ${./scripts/panel-edge.sh} "$@"
  '';

  panelStepBin = pkgs.writeShellScriptBin "eww-panel-step" ''
    export PATH="${lib.makeBinPath [ pkgs.eww pkgs.coreutils pkgs.jq pkgs.niri ]}:$PATH"
    ${if isDesktop then ''
      # the right monitor's connector follows its cable (lib/monitors.nix)
      EWW_PANEL_DEFAULT_SCREEN=$(${(import ../../lib/monitors.nix { inherit pkgs; }).port}/bin/monitor-port right) \
        || EWW_PANEL_DEFAULT_SCREEN="${connector}"
      export EWW_PANEL_DEFAULT_SCREEN
    '' else ''
      export EWW_PANEL_DEFAULT_SCREEN="${connector}"
    ''}
    export EWW_PANEL_EDGE_BIN="${panelEdgeBin}/bin/eww-panel-edge"
    exec ${pkgs.bash}/bin/bash ${./scripts/panel-step.sh} "$@"
  '';

  tabletPath = lib.makeBinPath [
    pkgs.coreutils pkgs.gawk pkgs.gnugrep pkgs.jq pkgs.niri pkgs.wireplumber
    pkgs.brightnessctl pkgs.networkmanager pkgs.bluez pkgs.power-profiles-daemon
    pkgs.swaynotificationcenter pkgs.systemd pkgs.eww pkgs.sqlch
  ];
  tabletStateBin = pkgs.writeShellScriptBin "tablet-state" ''
    export PATH="${tabletPath}:/run/current-system/sw/bin"
    exec ${pkgs.bash}/bin/bash ${./scripts/tablet-state.sh} "$@"
  '';
  # tabletActBin replaces PATH, so waybar-sqlch's `env python3` shebang can't resolve; stdlib-only script
  tabletSqlchStep = pkgs.writeShellScript "tablet-sqlch-step" ''
    exec ${pkgs.python3}/bin/python3 ${../waybar/scripts/waybar-sqlch} "$@"
  '';
  tabletActBin = pkgs.writeShellScriptBin "tablet-act" ''
    export PATH="${tabletPath}:/run/current-system/sw/bin"
    export TABLET_EWW=${pkgs.eww}/bin/eww
    export TABLET_TOGGLE_OSK=${nirScripts.toggleOsk}/bin/toggle-osk
    export TABLET_SURFACE_MODE=${nirScripts.surfaceMode}/bin/surface-mode
    export TABLET_SQLCH_STEP=${tabletSqlchStep}
    export TABLET_LAUNCHER=${nirScripts.launcher}/bin/launcher
    export TABLET_NOTIF_TOGGLE=${notifCenterToggleBin}/bin/notif-center-toggle
    exec ${pkgs.bash}/bin/bash ${./scripts/tablet-act.sh} "$@"
  '';
  tabletGesturesBin = pkgs.writeShellScriptBin "tablet-gestures" ''
    export PATH="${tabletPath}:/run/current-system/sw/bin"
    export GESTURES_LISGD=${pkgs.lisgd}/bin/lisgd
    export GESTURES_ACT=${tabletActBin}/bin/tablet-act
    exec ${pkgs.bash}/bin/bash ${./scripts/tablet-gestures.sh} "$@"
  '';

  # The notif_* scripts are each copied to the store on their own, so the shared module needs its own path entry.
  notifSearchLib = pkgs.linkFarm "notif-search-lib" [ { name = "notif_search.py"; path = ./scripts/notif_search.py; } ];

  notifFeed = pkgs.writeShellScript "notif-feed" ''
    export NOTIF_INOTIFYWAIT=${pkgs.inotify-tools}/bin/inotifywait
    exec ${pkgs.bash}/bin/bash ${./scripts/notif-feed.sh} "$@"
  '';

  # busctl/systemctl (systemd) drive swaync's dismiss/clear and the daemon's USR1; the monitor itself is pure dbus-fast.
  notifHistoryBin = pkgs.writeShellScriptBin "notif-history" ''
    export PATH="${lib.makeBinPath [ pkgs.systemd ]}:$PATH"
    export PYTHONPATH="${notifSearchLib}"
    exec ${feedPython}/bin/python3 ${./scripts/notif_history.py} "$@"
  '';

  # swaync's action commands call bare profile/system tools (quantum-bt-toggle, drmis, ghostty...), hence the extra PATH tails.
  notifControlsBin = pkgs.writeShellScriptBin "notif-controls" ''
    export PATH="${lib.makeBinPath [ pkgs.coreutils pkgs.gnugrep pkgs.networkmanager pkgs.systemd pkgs.wireplumber pkgs.brightnessctl pkgs.swaynotificationcenter pkgs.power-profiles-daemon ]}:${config.home.profileDirectory}/bin:/run/current-system/sw/bin"
    export NOTIF_SWAYNC_CONFIG=${config.xdg.configFile."swaync/config.json".source}
    export PYTHONPATH="${notifSearchLib}"
    exec ${pkgs.python3}/bin/python3 ${./scripts/notif_controls.py} "$@"
  '';

  notifCenterToggleBin = pkgs.writeShellScriptBin "notif-center-toggle" ''
    export PATH="${lib.makeBinPath [ pkgs.coreutils pkgs.gnugrep ]}:$PATH"
    export EWW=${pkgs.eww}/bin/eww
    export SYSTEMCTL=${pkgs.systemd}/bin/systemctl
    export NIRI=${pkgs.niri}/bin/niri
    export JQ=${pkgs.jq}/bin/jq
    export NOTIF_HISTORY_BIN=${notifHistoryBin}/bin/notif-history
    exec ${pkgs.bash}/bin/bash ${./scripts/notif-center-toggle.sh} "$@"
  '';

  nirScripts = import ../session/scripts.nix { inherit pkgs lib; };
  sessionActionsForEww = import ../session/session-actions.nix { inherit pkgs lib config inventory; };

  # The yuck ships several literal placeholder tokens (SCRIPTS, :monitor N,
  # EWW, plus a handful of eww-daemon-specific command tokens below) —
  # --replace-fail is a global replace that fails the build if a token is
  # absent, so a rename can't ship unresolved.
  #
  # TABLET_FEED/OSK_FEED are idle `sleep infinity` on desktop (no Type Cover and
  # no squeekboard, so both stay at their initial false) and the event-driven
  # surface feed elsewhere.
  #
  # UNIREMOTE_TOGGLE/MOONLIGHT_TOGGLE substitute to an inert
  # `true` on desktop: the buttons that use them are `:visible {!is_desktop}`
  # (surface-only), but an unconditional substitution here would still pull
  # uniremote/moonlight-qt into desktop's closure via this derivation.
  yuck = pkgs.runCommand "eww.yuck" { } ''
    substitute ${./eww.yuck} $out \
      --replace-fail 'SCRIPTS' '${scriptDir}' \
      --replace-fail ':monitor 0' ':monitor "${connector}"' \
      --replace-fail ':monitor 1' ':monitor "HDMI-A-1"' \
      --replace-fail '(defvar is_desktop false)' '(defvar is_desktop ${lib.boolToString isDesktop})' \
      --replace-fail 'NOTIF_CONTROLS' '${notifControlsBin}/bin/notif-controls' \
      --replace-fail 'NOTIF_HISTORY' '${notifHistoryBin}/bin/notif-history' \
      --replace-fail 'EWW' '${pkgs.eww}/bin/eww' \
      --replace-fail 'TABLET_FEED' '${if hasTouch then "${surfaceFeed} tablet" else "sleep infinity"}' \
      --replace-fail 'OSK_FEED' '${if hasTouch then "${surfaceFeed} osk" else "sleep infinity"}' \
      --replace-fail 'TABLET_STATE' '${if hasTouch then "${tabletStateBin}/bin/tablet-state" else "true"}' \
      --replace-fail 'TABLET_ACT' '${if hasTouch then "${tabletActBin}/bin/tablet-act" else "true"}' \
      --replace-fail 'UNIREMOTE_TOGGLE' '${if isDesktop then "true" else sessionActionsForEww.uniremoteToggle}' \
      --replace-fail 'MOONLIGHT_TOGGLE' '${if isDesktop then "true" else sessionActionsForEww.moonlightToggle}' \
      --replace-fail 'LIX_LOGOUT_TOGGLE' '${pkgs.lix-logout}/bin/lix-logout-toggle' \
      --replace-fail 'SETTINGS_BIN' '${pkgs.util-linux}/bin/setsid -f ${config.home.profileDirectory}/bin/settings' \
      --replace-fail 'NIRI_BIN' '${pkgs.niri}/bin/niri' \
      --replace-fail 'LAUNCHER_BIN' '${nirScripts.launcher}/bin/launcher'
  '';
in
{
  home.packages = [ pkgs.eww panelEdgeBin panelStepBin notifHistoryBin notifControlsBin notifCenterToggleBin ]
    ++ lib.optionals hasTouch [ tabletStateBin tabletActBin tabletGesturesBin nirScripts.tabletShell ];

  xdg.configFile = lib.mkMerge [
    { "eww/eww.yuck".source = yuck; }
    { "eww/eww.scss".source = ./eww.scss; }
    (lib.listToAttrs (map (s: {
      name = "eww/scripts/${s}.sh";
      value = { source = ./scripts/${s}.sh; executable = true; };
    }) scripts))
    # eww.service's PATH is not the profile PATH: bake in the absolute inotifywait
    { "eww/scripts/notif-feed.sh" = { source = notifFeed; executable = true; }; }
  ];

  # colors.scss and status-snark.json are seeded copy-iff-absent, not xdg-managed:
  # drmis (Task 7) rewrites the deployed colors.scss per theme via shutil.copy2,
  # which can't write through a read-only HM store symlink (same reason
  # home/niri/swaync doesn't xdg-manage style.css). eww.scss @imports colors,
  # so grass hard-errors and the panel renders unstyled if the baseline is missing.
  home.activation.ewwColorsSeed = lib.hm.dag.entryAfter [ "writeBoundary" ] ''
    _dst="${config.home.homeDirectory}/.config/eww/colors.scss"
    if [ ! -e "$_dst" ]; then
      $DRY_RUN_CMD mkdir -p "$(dirname "$_dst")"
      $DRY_RUN_CMD cp ${./colors.scss} "$_dst"
      $DRY_RUN_CMD chmod u+w "$_dst"
    fi
  '';

  home.activation.ewwSnarkSeed = lib.hm.dag.entryAfter [ "writeBoundary" ] ''
    _dst="${config.home.homeDirectory}/.local/share/eww/status-snark.json"
    if [ ! -e "$_dst" ]; then
      $DRY_RUN_CMD mkdir -p "$(dirname "$_dst")"
      $DRY_RUN_CMD cp ${./status-snark.json} "$_dst"
      $DRY_RUN_CMD chmod u+w "$_dst"
    fi
  '';

  home.activation.ewwLauncherFavsSeed = lib.hm.dag.entryAfter [ "writeBoundary" ] ''
    _dst="${config.home.homeDirectory}/.local/share/eww/launcher-favs.json"
    if [ ! -e "$_dst" ]; then
      $DRY_RUN_CMD mkdir -p "$(dirname "$_dst")"
      $DRY_RUN_CMD cp ${./launcher-favs.json} "$_dst"
      $DRY_RUN_CMD chmod u+w "$_dst"
    fi
  '';

  home.activation.ewwPanelEdgeSeed = lib.hm.dag.entryAfter [ "writeBoundary" ] ''
    _state="${config.home.homeDirectory}/.local/state"
    $DRY_RUN_CMD mkdir -p "$_state"
    if [ ! -e "$_state/eww-panel-edge-wing" ]; then
      $DRY_RUN_CMD cp ${wingEdgeSeed} "$_state/eww-panel-edge-wing"
      $DRY_RUN_CMD chmod u+w "$_state/eww-panel-edge-wing"
    fi
    if [ ! -e "$_state/eww-panel-edge-wing-tv" ]; then
      $DRY_RUN_CMD cp ${wingEdgeTvSeed} "$_state/eww-panel-edge-wing-tv"
      $DRY_RUN_CMD chmod u+w "$_state/eww-panel-edge-wing-tv"
    fi
    if [ ! -e "$_state/eww-panel-edge-ledger" ]; then
      $DRY_RUN_CMD cp ${ledgerEdgeSeed} "$_state/eww-panel-edge-ledger"
      $DRY_RUN_CMD chmod u+w "$_state/eww-panel-edge-ledger"
    fi
    if [ ! -e "$_state/eww-panel-edge-ledger-tv" ]; then
      $DRY_RUN_CMD cp ${ledgerEdgeTvSeed} "$_state/eww-panel-edge-ledger-tv"
      $DRY_RUN_CMD chmod u+w "$_state/eww-panel-edge-ledger-tv"
    fi
  '';

  # Edge swipes only exist while the Type Cover is detached: squeekboard.service
  # runs exactly then, same binding as surface-osk-gesture in profiles/surface-tablet.nix.
  systemd.user.services.tablet-gestures = lib.mkIf hasTouch {
    Unit = {
      Description = "Touchscreen edge swipes for the tablet shell";
      PartOf = [ "squeekboard.service" ];
      After = [ "squeekboard.service" ];
      # Every action is a niri one; Pinnacle has its own edge swipes.
      ConditionEnvironment = "XDG_CURRENT_DESKTOP=niri";
    };
    Service = {
      Type = "simple";
      ExecStart = "${tabletGesturesBin}/bin/tablet-gestures";
      Restart = "on-failure";
      RestartSec = "3s";
    };
    Install.WantedBy = [ "squeekboard.service" ];
  };

  systemd.user.services.notif-history = {
    Unit = config.lib.session.unit { wayland = true; } {
      Description = "Notification history for the eww notif-center";
    };
    Service = {
      ExecStart = "${notifHistoryBin}/bin/notif-history run";
      Restart = "on-failure";
      RestartSec = "3s";
    };
    Install.WantedBy = [ "graphical-session.target" ];
  };

  systemd.user.services.eww = {
    Unit = config.lib.session.unit { wayland = true; } {
      Description = "eww status window daemon";
      # nrs that only edits the yuck/scss must actually restart the daemon —
      # the stats sidebar is gone (Phase C), so there is no fallback panel.
      X-Restart-Triggers = [ "${yuck}" "${./eww.scss}" ];
    };
    Service = {
      ExecStart = "${pkgs.eww}/bin/eww daemon --no-daemonize";
      # eww's built-in sysinfo refresh statfs()es every mount on a loop, even
      # with no EWW_* variable in the yuck. An NFS automount whose server is
      # unreachable (boot before tailscale, away from home) blocks that call
      # ~10 s per mount, stalling the daemon past ExecStartPost's `eww open`
      # until the start timeout kills it and Restart= loops.
      # Derived from the host's network mounts, never hardcoded: on desktop
      # /srv/game-saves is a plain dir on the vault, and masking it gave eww a
      # private namespace that pinned the vault mount after a host-side umount.
      InaccessiblePaths = lib.mapAttrsToList (p: _: "-${p}")
        (lib.filterAttrs (_: fs: lib.elem fs.fsType [ "nfs" "nfs4" "cifs" "fuse.sshfs" ])
          osConfig.fileSystems);
      # The window must be open at daemon start: the revealer inside it (not
      # `eww open`) does the show/hide. Poll for the control socket first —
      # ExecStartPost races the daemon's socket bind and a failed open here
      # exits 0, so Restart=on-failure won't catch it.
      ExecStartPost = pkgs.writeShellScript "eww-open" ''
        for _ in $(${pkgs.coreutils}/bin/seq 1 50); do
          ${pkgs.eww}/bin/eww ping >/dev/null 2>&1 && break
          ${pkgs.coreutils}/bin/sleep 0.1
        done

        # Opens the window matching this slot's state file, falling back to
        # $3 (the Nix default) if the file is missing or its content isn't
        # one of $4's legal values (hand-edited, corrupted, etc).
        open_slot() {
          local slot="$1" prefix="$2" default="$3" valid="$4"
          local state_file="$HOME/.local/state/eww-panel-edge-$slot"
          local edge
          edge="$(cat "$state_file" 2>/dev/null || true)"
          case " $valid " in
            *" $edge "*) ;;
            *) edge="$default" ;;
          esac
          ${pkgs.eww}/bin/eww open "$prefix-$edge" || true
        }

        open_slot wing status "${wingEdge}" "left right"
        ${lib.optionalString isDesktop ''open_slot wing-tv status-tv "${wingEdgeTv}" "left right"''}
        open_slot ledger ledger "${ledgerEdge}" "top bottom"
        ${lib.optionalString isDesktop ''open_slot ledger-tv ledger-tv "${ledgerEdgeTv}" "top bottom"''}
        ${lib.optionalString hasTouch "${nirScripts.tabletShell}/bin/tablet-shell || true"}
      '';
      ExecReload = "${pkgs.eww}/bin/eww reload";
      ExecStopPost = "${config.lib.session.crashToast "eww"}";
      # "Eww server already running" exits 0, which on-failure never retries.
      Restart = "always";
      RestartSec = "2s";
    };
    Install.WantedBy = [ "graphical-session.target" ];
  };
}
