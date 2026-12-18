# First-login welcome (`horizn-welcome`, home/settings.nix). Runs once: the card
# writes ~/.local/state/horizn/welcomed when it closes. By hand it always runs.
{ config, lib, ... }:
{
  options.horizn.welcome.autostart = lib.mkEnableOption "the horizn welcome card at first login";

  config = lib.mkIf config.horizn.welcome.autostart {
    systemd.user.services.horizn-welcome = {
      Unit = config.lib.session.unit { wayland = true; pinnacleOnly = true; } {
        Description = "horizn welcome card, until it has been seen once";
        ConditionPathExists = "!%S/horizn/welcomed";
      };
      Service.ExecStart = "${config.home.profileDirectory}/bin/horizn-welcome";
      Install.WantedBy = [ "graphical-session.target" ];
    };
  };
}
