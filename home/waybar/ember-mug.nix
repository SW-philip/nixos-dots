{ config, lib, pkgs, ... }:
let
  scriptsDir = "${config.home.homeDirectory}/.config/waybar/scripts";
  mugMac = "00:00:00:00:00:01";
  python = pkgs.python3.withPackages (ps: [ (ps.toPythonModule pkgs.python-ember-mug) ]);
in
{
  options.waybar.emberMug.enable = lib.mkEnableOption "Ember mug listener";

  config = lib.mkIf config.waybar.emberMug.enable {
    # Holds the mug's one connection and writes ~/.cache/waybar/ember-mug/status.json, which is
    # all the bars read. While the mug is connected bluetooth-idle-off leaves the radio on.
    systemd.user.services.ember-mug-listen = {
      Unit = config.lib.session.unit { wayland = true; pinnacle = true; } {
        Description = "Keep the Ember mug's status in the cache";
      };
      Service = {
        ExecStart = "${python}/bin/python3 ${scriptsDir}/ember-mug-listen.py ${mugMac}";
        Environment = "PATH=${lib.makeBinPath [ pkgs.systemd ]}";
        Restart = "always";
        RestartSec = 30;
      };
      Install.WantedBy = [ "graphical-session.target" ];
    };
  };
}
