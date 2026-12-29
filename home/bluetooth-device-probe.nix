{ config, lib, pkgs, ... }:
let
  scriptsDir = "${config.home.homeDirectory}/.config/waybar/scripts";

  probeScript = pkgs.writeShellApplication {
    name = "bluetooth-device-probe";
    runtimeInputs = [ pkgs.glib pkgs.bluez pkgs.coreutils pkgs.gnugrep pkgs.gnused pkgs.libnotify pkgs.pipewire pkgs.wireplumber pkgs.jq ];
    text = ''
      export PATH="${scriptsDir}:$PATH"
      export BT_SCRIPTS_DIR=${lib.escapeShellArg scriptsDir}
      export BT_SCAN=${if config.myConfig.onBattery then "1" else "0"}
      export BT_CONNECT_WAV=${../assets/sounds/connect.wav}
      export BT_DISCONNECT_WAV=${../assets/sounds/disconnect.wav}
    '' + builtins.readFile ../scripts/bluetooth-device-probe.sh;
  };
in
{
  systemd.user.services.bluetooth-device-probe = {
    Unit = config.lib.session.unit { wayland = true; pinnacle = true; } {
      Description = "Probe newly connected Bluetooth devices for available info";
    };
    Service = {
      Environment = [
        # bt-device-probe.sh's own bare `bt-classify` call needs the profile
        # bin dirs on PATH -- that's where home.packages' writeShellScriptBin
        # wrapper (home/waybar/bluetooth.nix) actually lands. Confirmed live:
        # an explicit Environment=PATH= on a unit fully replaces (not merges
        # with) the systemd --user manager's environment.d-sourced default
        # PATH, so this service can't rely on that default including it.
        "PATH=${lib.makeBinPath [
          pkgs.bluez pkgs.jq pkgs.coreutils pkgs.gnused pkgs.gawk pkgs.findutils
        ]}:${scriptsDir}:${config.home.homeDirectory}/.nix-profile/bin:/etc/profiles/per-user/${config.home.username}/bin:/run/current-system/sw/bin"
      ];
      ExecStart = "${probeScript}/bin/bluetooth-device-probe";
      # gdbus monitor exiting (e.g. bluez restart) drops us out of the read
      # loop with a clean status, so "always", not "on-failure".
      Restart = "always";
      RestartSec = "2s";
    };
    Install.WantedBy = [ "graphical-session.target" ];
  };
}
