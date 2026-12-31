# `toggle`: run it once to open something, again to close it (scripts/toggle.sh).
{ pkgs }:
pkgs.writeShellApplication {
  name = "toggle";
  runtimeInputs = with pkgs; [ coreutils util-linux systemd wlrctl ];
  text = builtins.readFile ../scripts/toggle.sh;
}
