# Stable 26.05 has no go-librespot, which only matters for the installer.
# drop when: the installer moves to a channel that ships it.
{ inputs, ... }:
_final: prev: {
  inherit (inputs.nixpkgs-unstable.legacyPackages.${prev.stdenv.hostPlatform.system}) go-librespot;
}
