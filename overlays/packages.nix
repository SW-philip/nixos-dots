# Software packaged in this repo (pkgs/); sqlch packages itself.
{ inputs, system }:
final: prev: {
  inherit (inputs.sqlch.overlays.default final prev) sqlch;
  uniremote              = prev.callPackage ../pkgs/uniremote { };
  pandora                = prev.callPackage ../pkgs/pandora { };
  python-ember-mug       = prev.callPackage ../pkgs/python-ember-mug { };
  greeter                = prev.callPackage ../pkgs/greeter { };
  lock-info              = prev.callPackage ../pkgs/lock-info { };
  lix-logout             = prev.callPackage ../pkgs/lix-logout { };
  settings-window        = prev.callPackage ../pkgs/settings-window { };
  tv-gui                 = prev.callPackage ../pkgs/tv-gui { };
  auth-agent             = prev.callPackage ../pkgs/auth-agent { };
  theme-fade             = prev.callPackage ../pkgs/theme-fade { };
  pit-fall               = prev.callPackage ../pkgs/pit-fall { };
  geforce-now            = prev.callPackage ../pkgs/geforce-now { };
  vespr                  = prev.callPackage ../pkgs/vespr { };
  wine-box               = prev.callPackage ../pkgs/wine-box { };
  project-rio            = prev.callPackage ../pkgs/project-rio { };
  karmaviz               = prev.callPackage ../pkgs/karmaviz { };
  validity-vfs471        = prev.callPackage ../pkgs/validity-vfs471 { };
  libfprint-vfs471       = final.callPackage ../pkgs/libfprint-vfs471 { };
  horizn-plymouth          = prev.callPackage ../pkgs/horizn-plymouth { };
  # unfree (PolyForm Noncommercial): built with this set's own toolchain, so its allowUnfree applies
  snowhush               = prev.callPackage ../pkgs/snowhush { };
  proton-drive-cli       = prev.callPackage ../pkgs/proton-drive-cli { };
  imessage-exporter      = prev.callPackage ../pkgs/imessage-exporter { };
  # niri-bridge needs rustc >=1.98; nixos-26.05 (the pinned `nixpkgs`
  # this overlay applies to) ships 1.95. Pull just the toolchain from
  # nixpkgs-unstable's raw legacyPackages (an overlay-applied unstable set
  # would re-apply this overlay and recurse on itself).
  # On the flake's stable-based pkgsFor this mixes an unstable rustPlatform
  # with stable buildInputs. desktop and surface apply
  # this overlay to unstable, where it's the same toolchain either way.
  niri-bridge = prev.callPackage ../pkgs/niri-bridge {
    rustPlatform = inputs.nixpkgs-unstable.legacyPackages.${system}.rustPlatform;
  };
}
