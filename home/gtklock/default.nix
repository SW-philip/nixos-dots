# Lock with gtklock, whose keyboard works with the Type Cover off.
{ pkgs, ... }:
let
  lockTouch = import ./package.nix { inherit pkgs; fallback = import ../hyprlock/launcher.nix { inherit pkgs; }; };
in
{
  home.packages = [ lockTouch ];
  # the option wants a derivation that is itself the executable
  myConfig.lockScreenScript = pkgs.writeShellScript "lock-touch-launcher" "exec ${lockTouch}/bin/lock-touch";
}
