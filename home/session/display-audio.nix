# Desktop sound follows the screens under Pinnacle (scripts/display-audio.sh).
# Under niri, kanshi's profiles do this.
{ config, lib, pkgs, ... }:
let
  mon = import ../../lib/monitors.nix { inherit pkgs; };
  inherit (import ./scripts.nix { inherit pkgs lib; }) setDefaultSink;
  displayAudio = pkgs.writeShellApplication {
    name = "display-audio";
    runtimeInputs = [ pkgs.wlr-randr pkgs.jq pkgs.systemd pkgs.coreutils pkgs.pipewire ];
    text = builtins.readFile ../../scripts/display-audio.sh;
  };
in
{
  systemd.user.services.display-audio = lib.mkIf config.myConfig.isDesktop {
    Unit = config.lib.session.unit { wayland = true; pinnacleOnly = true; } {
      Description = "Send sound to the TV when it is the only screen";
    };
    Service = {
      ExecStart = "${displayAudio}/bin/display-audio";
      Environment = [
        "SET_SINK=${setDefaultSink}"
        "\"TV_ID=${mon.tv.id}\""
        "TV_SINK=${mon.sinks.tv}"
        "DESK_SINK=${mon.sinks.desk}"
        "LEFT_SERIAL=${mon.left.serial}"
        "RIGHT_SERIAL=${mon.right.serial}"
      ];
      Restart = "always";
      RestartSec = "3s";
    };
    Install.WantedBy = [ "graphical-session.target" ];
  };
}
