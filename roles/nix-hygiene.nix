# Store and footprint hygiene for the headless hosts (via roles/headless.nix). desktop and surface get theirs from roles/base.nix instead (nh clean,
# bigger free-space thresholds); the two don't mix.
{ config, lib, ... }:
{
  nix.settings = {
    allowed-users = [ config.myConfig.user ];
    # nixos-rebuild --build-host copies unsigned closures from desktop.
    trusted-users = [ "root" config.myConfig.user ];
  };

  # nh clean replaces nix.gc (the two assert against each other); goodnight runs it, not the timer.
  programs.nh = {
    enable = true;
    clean = {
      enable = true;
      dates = "weekly";
      extraArgs = lib.mkDefault "--keep 5 --keep-since 14d";
    };
  };

  goodnight.jobs.nh-clean.every = "week";

  documentation.enable = false;
  environment.defaultPackages = [ ];
}
