{ ... }:
{
  imports = [ ../../roles/impermanence.nix ];
  rootRollback.device = "/dev/mapper/luks-5cabfde8-3c98-4b1c-bc32-f69316a3f5c0";

  environment.persistence."/persist".directories = [
    "/var/lib/jellyfin-whisper"
    "/var/lib/upower"
    "/var/lib/OpenRGB"
    "/var/lib/myln"
    "/var/lib/libvirt"
    # nfsdcld client records: without them surface's NFSv4 reclaim after a
    # reboot fails and it drops its locks.
    "/var/lib/nfs"
    "/var/lib/btrfs"
    "/var/cache/jellyfin"
    # `sudo nixos-rebuild --target-host` ssh's as root.
    { directory = "/root/.ssh"; mode = "0700"; }
  ];

  environment.etc."machine-id" = {
    text = "35872b60dbfe485ca1505bc546c91848\n";
    mode = "0444";
  };
}
