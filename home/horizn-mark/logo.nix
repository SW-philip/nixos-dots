# The mark alone in the theme's colours, as the lock screen draws it: the rails' launcher button.
{ t, pkgs, size }:
pkgs.runCommand "horizn-logo-${t.slug}.png" {
  nativeBuildInputs = [ pkgs.librsvg pkgs.python3 ];
  palette = pkgs.writeText "palette-${t.slug}.sh" t.shContent;
} ''
  cp -r ${../../pkgs/greeter/greeter} greeter
  python3 -c 'import sys; from greeter.mark import theme_svg, load_theme; print(theme_svg(open(sys.argv[1]).read(), load_theme(sys.argv[2])))' \
    ${../../assets/horizn/horizn-mark-light.svg} "$palette" > mark.svg
  rsvg-convert -w ${toString size} -h ${toString size} mark.svg -o $out
''
