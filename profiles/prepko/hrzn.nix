# prepko on a host made by hrzn-install: the look, apps and personal layer, none of
# desktop's or surface's hardware extras.
{ osConfig, ... }:
{
  imports = [ ../base.nix ./common.nix ../../home/pinnacle ];

  # The template host isn't in inventory.json, so don't look the name up there.
  myConfig.nick = osConfig.networking.hostName;

  hrzn.welcome.autostart = true;
}
