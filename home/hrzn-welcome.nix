# First-login welcome (`hrzn-welcome`, home/settings.nix). Runs once: the card
# writes ~/.local/state/hrzn/welcomed when it closes. By hand it always runs.
{ config, lib, ... }:
{
  options.hrzn.welcome.autostart = lib.mkEnableOption "the hrzn welcome card at first login";

  config = lib.mkIf config.hrzn.welcome.autostart {
    systemd.user.services.hrzn-welcome = {
      Unit = config.lib.session.unit { wayland = true; pinnacleOnly = true; } {
        Description = "hrzn welcome card, until it has been seen once";
        ConditionPathExists = "!%S/hrzn/welcomed";
      };
      Service.ExecStart = "${config.home.profileDirectory}/bin/hrzn-welcome";
      Install.WantedBy = [ "graphical-session.target" ];
    };
  };
}
