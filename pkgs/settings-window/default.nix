{ lib
, stdenvNoCC
, python3
, gtk4
, gtk4-layer-shell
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
  # gtk4-layer-shell for hrzn-welcome's typelib, librsvg so Gtk.Picture loads its SVG logo.
  buildInputs = [ gtk4 gtk4-layer-shell librsvg pythonEnv ];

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

    # gtk4-layer-shell must load before libwayland-client or init_for_window silently no-ops
    makeWrapper ${pythonEnv}/bin/python3 "$out/bin/hrzn-welcome" \
      --add-flags "-m settings_window.welcome" \
      --prefix PYTHONPATH : "$out/${python3.sitePackages}" \
      --prefix LD_PRELOAD : ${gtk4-layer-shell}/lib/libgtk4-layer-shell.so

    runHook postInstall
  '';

  meta = with lib; {
    description = "Settings window with an explanation beside every control";
    platforms = platforms.linux;
    mainProgram = "settings-window";
  };
}
