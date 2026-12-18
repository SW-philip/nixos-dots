# Fastfetch logo — the horizn mark, rasterised by rsvg-convert: the split disc on light
# themes, the split flake on dark. Brand colours are fixed; `t` only picks the variant.
{ t, pkgs, lib }:
let variant = if t.isLight then "light" else "dark";
in pkgs.runCommand "fastfetch-logo-${t.slug}.png" {
  nativeBuildInputs = [ pkgs.librsvg ];
} ''
  rsvg-convert -w 320 ${../../assets/horizn/horizn-mark-${variant}.svg} -o $out
''
