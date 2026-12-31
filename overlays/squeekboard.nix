# unstable's rustc denies invalid_runtime_symbol_definitions, which squeekboard
# 1.43.1 trips (it defines its own `close(u32)`), so take the same version
# from the stable channel, where it still compiles.
# drop when: squeekboard builds on nixpkgs-unstable's rustc.
#
# drag-view-switch.patch: sliding a finger off a view-switching key (shift, 123) onto
# another releases the first, which changes the view, then presses the second by its place
# in the old view. If the new view has no such key it panics (layout.rs `unwrap()` on None)
# and the keyboard vanishes. Looks the key up again in the new view.
# drop when: squeek_layout_drag re-finds the button after its release loop upstream.
{ inputs, ... }:
_final: prev: {
  squeekboard = inputs.nixpkgs.legacyPackages.${prev.stdenv.hostPlatform.system}.squeekboard.overrideAttrs (o: {
    patches = (o.patches or [ ]) ++ [ ./squeekboard/drag-view-switch.patch ];
  });
}
