# Dolphin's netplay only joins rooms on the exact same release, and most rooms
# moved to 2612 while nixpkgs is still on 2609b.
# drop when: nixpkgs-unstable ships dolphin-emu >= 2612 (a no-op from then on).
{ ... }:
_final: prev: {
  dolphin-emu =
    if prev.lib.versionAtLeast prev.dolphin-emu.version "2612" then
      prev.dolphin-emu
    else
      prev.dolphin-emu.overrideAttrs (old: rec {
        version = "2612";
        # Same fetch as nixpkgs: COMMIT is read by its preConfigure.
        src = prev.fetchFromGitHub {
          owner = "dolphin-emu";
          repo = "dolphin";
          tag = version;
          hash = "sha256-WRb2Qw/MNHmsMU3i2/jH1Y7R/DsMZdu2ddKUPeMXNtg=";
          fetchSubmodules = true;
          leaveDotGit = true;
          postFetch = ''
            pushd $out
            git rev-parse HEAD 2>/dev/null >$out/COMMIT
            find $out -name .git -print0 | xargs -0 rm -rf
            popd
          '';
        };
        # New in 2612: mGBA is cloned at configure time instead of a submodule.
        # rev is the GIT_TAG in Externals/mGBA/CMakeLists.txt.
        cmakeFlags = old.cmakeFlags ++ [
          (prev.lib.cmakeFeature "FETCHCONTENT_SOURCE_DIR_MGBA" "${prev.fetchFromGitHub {
            owner = "mgba-emu";
            repo = "mgba";
            rev = "0b40863f64d0940f333fa1c638e75f86f8a26a33";
            hash = "sha256-ZyeLpAXFDGhuAd55hOZSEdaBEI3yuuJgUwgqVS7YkdA=";
          }}")
        ];
      });
}
