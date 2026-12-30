# Paints the Cardputer ADV in the active drmis palette over USB. Needs the `theme set`
# console command: ~/Projects/roro9stack, branch drmis. modules/cardputer.nix covers plug-in.
{ lib, pkgs, ... }:
let
  cardputerTheme = pkgs.writeShellScriptBin "cardputer-theme" ''
    exec ${pkgs.python3}/bin/python3 ${./cardputer_theme.py} "$@"
  '';
  consumer = import ../theme/theme-consumer.nix { inherit lib; } {
    name = "cardputer-theme";
    description = "Paint the Cardputer in the drmis palette";
    exec = "${cardputerTheme}/bin/cardputer-theme";
  };
in
{
  home.packages = [ cardputerTheme ];
  systemd.user.services.drmis-cardputer = consumer.service;
  systemd.user.paths.drmis-cardputer = consumer.path;
}
