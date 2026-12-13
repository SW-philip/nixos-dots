# Rofi color variables — regenerated per-theme by drmis, deployed to
# ~/.config/rofi/colors.rasi and imported by the static config.rasi.
# The old app-launch "Open on" picker look: SUN accent as border + selection, NIGHT text on it.
{ p, lib }:
let
  c  = hex: (lib.removePrefix "#" hex) + "ff";        # opaque
  ca = hex: a: (lib.removePrefix "#" hex) + a;        # explicit alpha byte
in
''
  * {
      bg:    #${ca p.NIGHT "f2"};
      fg:    #${c p.LIGHT};
      match: #${c p.SUN};
      sel:   #${c p.SUN};
      selfg: #${c p.NIGHT};
      bd:    #${c p.SUN};
  }

  /* highlight only takes a literal color, not a @reference */
  element-text {
      highlight: bold #${c p.SUN};
  }
  element-text selected.normal {
      highlight: bold #${c p.NIGHT};
  }
''
