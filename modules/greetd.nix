{ config, lib, pkgs, inputs, ... }:
{
  options.greetd.greeting = lib.mkOption {
    type    = lib.types.str;
    default = "Welcome.";
  };

  options.greetd.pinnedSessions = lib.mkOption {
    type = lib.types.attrsOf lib.types.str;
    default = { };
    example = { ghost = "pinnacle"; };
    description = "user -> session id: the greeter locks that user to that session.";
  };

  options.greetd.hiddenUsers = lib.mkOption {
    type = lib.types.listOf lib.types.str;
    default = [ ];
    description = "Accounts the greeter leaves out, such as one with no password.";
  };

  options.greetd.defaultSession = lib.mkOption {
    type    = lib.types.str;
    default = "niri";
    description = "Session id the greeter pre-selects for users without a pin.";
  };

  options.greetd.passwordHint = lib.mkOption {
    type    = lib.types.str;
    default = "";
    description = "Placeholder in the greeter's empty password box.";
  };

  options.greetd.tvOutput = lib.mkOption {
    type    = lib.types.nullOr lib.types.str;
    default = null;
    description = "Connector of a 4K TV the greeter scales to 3, so GTK4 renders at couch-readable size.";
  };

  config =
    let
      home = config.users.users.${config.myConfig.user}.home;
      forecast = "${home}/.cache/weather_forecast_cache.json";
      nvidia = config.hardware.nvidia.enabled;
      # The Surface panel is HiDPI but the greeter's outputs stay at scale 1 (GDK_SCALE
      # only supersamples, it doesn't enlarge). So pass a real UI multiplier that
      # scales the greeter's logical sizes. Desktop stays 1x.
      # A touch host needs squeekboard, which sizes its keys by the output scale:
      # there sway scales the panel and the greeter draws at 1.
      touch = config.myConfig.hasTouch;
      uiScale = if config.myConfig.hiDpi && !touch then "2" else "1";
      # --scale sizes the cursor; the pills/text/power cluster gets its own smaller
      # multiplier (--field-scale). The mark is a share of the screen's height.
      fieldScale = "1";
      # Outputs are scale 1, so the pointer stays at the ~24px default while the
      # rest of the greeter is scaled up — tiny on the HiDPI Surface panel. Enlarge it
      # to track uiScale (sway's `seat xcursor_theme` below takes the size).
      cursorSize = if config.myConfig.hiDpi && !touch then "64" else "32";
      # XCURSOR_SIZE alone does nothing without a real Xcursor theme on XCURSOR_PATH —
      # otherwise wlroots draws its fixed-size built-in pointer (the "tiny cursor").
      # Point the greeter at the same posys theme the niri session uses; the theme
      # dir is share/icons/<name>, so XCURSOR_PATH is the share/icons parent.
      posysCursor = inputs.posys-cursor.packages.${pkgs.stdenv.hostPlatform.system}.default;
      # Surface is battery-bound, so its greeter suspends after 5 min idle;
      # desktop stays awake. The greeter session is active on seat0, so
      # polkit's allow_active grants systemctl suspend with no auth prompt.
      suspendIdle = lib.optionalString config.myConfig.onBattery
        "timeout 300 '${pkgs.systemd}/bin/systemctl suspend' ";
      # Authoritative session list: every module that registers a wayland/x
      # session (niri, mango, …) lands in sessionData.desktops. The greeter's
      # default /run/current-system/sw/share dirs aren't populated under greetd,
      # so point it here directly — new sessions then appear with no greeter change.
      sessionsDir = "${config.services.displayManager.sessionData.desktops}/share/wayland-sessions";
      # The greeter session: idle blanking, the desktop TV's scale-3 workaround,
      # cursor env, the NVIDIA workarounds, and systemd-cat journaling. sway has no
      # idle blanking in a bare config, so swayidle (idle-notify) + wlopm (real
      # DPMS, cuts the backlight) blank the login screen.
      greeterSession = pkgs.writeShellScript "greeter-session" ''
        ${lib.optionalString touch "${pkgs.dbus}/bin/dbus-run-session -- ${import ./greeter-keyboard.nix { inherit pkgs; }} &"}
        # -d logs every timeout/resume trigger + command it runs to the
        # greeter's systemd-cat stream (journalctl -t greeter) — otherwise a
        # successful wlopm call is silent and there's no way to tell "resume
        # never fired" from "resume fired, wlopm just didn't turn it back on".
        ${pkgs.swayidle}/bin/swayidle -d -w \
          timeout 120 '${pkgs.wlopm}/bin/wlopm --off "*"' \
          resume     '${pkgs.wlopm}/bin/wlopm --on  "*"' \
          ${suspendIdle}&
        ${lib.optionalString (config.greetd.tvOutput != null) ''
          # wlr-randr uses wlr_output_management_v1; exits silently if not connected.
          ${pkgs.wlr-randr}/bin/wlr-randr --output ${config.greetd.tvOutput} --scale 3 2>/dev/null || true
        ''}        ${lib.getExe pkgs.greeter} --scale ${uiScale} --field-scale ${fieldScale} \
          --palette theme ${lib.optionalString touch "--windowed"} \
          --sessions-dir ${sessionsDir} --default-user ${config.myConfig.user} \
          --default-session ${config.greetd.defaultSession} \
          ${lib.optionalString (config.greetd.passwordHint != "") "--password-hint ${lib.escapeShellArg config.greetd.passwordHint}"} \
          ${lib.concatStringsSep " " (lib.mapAttrsToList (u: id: "--pin-session ${u}=${id}") config.greetd.pinnedSessions)} \
          ${lib.concatMapStringsSep " " (u: "--hide-user ${u}") config.greetd.hiddenUsers}
      '';
      # Kiosk sway: no bar, no xwayland, the greeter is the only client. When the
      # greeter exits (successful login) sway must exit too, or greetd never
      # starts the user session.
      swayConfig = pkgs.writeText "greeter-sway.conf" ''
        xwayland disable
        default_border none
        seat * xcursor_theme posys_cursor_scalable ${cursorSize}
        ${lib.optionalString touch "output * scale 2"}
        exec ${pkgs.runtimeShell} -c '${greeterSession}; ${pkgs.sway}/bin/swaymsg exit'
      '';
      greeterLaunch = pkgs.writeShellScript "greeter-launch" ''
        export XCURSOR_THEME=posys_cursor_scalable
        export XCURSOR_PATH=${posysCursor}/share/icons
        export XCURSOR_SIZE=${cursorSize}
        ${lib.optionalString nvidia ''
          # NVIDIA multi-head: atomic DRM commits time out (~40s per connector) when
          # more than one monitor is connected, causing the compositor to spin until
          # greetd kills it. Legacy drmModeSetCrtc per-connector is reliable.
          export WLR_DRM_NO_ATOMIC=1
        ''}        # greetd hands this script the bare login VT as stderr, so sway's
        # wlroots startup logs and the greeter's output print onto the
        # handover screen before sway grabs DRM. systemd-cat routes both to
        # the journal (journalctl -t greeter) instead — sway opens
        # DRM via libseat/logind, not stdio, so redirecting stderr is harmless.
        # --unsupported-gpu: sway refuses the proprietary NVIDIA driver without it.
        exec ${pkgs.systemd}/bin/systemd-cat -t greeter \
          ${pkgs.sway}/bin/sway ${lib.optionalString nvidia "--unsupported-gpu "}-c ${swayConfig}
      '';
    in
    {
      # world-writable so drmis (running as the login user) can update them
      systemd.tmpfiles.rules = [
        "d /run/greeter 0755 greeter greeter -"
        "f /run/greeter/palette.sh 0666 greeter greeter -"
      ];

      # Persist the active theme across reboots: /run is tmpfs (wiped on boot),
      # but drmis also writes the palette to ~/.config/waybar/palette.sh in /home
      # (a separate btrfs subvol that survives the impermanence root rollback).
      # Seed /run/greeter/palette.sh from there before greetd starts, so the very
      # first login screen after boot already shows the last-applied theme.
      systemd.services.greeter-palette-seed = {
        description = "Seed the greeter palette from the last-applied theme";
        wantedBy = [ "multi-user.target" ];
        before   = [ "greetd.service" ];
        after    = [ "systemd-tmpfiles-setup.service" "local-fs.target" ];
        unitConfig.ConditionPathExists = "${home}/.config/waybar/palette.sh";
        serviceConfig = {
          Type = "oneshot";
          RemainAfterExit = true;
          ExecStart = "${pkgs.coreutils}/bin/install -m0666 -o greeter -g greeter "
            + "${home}/.config/waybar/palette.sh /run/greeter/palette.sh";
        };
      };

      # The bar's saved forecast, for the login screen's weather line. Copied at boot
      # and whenever it changes; 0600 because it holds the location.
      systemd.services.greeter-weather = {
        description = "Copy the saved forecast to the greeter";
        wantedBy = [ "multi-user.target" ];
        before   = [ "greetd.service" ];
        after    = [ "systemd-tmpfiles-setup.service" "local-fs.target" ];
        unitConfig.ConditionPathExists = forecast;
        serviceConfig = {
          Type = "oneshot";
          ExecStart = "${pkgs.coreutils}/bin/install -m0600 -o greeter -g greeter "
            + "${forecast} /run/greeter/weather.json";
        };
      };
      systemd.paths.greeter-weather = {
        wantedBy = [ "multi-user.target" ];
        pathConfig.PathChanged = forecast;
      };

      # greetd re-execs its own binary for every session worker, and the greetd
      # that is running predates any switch (restartIfChanged = false). Once a
      # GC sweeps its store path, the next logout's greeter exec fails with
      # ENOENT and the screen stays black. Root the running binary and greeter.
      systemd.services.greetd.serviceConfig.ExecStartPre =
        let running = pkgs.writeText "greetd-running" "${config.services.greetd.package} ${greeterLaunch}";
        in "${pkgs.coreutils}/bin/ln -sfn ${running} /nix/var/nix/gcroots/greetd-running";

      services.greetd = {
        enable = true;
        settings.default_session = {
          # greetd provides no compositor; run the GTK greeter inside sway (kiosk).
          # greeterLaunch wraps sway to set the per-host display scale.
          # To recover from a broken greeter: boot the previous generation, or
          # Ctrl+Alt+F2 -> tty2 and revert.
          command = "${greeterLaunch}";
          user = "greeter";
        };
      };

      systemd.services."getty@tty1".enable  = false;
      systemd.services."autovt@tty1".enable = false;

      users.users.greeter = {
        isSystemUser = true;
        group = "greeter";
      };
      users.groups.greeter = { };
    };
}
