# GTK for scripts/tv-gui.py. The script itself runs live from ~/nixos, like the other tv commands.
{ lib, stdenvNoCC, python3, gtk4, ffmpeg-headless, gobject-introspection, wrapGAppsHook4, makeWrapper }:
let env = python3.withPackages (ps: [ ps.pygobject3 ps.pycairo ]);
in stdenvNoCC.mkDerivation {
  pname = "tv-gui";
  version = "1";
  dontUnpack = true;
  nativeBuildInputs = [ wrapGAppsHook4 gobject-introspection makeWrapper ];
  buildInputs = [ gtk4 ];
  installPhase = ''
    mkdir -p $out/bin
    makeWrapper ${env}/bin/python3 $out/bin/tv-gui \
      --prefix PATH : ${lib.makeBinPath [ ffmpeg-headless ]} \
      --run 'set -- -I "$HOME/nixos/scripts/tv-gui.py" "$@"'
  '';
  meta.mainProgram = "tv-gui";
}
