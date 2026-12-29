# Overlay for a Ghostty opened from another host (home/shared-apps remoteExec):
# the two accents and the two backgrounds trade places. Loaded on top of config.
{ p }:
import ./colors.nix {
  p = p // {
    SUN = p.MOON;
    MOON = p.SUN;
    NIGHT = p.DUSK;
    DUSK = p.NIGHT;
    GLOAM = p.FADE; # GLOAM all but vanishes on DUSK
  };
}
