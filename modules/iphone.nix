# iPhone over USB: device backups and the Messages archive (scripts/iphone-messages.sh).
{ config, pkgs, ports, ... }:
let
  iphoneMessages = pkgs.writeShellApplication {
    name = "iphone-messages";
    runtimeInputs = with pkgs; [
      libimobiledevice imessage-exporter imagemagick proton-drive-cli
      zstd gnutar coreutils findutils gnused gnugrep python3
    ];
    runtimeEnv = {
      SENT_PHOTOS = ../scripts/iphone-sent-photos.py;
      IMMICH_URL  = "http://127.0.0.1:${toString ports.immich}";
    };
    text = builtins.readFile ../scripts/iphone-messages.sh;
  };
in
{
  services.usbmuxd.enable = true;
  services.gvfs.enable = true;  # Nemo mounts the phone through GVfs's AFC backend

  environment.systemPackages = [ pkgs.libimobiledevice iphoneMessages ];

  # pairing records: without them every boot asks for Trust on the phone again
  environment.persistence."/persist".directories = [
    { directory = "/var/lib/lockdown";
      user = config.services.usbmuxd.user; group = config.services.usbmuxd.group; mode = "0700"; }
  ];
}
