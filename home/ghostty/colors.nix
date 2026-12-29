# The colour keys of a Ghostty config, shared by config.nix and remote.nix.
{ p }:
''
  palette = 0=${p.FADE}
  palette = 1=${p.FLARE}
  palette = 2=${p.STAR}
  palette = 3=${p.SPOT}
  palette = 4=${p.MOON}
  palette = 5=${p.SUN}
  palette = 6=${p.METEOR}
  palette = 7=${p.LIGHT}
  palette = 8=${p.GLOAM}
  palette = 9=${p.FLARE}
  palette = 10=${p.STAR}
  palette = 11=${p.SPOT}
  palette = 12=${p.MOON}
  palette = 13=${p.SUN}
  palette = 14=${p.METEOR}
  palette = 15=${p.LIGHT}

  background = ${p.NIGHT}
  foreground = ${p.LIGHT}

  selection-background = ${p.GLOAM}
  selection-foreground = ${p.LIGHT}

  split-divider-color = ${p.FADE}
''
