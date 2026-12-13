# First-login tour (`hrzn-welcome`, pkgs/settings-window). Runs once: the card
# writes ~/.local/state/hrzn/welcomed when it closes. By hand it always runs.
{ config, lib, ... }:
{
  options.hrzn.welcome.autostart = lib.mkEnableOption "the hrzn welcome tour at first login";

  config = lib.mkIf config.hrzn.welcome.autostart {
    systemd.user.services.hrzn-welcome = {
      Unit = config.lib.niri.unit { wayland = true; } {
        Description = "hrzn welcome tour, until it has been seen once";
        ConditionPathExists = "!%S/hrzn/welcomed";
      };
      Service.ExecStart = "${config.home.profileDirectory}/bin/hrzn-welcome";
      Install.WantedBy = [ "graphical-session.target" ];
    };
  };
}
