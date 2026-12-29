# iPhone over USB: device backups and the Messages archive (scripts/iphone-messages.sh).
{ config, lib, pkgs, ports, sandbox, ... }:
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
  # It starts as root to bind /run/usbmuxd, then drops to the usbmux user itself.
  systemd.services.usbmuxd.serviceConfig = sandbox // {
    # "+" runs outside the sandbox: the trigger writes to /sys
    ExecStartPre = lib.mkForce "+${config.systemd.package}/bin/udevadm trigger -s usb -a idVendor=05ac";
    ReadWritePaths = [ "/run" "/var/lib/lockdown" ];
    PrivateDevices = false;
    DevicePolicy = "closed";
    DeviceAllow = [ "char-usb_device rw" ];
    CapabilityBoundingSet = [ "CAP_SETUID" "CAP_SETGID" ];
    # netlink is how libusb hears about plugged-in phones; it needs the host's network namespace
    RestrictAddressFamilies = [ "AF_UNIX" "AF_NETLINK" ];
    IPAddressDeny = "any";
    MemoryDenyWriteExecute = true;
    UMask = "0077";
  };
  # Unsandboxed, usbmuxd reset this to 2775 at every start, leaving the pairing keys readable by every account.
  systemd.tmpfiles.rules = [ "z /var/lib/lockdown 0700 ${config.services.usbmuxd.user} ${config.services.usbmuxd.group} -" ];
  services.gvfs.enable = true;  # Nemo mounts the phone through GVfs's AFC backend

  environment.systemPackages = [ pkgs.libimobiledevice iphoneMessages ];

  # pairing records: without them every boot asks for Trust on the phone again
  environment.persistence."/persist".directories = [
    { directory = "/var/lib/lockdown";
      user = config.services.usbmuxd.user; group = config.services.usbmuxd.group; mode = "0700"; }
  ];
}
