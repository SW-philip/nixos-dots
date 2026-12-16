# hrzn's Plymouth theme: sunrise at boot, sunset at poweroff, on the hrzn mark.
# Design: docs/superpowers/specs/2026-12-14-hrzn-splash-design.md
{ lib, stdenvNoCC, python3, resvg }:
let
  python = python3.withPackages (ps: [ ps.pytest ]);
in
stdenvNoCC.mkDerivation {
  pname = "hrzn-plymouth";
  version = "1.0";
  src = lib.fileset.toSource {
    root = ./.;
    fileset = lib.fileset.unions [ ./render.py ./hrzn.script ./hrzn.plymouth ./tests ];
  };
  HRZN_MARK = ../../assets/hrzn/hrzn-mark-light.svg;

  nativeBuildInputs = [ python resvg ];

  buildPhase = ''
    runHook preBuild
    python render.py "$HRZN_MARK" theme hrzn.script
    runHook postBuild
  '';

  doCheck = true;
  checkPhase = ''
    runHook preCheck
    python -m pytest tests -q -p no:cacheprovider
    runHook postCheck
  '';

  installPhase = ''
    runHook preInstall
    mkdir -p $out/share/plymouth/themes
    cp -r theme $out/share/plymouth/themes/hrzn
    cp hrzn.plymouth $out/share/plymouth/themes/hrzn/
    runHook postInstall
  '';

  meta.platforms = lib.platforms.linux;
}
