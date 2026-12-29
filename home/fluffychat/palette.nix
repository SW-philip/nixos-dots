# drmis palette -> Material ColorScheme roles, read by FluffyChat's local patch
# (overlays/fluffychat-drmis.nix). Container and on-container roles stay derived
# from the primary seed.
{ t }:
let p = t.palette; in
builtins.toJSON {
  light = t.isLight;
  colors = {
    primary                 = p.SUN;
    secondary               = p.MOON;
    tertiary                = p.STAR;
    surface                 = p.NIGHT;
    surfaceContainerLowest  = p.NIGHT;
    surfaceContainerLow     = p.MURK;
    surfaceContainer        = p.DUSK;
    surfaceContainerHigh    = p.GLOAM;
    surfaceContainerHighest = p.FADE;
    surfaceBright           = p.FADE;
    onSurface               = p.LIGHT;
    onSurfaceVariant        = p.HAZE;
    outline                 = p.HORIZON;
    outlineVariant          = p.FADE;
    shadow                  = p.UMBRA;
  };
}
