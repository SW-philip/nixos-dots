{ config, pkgs, ... }:
let
  demoMode = pkgs.writeShellApplication {
    name = "demo-mode";
    runtimeInputs = [ pkgs.coreutils pkgs.systemd pkgs.swaynotificationcenter ];
    text = builtins.readFile ../scripts/demo-mode.sh;
  };
in
{
  home.packages = [ demoMode ];

  systemd.user.services.demo-mode-clean = {
    Unit = config.lib.niri.unit { } { Description = "Drop screen-share rules left by a logout during demo mode"; };
    Service = { Type = "oneshot"; ExecStart = "${demoMode}/bin/demo-mode clean"; };
    Install.WantedBy = [ "graphical-session.target" ];
  };
}
