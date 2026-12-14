# niri's own session units: output profiles, the wallpaper layers, its portal file.
{ config, pkgs, lib, ... }:
let
  # surface (8 GB) keeps the still pit
  s = import ../session/scripts.nix { inherit pkgs lib; animatePit = config.myConfig.isDesktop; };
  mon = import ../../lib/monitors.nix { inherit pkgs; };

  # Desktop audio routing follows the display (see kanshi profiles below).
  tvCriteria = mon.tv.id;
  hdmiSink   = mon.sinks.tv;
  spdifSink  = mon.sinks.desk;
in
{
  systemd.user.services.wallpaper-card = {
    Unit = config.lib.session.unit { wayland = true; } {
      Description = "awww daemon: workspace-tier wallpaper";
      StartLimitIntervalSec = 0;
    };
    Service = {
      ExecStart = "${pkgs.awww}/bin/awww-daemon --namespace card";
      # The daemon runs `sh -c "exec awww restore"` when an output returns; without
      # awww on PATH that output stays black (color 000000) until the next `awww img`.
      Environment = "PATH=${lib.makeBinPath [ pkgs.awww pkgs.bash ]}";
      Restart = "on-failure";
      RestartSec = "2s";
    };
    Install.WantedBy = [ "graphical-session.target" ];
  };

  systemd.user.services.wallpaper-follow = {
    Unit = config.lib.session.unit { wayland = true; } {
      Description = "wallpaper-follow: blob layout per focused workspace";
      After = [ "wallpaper-card.service" ];
      # drmis restarts wallpaper-card on a theme switch; follow re-reads the pointer on restart
      PartOf = [ "wallpaper-card.service" ];
      StartLimitIntervalSec = 0;
    };
    Service = {
      ExecStart = "${s.wallpaperFollow}/bin/wallpaper-follow";
      Restart = "on-failure";
      RestartSec = "2s";
    };
    Install.WantedBy = [ "graphical-session.target" ];
  };

  # Resident because GTK4 start-up takes >1s: a per-fade spawn lands after the change it should hide.
  systemd.user.services.theme-fade = {
    Unit = config.lib.session.unit { wayland = true; } {
      Description = "theme-fade: full-screen dip overlay daemon";
    };
    Service = {
      ExecStart = "${pkgs.theme-fade}/bin/theme-fade daemon";
      Restart = "on-failure";
      RestartSec = "2s";
    };
    Install.WantedBy = [ "graphical-session.target" ];
  };

  systemd.user.services.wallpaper-pit = {
    # niri-only: it's the overview backdrop there; under Pinnacle it's a plain background
    # layer that maps ~3s after a reload, on top of the Snowcap wallpaper.
    Unit = config.lib.session.unit { wayland = true; } {
      Description = "overview pit backdrop (pit-fall, or swaybg)";
      # drmis restarts this on every theme switch; systemd's default
      # 5-starts/10s crash-loop guard has nothing to protect here and
      # otherwise wedges the wallpaper (silently, since drmis discards
      # systemctl's stderr) after a handful of switches in quick succession.
      StartLimitIntervalSec = 0;
    };
    Service = {
      ExecStart = "${s.pitLauncher}";
      Restart = "on-failure";
      RestartSec = "2s";
    };
    Install = {
      WantedBy = [ "graphical-session.target" ];
    };
  };

  xdg.configFile."xdg-desktop-portal/niri-portals.conf".text = ''
    [preferred]
    default=gtk
    org.freedesktop.impl.portal.FileChooser=gtk
    org.freedesktop.impl.portal.Access=gtk
    org.freedesktop.impl.portal.Notification=gtk
    org.freedesktop.impl.portal.Secret=gnome-keyring
    org.freedesktop.impl.portal.Settings=gtk
  '';

  services.kanshi = {
    enable = true;
    settings = [
      { profile = {
          name = "desktop-dual";
          outputs = [
            { criteria = mon.left.id; status = "enable"; mode = "1920x1080@60.000"; position = "0,0"; scale = 1.25; }
            { criteria = mon.right.id; status = "enable"; mode = "1920x1080@60.000"; position = "1536,0"; scale = 1.25; }
          ];
          exec = [ "${s.setWaybarMode} dual" "${s.setDefaultSink} ${spdifSink}" "${s.setBridgeEdge} left" ];
        };
      }
      { profile = {
          name = "desktop-solo";
          outputs = [
            { criteria = mon.left.id; status = "enable"; mode = "1920x1080@60.000"; position = "0,0"; scale = 1.25; }
            { criteria = mon.right.id; status = "disable"; }
          ];
          exec = [ "${s.setWaybarMode} dual" "${s.setDefaultSink} ${spdifSink}" "${s.setBridgeEdge} left" ];
        };
      }
      { profile = {
          name = "desktop-single";
          outputs = [
            { criteria = mon.left.id; status = "enable"; mode = "1920x1080@60.000"; position = "0,0"; scale = 1.25; }
          ];
          exec = [ "${s.setWaybarMode} dual" "${s.setDefaultSink} ${spdifSink}" "${s.setBridgeEdge} left" ];
        };
      }
      { profile = {
          name = "desktop-single-dp2";
          outputs = [
            { criteria = mon.left.id; status = "disable"; }
            { criteria = mon.right.id; status = "enable"; mode = "1920x1080@60.000"; position = "0,0"; scale = 1.25; }
          ];
          exec = [ "${s.setWaybarMode} single-dp2" "${s.setDefaultSink} ${spdifSink}" "${s.setBridgeEdge} right" ];
        };
      }
      { profile = {
          name = "desktop-stream";
          # Sunshine's prep-cmd switches here while Moonlight streams the right monitor to the
          # TV (modules/sunshine.nix). The 1080p capture is blown up to a 65" panel
          # viewed from a couch, so it gets a bigger scale than the desk profiles.
          outputs = [
            { criteria = mon.left.id; status = "disable"; }
            { criteria = mon.right.id; status = "enable"; mode = "1920x1080@60.000"; position = "0,0"; scale = 1.75; }
          ];
          # No setDefaultSink: Sunshine owns the default sink for the stream, and
          # forcing the undriven S/PDIF port here stalls the graph clock.
          exec = [ "${s.setWaybarMode} single-dp2" "${s.setBridgeEdge} right" ];
        };
      }
      { profile = {
          name = "desktop-tv";
          # Only HDMI-A-1 (the living-room TV) connected — couch mode. Mirrors
          # the `output "HDMI-A-1"` block in config.kdl.nix; the exec routes
          # audio out the TV's own HDMI sink and reverts on unplug.
          outputs = [
            { criteria = tvCriteria; status = "enable"; mode = "1920x1080@60.000"; position = "0,0"; scale = 1.5; }
          ];
          exec = [ "${s.setWaybarMode} dual" "${s.setDefaultSink} ${hdmiSink}" "${s.setBridgeEdge} HDMI-A-1" ];
        };
      }
      { profile = {
          name = "surface";
          outputs = [
            { criteria = "eDP-1"; status = "enable"; mode = "2736x1824@60.000"; scale = 2.0; }
          ];
          # kanshi re-applies 2.0 at login even if the cover is already detached.
          exec = [ "${s.surfaceScale}/bin/surface-scale" ];
        };
      }
    ];
  };

  systemd.user.services.kanshi.Unit.ConditionEnvironment = lib.mkForce [ "WAYLAND_DISPLAY" "XDG_CURRENT_DESKTOP=niri" ];
  systemd.user.services.kanshi.Service.RestartSec = "2s";
}
