{ config, pkgs, lib, ... }:
let
  s = import ../home/session/scripts.nix { inherit pkgs lib; };
in
{
  imports = [ ../home/session-unit.nix ];

  ########################################
  # Surface tablet user services — shared by Phil's and Kid's profiles.
  # Auto-rotation, on-screen keyboard, and the Type Cover detach monitor.
  ########################################

  ########################################
  # Screen auto-rotation
  ########################################
  systemd.user.services.niri-rotation = {
    Unit = config.lib.session.unit { wayland = false; } {
      Description = "Auto-rotate niri output via iio-niri";
    };
    Service = {
      Type = "simple";
      ExecStart = "${pkgs.iio-niri}/bin/iio-niri listen -m eDP-1";
      # A timed-out accelerometer claim exits 0, so on-failure never retries.
      Restart = "always";
      RestartSec = "3s";
    };
    Install.WantedBy = [ "graphical-session.target" ];
  };

  ########################################
  # Portrait: new tiled windows stack under the previous one (two per column)
  # instead of opening as tall thin columns. Idle in landscape.
  ########################################
  systemd.user.services.niri-portrait-stack = {
    Unit = config.lib.session.unit { wayland = false; } {
      Description = "Stack new windows two per column in portrait";
    };
    Service = {
      Type = "simple";
      Environment = [ "PATH=/run/current-system/sw/bin" ];
      ExecStart = "${pkgs.python3}/bin/python3 ${../scripts/niri-portrait-stack.py} eDP-1";
      Restart = "always";
      RestartSec = "2s";
    };
    Install.WantedBy = [ "graphical-session.target" ];
  };

  ########################################
  # On-screen keyboard — started/stopped by surface-kbd-monitor.
  # Squeekboard shows itself on text-field focus (input-method-v2) while running.
  ########################################
  systemd.user.services.squeekboard = {
    Unit = config.lib.session.unit { wayland = true; pinnacle = true; } {
      Description = "On-screen keyboard (squeekboard)";
    };
    Service = {
      Type = "simple";
      # Private XDG_CONFIG_HOME so squeekboard's GTK3 loads the drmis palette
      # sheet without touching nemo's global ~/.config/gtk-3.0/gtk.css.
      # The private XDG_CONFIG_HOME also hides the dconf user db, so the
      # gsettings override below is delivered via the keyfile backend.
      Environment = [
        "XDG_CONFIG_HOME=%h/.config/squeekboard-gtk"
        "GSETTINGS_BACKEND=keyfile"
      ];
      ExecStart = "${pkgs.squeekboard}/bin/squeekboard";
      Restart = "on-failure";
      RestartSec = "2s";
    };
    # No WantedBy — demand-started by surface-kbd-monitor
  };

  # screen-keyboard-enabled is inverted inside squeekboard: true = auto-show on
  # text-field focus, false = never (state.rs Presence::Present). The file is
  # rewritten live by surface-osk-focus-policy (true only while a browser has
  # focus), so it can't be a read-only store symlink. Until that service has
  # written it, squeekboard just doesn't auto-show.

  ########################################
  # Auto-show only in browser fields; everywhere else the three-finger tap
  # (surface-osk-gesture) is the on/off switch.
  ########################################
  systemd.user.services.surface-osk-focus-policy = {
    Unit = {
      Description = "Squeekboard auto-shows only while a browser has focus";
      PartOf = [ "squeekboard.service" ];
      After = [ "squeekboard.service" ];
      # Follows niri's event stream; Pinnacle's config does this itself (osk.lua).
      ConditionEnvironment = "XDG_CURRENT_DESKTOP=niri";
    };
    Service = {
      Type = "simple";
      ExecStart = "${pkgs.python3}/bin/python3 ${../scripts/osk-focus-policy.py} %h/.config/squeekboard-gtk/glib-2.0/settings/keyfile ${s.toggleOsk}/bin/toggle-osk /run/current-system/sw/bin/niri";
      Restart = "on-failure";
      RestartSec = "3s";
    };
    Install.WantedBy = [ "squeekboard.service" ];
  };

  ########################################
  # Three-finger tap toggles the keyboard. Bound to squeekboard.service so it
  # only exists while the Type Cover is detached.
  ########################################
  systemd.user.services.surface-osk-gesture = {
    Unit = {
      Description = "Three-finger tap toggles the on-screen keyboard";
      PartOf = [ "squeekboard.service" ];
      After = [ "squeekboard.service" ];
    };
    Service = {
      Type = "simple";
      ExecStart = "${pkgs.python3}/bin/python3 ${../scripts/osk-gesture.py} ${s.toggleOsk}/bin/toggle-osk ${s.pegasusExit}/bin/pegasus-exit";
      Restart = "on-failure";
      RestartSec = "3s";
    };
    Install.WantedBy = [ "squeekboard.service" ];
  };

  ########################################
  # Type Cover keyboard monitor
  ########################################
  systemd.user.services.surface-kbd-monitor = {
    Unit = config.lib.session.unit { wayland = false; pinnacle = true; } {
      Description = "Run squeekboard only while the Surface Type Cover is detached";
    };
    Service = {
      Type = "simple";
      ExecStart = pkgs.writeShellScript "surface-kbd-monitor" ''
        ${s.surfaceCoverUpdate}/bin/surface-cover-update

        ${pkgs.systemd}/bin/udevadm monitor --udev --property --subsystem-match=input \
          | ${pkgs.gawk}/bin/awk '
              /^UDEV/  { action=""; name=""; next }
              /^ACTION=/ { action = substr($0, 8) }
              /^NAME=/   { name = substr($0, 6); gsub(/"/, "", name) }
              /^$/       {
                if (name ~ /Type Cover Keyboard/) { print action; fflush() }
                action=""; name=""
              }
            ' \
          | while read -r _event; do
              sleep 0.3
              ${s.surfaceCoverUpdate}/bin/surface-cover-update fade
            done
      '';
      Restart = "on-failure";
      RestartSec = "3s";
    };
    Install.WantedBy = [ "graphical-session.target" ];
  };
}
