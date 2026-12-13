# Not in nixpkgs on either channel. Used by the workstation fonts (roles/base.nix) and retro's kiosk and tiles.
#
# Upstream's line box is exactly 1em (ascent 750, descent 250, no gap), but
# ascenders reach 757 and accented caps 901. At 1x on a 1080p panel the ascent
# rounds to whole pixels and anything that clips to its line box (scrolled
# labels, GtkText, tight buttons) loses the tops of letters; at 2x it hides.
# Raise the ascent to 920 so the box holds them. Outlines are untouched, and
# caps (0..702) now sit centred in the box instead of riding high.
{ runCommand, fetchurl, python3Packages }:
runCommand "josefin-sans" { nativeBuildInputs = [ python3Packages.fonttools ]; } ''
  python3 - ${fetchurl {
    url    = "https://github.com/google/fonts/raw/main/ofl/josefinsans/JosefinSans%5Bwght%5D.ttf";
    sha256 = "sha256-klWr2185O8UeEBq70Hpxapd/0+FUcrG4SyYPQmo0K/0=";
  }} JosefinSans-Variable.ttf <<'EOF'
  import sys
  from fontTools.ttLib import TTFont
  f = TTFont(sys.argv[1])
  f["hhea"].ascent = f["OS/2"].sTypoAscender = 920
  f.save(sys.argv[2])
  EOF
  install -Dm644 JosefinSans-Variable.ttf $out/share/fonts/truetype/JosefinSans-Variable.ttf
''
