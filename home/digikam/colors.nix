# digiKam color scheme — regenerated per-theme by drmis, deployed to
# ~/.local/share/digikam/colorschemes/drmis.colors. digiKam lists every scheme
# in that dir under Settings → Themes by its Name=, so the name stays fixed and
# picking "drmis" once follows every theme switch (on digiKam's next start).
# KDE scheme format; KConfig reads #rrggbb as well as r,g,b. Semantic roles
# match home/zed/theme.nix.
{ p }:
let
  roles = { bg, alt, fg ? p.LIGHT }: ''
    BackgroundNormal=${bg}
    BackgroundAlternate=${alt}
    ForegroundNormal=${fg}
    ForegroundInactive=${p.HAZE}
    ForegroundActive=${p.SUN}
    ForegroundLink=${p.SUN}
    ForegroundVisited=${p.MOON}
    ForegroundNegative=${p.FLARE}
    ForegroundNeutral=${p.SPOT}
    ForegroundPositive=${p.STAR}
    DecorationFocus=${p.CORONA or p.SUN}
    DecorationHover=${p.SUN}
  '';
  window = roles { bg = p.DUSK; alt = p.MURK; };
in
''
  [General]
  Name=drmis

  [Colors:Window]
  ${window}
  [Colors:View]
  ${roles { bg = p.NIGHT; alt = p.MURK; }}
  [Colors:Button]
  ${roles { bg = p.FADE; alt = p.DUSK; }}
  [Colors:Header]
  ${window}
  [Colors:Header][Inactive]
  ${window}
  [Colors:Selection]
  ${roles { bg = p.SUN; alt = p.SUN; fg = p.NIGHT; }}
  [Colors:Tooltip]
  ${roles { bg = p.FADE; alt = p.DUSK; }}
  [WM]
  activeBackground=${p.DUSK}
  activeForeground=${p.LIGHT}
  inactiveBackground=${p.NIGHT}
  inactiveForeground=${p.HAZE}
''
