{ config, ... }:
let
  root = if config.myConfig.isDesktop then "/srv/prepko" else "${config.home.homeDirectory}/.desktop";
  link = n: config.lib.file.mkOutOfStoreSymlink "${root}/${n}";
in
{
  # Real directories must be migrated first (~/archive/nixos/scripts/pass-through-migrate.sh):
  # home-manager won't overwrite them.
  home.file."Pictures".source = link "Pictures";
  home.file."Downloads".source = link "Downloads";
}
