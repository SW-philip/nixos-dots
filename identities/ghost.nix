{ pkgs, ... }:
{
  ############################################################
  # ghost — the private Pinnacle session (modules/ghost.nix,
  # docs/superpowers/specs/2026-11-30-pinnacle-ghost-design.md).
  # Real password, tmpfs home, no groups, Pinnacle only.
  ############################################################
  users.users.ghost = {
    isNormalUser = true;
    uid          = 1101;  # pinned: modules/ghost.nix keys the tmpfs to user@1101.service
    description  = "Ghost";
    shell        = pkgs.zsh;
    group        = "ghost";
  };
  users.groups.ghost.gid = 1101;
}
