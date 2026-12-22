# Track upstream Bridge ahead of nixpkgs (3.27.1): the account moved to Proton's
# post-quantum keys on 2026-12-22, and Proton asks for current clients with those.
# drop when: nixpkgs-unstable ships protonmail-bridge >= 3.27.3 (a no-op from then on).
{ ... }:
_final: prev: {
  protonmail-bridge =
    if prev.lib.versionAtLeast prev.protonmail-bridge.version "3.27.3" then
      prev.protonmail-bridge
    else
      prev.protonmail-bridge.overrideAttrs (_old: {
        version = "3.27.3";
        src = prev.fetchFromGitHub {
          owner = "ProtonMail";
          repo = "proton-bridge";
          rev = "v3.27.3";
          hash = "sha256-MNKE0cPVqN2YAtj424Zle9G2wvBeBymSdwL4vkr7rSo=";
        };
      });
}
