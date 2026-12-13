# Lets the settings window change popup time, per-app mute and idle times that
# swaync and hypridle otherwise read from store-path configs, and the keyboard
# and pointer settings niri includes. Nix keeps the
# defaults; scripts/desktop-prefs.py lays saved choices over them at start.
{ config, lib, pkgs, ... }:
let
  prefs = pkgs.writeShellScriptBin "desktop-prefs" ''
    export PATH="${lib.makeBinPath [ pkgs.coreutils pkgs.systemd pkgs.niri config.services.swaync.package ]}:$PATH"
    exec ${pkgs.python3}/bin/python3 ${../scripts/desktop-prefs.py} "$@"
  '';
  # Any failure runs the daemon on its Nix config: a broken pref must never cost the idle lock.
  launch = name: bin: pkgs.writeShellScript "${name}-with-prefs" ''
    if cfg=$(${prefs}/bin/desktop-prefs render ${name}) && [ -s "$cfg" ]; then
      exec ${bin} -c "$cfg"
    fi
    exec ${bin}
  '';
in
{
  home.packages = [ prefs ];
  systemd.user.services.swaync.Service.ExecStart =
    lib.mkForce "${launch "swaync" "${config.services.swaync.package}/bin/swaync"}";
  systemd.user.services.hypridle.Service.ExecStart =
    lib.mkForce "${launch "hypridle" (lib.getExe config.services.hypridle.package)}";
}
