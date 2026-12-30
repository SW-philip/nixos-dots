{ lib
, stdenvNoCC
, python3
, gtk4
, librsvg
, gobject-introspection
, wrapGAppsHook4
, makeWrapper
}:

let
  pythonPkgs = ps: with ps; [ pygobject3 pycairo ];
  pythonEnv = python3.withPackages pythonPkgs;
  # pytest only for checkPhase, so it stays out of the runtime closure.
  checkEnv = python3.withPackages (ps: pythonPkgs ps ++ [ ps.pytest ]);
in
stdenvNoCC.mkDerivation {
  pname = "settings-window";
  version = "0.1.0";
  src = ./.;

  nativeBuildInputs = [ wrapGAppsHook4 gobject-introspection makeWrapper ];
  buildInputs = [ gtk4 librsvg pythonEnv ];

  doCheck = true;
  checkPhase = ''
    runHook preCheck
    ${checkEnv}/bin/python -m pytest tests -q
    runHook postCheck
  '';

  installPhase = ''
    runHook preInstall
    mkdir -p "$out/${python3.sitePackages}" "$out/bin"
    cp -r settings_window "$out/${python3.sitePackages}/"

    makeWrapper ${pythonEnv}/bin/python3 "$out/bin/settings-window" \
      --add-flags "-m settings_window" \
      --prefix PYTHONPATH : "$out/${python3.sitePackages}"
    makeWrapper ${pythonEnv}/bin/python3 "$out/bin/fingerprint-setup" \
      --add-flags "-m settings_window.fingerprint" \
      --prefix PYTHONPATH : "$out/${python3.sitePackages}"

    runHook postInstall
  '';

  meta = with lib; {
    description = "Settings window with an explanation beside every control";
    platforms = platforms.linux;
    mainProgram = "settings-window";
  };
}
