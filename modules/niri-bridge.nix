{ config, ... }:
{
  # /dev/uinput is uaccess-tagged only for the active seat session, and niri-bridge runs without
  # one. A static group grant, as for Sunshine (modules/sunshine.nix).
  hardware.uinput.enable = true;
  users.users.${config.myConfig.user}.extraGroups = [ "uinput" ];
}
