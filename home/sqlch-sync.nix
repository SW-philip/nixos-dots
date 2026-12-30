{ config, lib, pkgs, inventory, ... }:
let
  isDesktop = config.myConfig.isDesktop;
  # ssh aliases: surface knows the peer as "desktop", desktop as "swsurface" (its tailnet name).
  remoteHost = if isDesktop then inventory.${config.myConfig.peer}.ts else config.myConfig.peer;

  # Surface holds the curated library; it wins when the same station id
  # differs on both hosts.
  isAuthority = if isDesktop then "0" else "1";

  # Run bare (systemd) it uses the built-in host and authority; `sqlch-sync <host> <0|1>` replaces
  # both.
  syncScript = pkgs.writeShellScriptBin "sqlch-sync" ''
    if [ "$#" -gt 0 ]; then
      exec ${pkgs.python3}/bin/python3 ${./sqlch/sqlch-sync.py} "$@"
    fi
    exec ${pkgs.python3}/bin/python3 ${./sqlch/sqlch-sync.py} ${remoteHost} ${isAuthority}
  '';
in
{
  home.packages = [ syncScript ];

  systemd.user.services.sqlch-sync = {
    Unit = config.lib.session.unit { wayland = true; pinnacle = true; } {
      Description = "Union-merge sqlch station library with ${remoteHost}";
    };
    Service = {
      Type = "oneshot";
      ExecStart = "${syncScript}/bin/sqlch-sync";
    };
  };

  systemd.user.timers.sqlch-sync = {
    Unit.Description = "sqlch library sync timer";
    Timer = {
      OnStartupSec = "2min";
      OnUnitActiveSec = "30min";
      AccuracySec = "1min";
      Persistent = true;
    };
    Install.WantedBy = [ "timers.target" ];
  };
}
