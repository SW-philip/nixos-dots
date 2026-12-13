{ pkgs, lib, config, ... }:
{
  myConfig.lockScreenScript = lib.mkDefault (import ./launcher.nix { inherit pkgs; });

  # Locks with whichever locker this account uses; does nothing if one is up.
  # For callers that can't take a store path (Pinnacle's config, lix-logout).
  home.packages = [
    (pkgs.writeShellScriptBin "lock-screen" ''
      ${pkgs.procps}/bin/pidof -q hyprlock gtklock || exec ${config.myConfig.lockScreenScript}
    '')
  ];
}
