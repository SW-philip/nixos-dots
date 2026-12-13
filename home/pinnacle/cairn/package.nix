{ lib, runCommand, makeWrapper, python3, pipewire }:
let
  py = python3.withPackages (ps: [ ps.dbus-fast ]);
  src = lib.fileset.toSource {
    root = ./.;
    fileset = lib.fileset.fileFilter (f: f.hasExt "py") ./.;
  };
in
runCommand "cairn" { nativeBuildInputs = [ makeWrapper ]; } ''
  mkdir -p $out/bin $out/share/cairn
  cp ${src}/*.py $out/share/cairn/
  makeWrapper ${py}/bin/python3 $out/bin/cairnd \
    --add-flags $out/share/cairn/cairnd.py \
    --prefix PATH : ${lib.makeBinPath [ pipewire ]} \
    --set CAIRN_NOTIFY_WAV ${../../../assets/sounds/notify.wav} \
    --set CAIRN_ALERT_WAV ${../../../assets/sounds/alert.wav}
  makeWrapper ${python3}/bin/python3 $out/bin/cairn --add-flags $out/share/cairn/cairn.py
''
