{ config, pkgs, ... }:
let
  autobrightness = pkgs.writeShellApplication {
    name = "autobrightness";
    runtimeInputs = [ pkgs.coreutils pkgs.brightnessctl pkgs.gawk ];
    text = builtins.readFile ../scripts/autobrightness.sh;
  };
in
{
  # Tunables (curve, hold time, ...) are AB_* env vars with defaults in the script.
  systemd.user.services.autobrightness = {
    Unit = config.lib.session.unit { wayland = false; pinnacle = true; } {
      Description = "Ambient-light auto brightness (fixed curve, no learning)";
    };
    Service = {
      ExecStart = "${autobrightness}/bin/autobrightness";
      Restart = "on-failure";
      RestartSec = 5;
    };
    Install.WantedBy = [ "graphical-session.target" ];
  };
}
