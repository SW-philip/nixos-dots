# cairn: the Pinnacle notification daemon (spec 2026-12-01-cairn-design.md).
# swaync keeps the name under niri; each is guarded to its own session.
{ config, pkgs, ... }:
let cairn = pkgs.callPackage ./package.nix { };
in
{
  home.packages = [ cairn ];
  systemd.user.services.cairn = {
    Unit = config.lib.session.unit { pinnacleOnly = true; } { Description = "cairn notification daemon"; };
    Service = {
      # not Type=dbus: swaync.service already claims BusName=org.freedesktop.Notifications,
      # and systemd refuses to load a second unit for the same name
      Type = "exec";
      ExecStart = "${cairn}/bin/cairnd";
      Restart = "on-failure";
      RestartSec = 1;
    };
    Install.WantedBy = [ "graphical-session.target" ];
  };
}
