{ lib, stdenvNoCC, python3, gtk4, gobject-introspection, wrapGAppsHook4, makeDesktopItem }:

let
  pythonEnv = python3.withPackages (ps: [ ps.pygobject3 ]);
  scripts = ../../home/waybar/scripts;
  desktop = makeDesktopItem {
    name = "org.eggclock.MyEggs";
    desktopName = "My Eggs";
    comment = "Change the eggclock's animals and what they say";
    exec = "my-eggs";
    icon = "org.eggclock.MyEggs";
    categories = [ "Utility" ];
  };
in
stdenvNoCC.mkDerivation {
  pname = "my-eggs";
  version = "0.1.0";
  src = ./.;
  dontUnpack = true;

  nativeBuildInputs = [ wrapGAppsHook4 gobject-introspection ];
  buildInputs = [ gtk4 pythonEnv ];

  installPhase = ''
    install -Dm755 $src/my-eggs.py $out/bin/my-eggs
    install -Dm755 $src/replay.py $out/bin/eggclock-replay
    install -Dm644 ${scripts + "/eggclock-rarity.json"} $out/share/my-eggs/eggclock-rarity.json
    install -Dm644 ${scripts + "/eggclock.py"} $out/share/my-eggs/eggclock.py
    install -Dm644 ${scripts + "/waybar_palette.py"} $out/share/my-eggs/waybar_palette.py
    install -Dm644 $src/icon.svg $out/share/icons/hicolor/scalable/apps/org.eggclock.MyEggs.svg
    install -Dm644 ${desktop}/share/applications/*.desktop -t $out/share/applications
    for f in $out/bin/*; do
      substituteInPlace $f --replace-fail '#!/usr/bin/env python3' '#!${pythonEnv}/bin/python3'
    done
  '';

  preFixup = ''
    gappsWrapperArgs+=(--prefix PYTHONPATH : $out/share/my-eggs)
  '';

  meta = {
    description = "Kid's editor for the eggclock's animals and their lines";
    platforms = lib.platforms.linux;
    mainProgram = "my-eggs";
  };
}
