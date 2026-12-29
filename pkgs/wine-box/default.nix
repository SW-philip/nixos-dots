# Wine and winetricks, sandboxed (wine-box.sh). Stands in for the wine package: every tool name
# is the same launcher, and the real binaries are only on the PATH inside the box.
{ lib, symlinkJoin, writeText, writeShellApplication, writers, python3Packages, runCommand
, wineWow64Packages, winetricks, bubblewrap, passt, iproute2, systemd, util-linux
, coreutils, bash, gnugrep, gnused, gawk, findutils, which, curl, libnotify }:
let
  # Not stable: Unity 6 games ignore the mouse there (EnableMouseInPointer is a stub in 11.0).
  wine = wineWow64Packages.unstable;
  # Unity 6 games (Bluey's Quest) skip any pad with Sony's vendor ID, and Wine keeps that ID on
  # every path. Sunshine has to stay a DS4 for the dolphin bindings, hence a mirror.
  xboxPad = writers.writePython3Bin "wine-box-xbox-pad" {
    libraries = [ python3Packages.evdev ];
    flakeIgnore = [ "E501" "W503" ];
  } (builtins.readFile ./xbox-pad.py);
  launcher = writeShellApplication {
    name = "wine-box";
    runtimeInputs = [ bubblewrap passt iproute2 systemd util-linux coreutils gnugrep bash libnotify xboxPad ];
    runtimeEnv.WINE_BOX_HOSTS = writeText "hosts" "127.0.0.1 localhost\n";
    runtimeEnv.WINE_BOX_RESOLV = writeText "resolv.conf" "nameserver 10.0.2.3\n";
    runtimeEnv.WINE_BOX_PATH = lib.makeBinPath [ wine winetricks bash coreutils gnugrep gnused gawk findutils which curl util-linux ];
    text = builtins.readFile ./wine-box.sh;
  };
  names = [
    "wine" "wineserver" "wineboot" "winecfg" "wineconsole" "winedbg" "winefile" "winepath"
    "msiexec" "regedit" "regsvr32" "winetricks"
  ];
in
symlinkJoin {
  name = "wine-box-${wine.version}";
  paths = [
    launcher
    (runCommand "wine-box-names" { } ''
      mkdir -p $out/bin $out/share
      for n in ${toString names}; do ln -s ${launcher}/bin/wine-box $out/bin/$n; done
      ln -s ${winetricks}/share/applications ${winetricks}/share/icons $out/share/
    '')
  ];
  meta.mainProgram = "wine";
}
