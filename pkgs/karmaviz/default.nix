{ lib, stdenv, fetchFromGitHub, python3, makeShellWrapper, qt5 }:

let
  py = python3.withPackages (ps: with ps; [
    pyqt5 pygame moderngl sounddevice numpy cython setuptools
  ]);
in
stdenv.mkDerivation {
  pname = "karmaviz";
  version = "0-unstable-2025-07-15";

  src = fetchFromGitHub {
    owner = "karmatripping";
    repo  = "KarmaViz";
    rev   = "67e8a15dda8cb7b5f052ade0731db3de62d82063";
    hash  = "sha256-f2BIkp4UQt2OGFn+QrySXU/ZWgpi8/rWGvQaah6WXHs=";
  };

  nativeBuildInputs = [ makeShellWrapper qt5.wrapQtAppsHook ];
  buildInputs = [ py qt5.qtbase qt5.qtwayland ];

  # upstream commits a prebuilt cpython-3.10 color_ops .so
  buildPhase = ''
    runHook preBuild
    rm -rf dist modules/*.so modules/color_ops.c
    ${py}/bin/python setup.py build_ext --inplace
    runHook postBuild
  '';

  # Presets, palettes, warp maps and waveforms are opened relative to the
  # cwd and written back by the editors, so each run happens in a writable
  # copy seeded from the store (new upstream files appear, edits survive).
  # Qt5's Wayland plugin hangs forever in QWaylandDisplay::initEventThread
  # during QApplication(), so Qt goes through XWayland. Audio taps the default
  # sink's monitor; `karmaviz --mic` records the default source instead.
  installPhase = ''
    runHook preInstall
    mkdir -p $out/share $out/bin
    cp -r . $out/share/karmaviz
    makeShellWrapper ${py}/bin/python $out/bin/karmaviz \
      "''${qtWrapperArgs[@]}" \
      --add-flags $out/share/karmaviz/main.py \
      --set QT_QPA_PLATFORM xcb \
      --set PIPEWIRE_PROPS '{ stream.capture.sink=true }' \
      --run 'if [ "''${1-}" = --mic ]; then unset PIPEWIRE_PROPS; shift; fi
             data="''${XDG_DATA_HOME:-$HOME/.local/share}/KarmaViz"
             mkdir -p "$data"
             for d in presets palettes warp_maps waveforms karmaviz_logo.png; do
               cp -rn --no-preserve=mode '"$out"'/share/karmaviz/$d "$data"/
             done
             cd "$data"'
    runHook postInstall
  '';

  dontWrapQtApps = true;

  meta = {
    description = "GPU-accelerated GLSL audio visualizer";
    homepage = "https://github.com/karmatripping/KarmaViz";
    license = lib.licenses.mit;
    mainProgram = "karmaviz";
    platforms = lib.platforms.linux;
  };
}
