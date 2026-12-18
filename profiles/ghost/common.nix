# ghost on any workstation: prepko's look and apps (base.nix) plus Pinnacle, and none of
# prepko's personal layer (profiles/prepko/common.nix). Spec §1.
{ config, ... }:
{
  imports = [ ../base.nix ../../home/pinnacle ];

  # Spec §6: monochrome, three hints; steel is the first login's.
  myConfig.themes = [ "ghost-steel" "ghost-sage" "ghost-stonefruit" ];
  # The choice outlives the tmpfs home: drmis writes through this link into the
  # persisted ~/.local/state/ghost (modules/ghost.nix).
  home.file.".local/state/theme".source =
    config.lib.file.mkOutOfStoreSymlink "${config.home.homeDirectory}/.local/state/ghost/theme";

  # No repo to link into: Pinnacle's config is copied into the store.
  pinnacle.pinned = true;
  # "No traces": nothing keeps clipboard history.
  myConfig.clipboardHistory = false;
  # Its home is a fresh tmpfs per login: nothing worth tracking across them.
  horizn.welcome.autostart = false;
}
