# The lock screens' picture in the theme's colours (greeter/mark.py draws the login's
# too): lock.png, and keyboard.png with the mark small and high, clear of gtklock's keys.
# pictures: file name -> the mark's size and centre, as fractions of the height.
{ t, pkgs, height, pictures ? { lock = ""; keyboard = "0.36 0.23"; } }:
pkgs.runCommand "horizn-lock-${t.slug}" {
  nativeBuildInputs = [ pkgs.librsvg pkgs.python3 ];
  palette = pkgs.writeText "palette-${t.slug}.sh" t.shContent;
} ''
  cp -r ${../../pkgs/greeter/greeter} greeter
  mkdir $out
  draw() {
    python3 -m greeter.mark ${../../assets/horizn/horizn-mark-light.svg} "$palette" \
      ${toString (height * 16 / 9)} ${toString height} "''${@:2}" > scene.svg
    rsvg-convert scene.svg -o $out/$1.png
  }
  ${pkgs.lib.concatLines (pkgs.lib.mapAttrsToList (name: place: "draw ${name} ${place}") pictures)}
''
