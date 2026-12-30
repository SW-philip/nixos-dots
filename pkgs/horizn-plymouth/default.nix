# horizn's Plymouth theme: sunrise at boot, sunset at poweroff, on the horizn mark.
# Design: docs/superpowers/specs/2026-12-14-horizn-splash-design.md
{ lib, stdenvNoCC, callPackage, python3, resvg, size ? 540, sunset ? 3.5, hold ? 0 }:
let
  python = python3.withPackages (ps: [ ps.fonttools ps.pytest ]);
in
stdenvNoCC.mkDerivation {
  pname = "horizn-plymouth";
  version = "1.0";
  src = lib.fileset.toSource {
    root = ./.;
    fileset = lib.fileset.unions [ ./render.py ./horizn.script ./horizn.plymouth ./tests ];
  };
  SIZE = toString size; # px
  # seconds
  SUNSET = toString sunset;
  HOLD = toString hold;
  FONT = "${callPackage ../josefin-sans.nix { }}/share/fonts/truetype/JosefinSans-Variable.ttf";
  HORIZN_MARK = ../../assets/horizn/horizn-mark-light.svg;

  nativeBuildInputs = [ python resvg ];

  buildPhase = ''
    runHook preBuild
    python render.py "$HORIZN_MARK" theme horizn.script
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
    cp -r theme $out/share/plymouth/themes/horizn
    cp horizn.plymouth $out/share/plymouth/themes/horizn/
    runHook postInstall
  '';

  meta.platforms = lib.platforms.linux;
}
