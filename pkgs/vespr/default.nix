{ lib
, stdenvNoCC
, python3
, gtk4
, libadwaita
, gobject-introspection
, wrapGAppsHook4
, makeWrapper
, makeDesktopItem
, copyDesktopItems
}:

let
  pythonPkgs = ps: with ps; [ pygobject3 pygame-ce ];
  pythonEnv = python3.withPackages pythonPkgs;
  checkEnv = python3.withPackages (ps: pythonPkgs ps ++ [ ps.pytest ]);
in
stdenvNoCC.mkDerivation {
  pname = "vespr";
  version = "0.1.0";
  src = ./.;

  nativeBuildInputs = [ wrapGAppsHook4 gobject-introspection makeWrapper copyDesktopItems ];
  buildInputs = [ gtk4 libadwaita pythonEnv ];

  desktopItems = [ (makeDesktopItem {
    name = "io.github.sw_philip.vespr";
    desktopName = "Vespr";
    comment = "Write; a star comes out every ten minutes";
    exec = "vespr";
    icon = "accessories-text-editor";
    categories = [ "Office" ];
    actions.new = { name = "New draft"; exec = "vespr new"; };
  }) ];

  doCheck = true;
  checkPhase = ''
    runHook preCheck
    HOME=$TMPDIR ${checkEnv}/bin/python -m pytest tests -q -p no:cacheprovider
    runHook postCheck
  '';

  installPhase = ''
    runHook preInstall
    mkdir -p "$out/${python3.sitePackages}" "$out/bin"
    cp -r vespr "$out/${python3.sitePackages}/"
    ${pythonEnv}/bin/python3 -m vespr.synth "$out/share/vespr/sounds"

    makeWrapper ${pythonEnv}/bin/python3 "$out/bin/vespr" \
      --add-flags "-m vespr" \
      --set VESPR_SOUNDS "$out/share/vespr/sounds" \
      --prefix PYTHONPATH : "$out/${python3.sitePackages}"

    runHook postInstall
  '';

  meta = with lib; {
    description = "Full-screen writing page where time passes in stars";
    platforms = platforms.linux;
    mainProgram = "vespr";
  };
}
