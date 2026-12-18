# A workstation made by horizn-install (scripts/horizn-install.sh): everything but the hardware.
# Disks are found by GPT partlabel, so every such host shares this file unchanged.
{ config, lib, pkgs, ... }:
let
  biosDisk = config.horizn.biosDisk;
in
{
  imports = [
    ./base.nix
    ./impermanence.nix
    ./wifi-home.nix
  ];

  # Pre-UEFI firmware (e.g. a 2011 ProBook) can't run lanzaboote: GRUB from the MBR,
  # an unencrypted ext4 /boot, and the disk passphrase at every boot.
  options.horizn.biosDisk = lib.mkOption {
    type = lib.types.nullOr lib.types.str;
    default = null;
    description = "Disk GRUB is installed to on a legacy-BIOS host; null = UEFI + lanzaboote.";
  };

  config = lib.mkMerge [
  {
  rootRollback.device = "/dev/mapper/cryptroot";

  # Passphrase until enroll-secureboot-tpm2 adds a TPM2 slot; no TPM, no change.
  boot.initrd.luks.devices.cryptroot = {
    device = "/dev/disk/by-partlabel/horizn-luks";
    allowDiscards = true;
    crypttabExtraOpts = [ "tpm2-device=auto" "tpm2-pcrs=7" ];
  };

  fileSystems = let
    sub = name: extra: {
      device = "/dev/mapper/cryptroot";
      fsType = "btrfs";
      options = [ "subvol=${name}" "compress=zstd" "noatime" ];
    } // extra;
  in {
    "/"        = sub "@" { };
    "/home"    = sub "@home" { };
    "/nix"     = sub "@nix" { neededForBoot = true; };
    "/persist" = sub "@persist" { neededForBoot = true; };
    "/boot" = if biosDisk == null then {
      device = "/dev/disk/by-partlabel/horizn-esp";
      fsType = "vfat";
      options = [ "fmask=0077" "dmask=0077" ];
    } else {
      device = "/dev/disk/by-partlabel/horizn-boot";
      fsType = "ext4";
    };
  };

  swapDevices = [ ];

  # base.nix leaves devices to each host; the installer doesn't know which one it got.
  services.smartd.autodetect = lib.mkForce true;
  }

  (lib.mkIf (biosDisk == null) {
  # The installer's closing note sends you here once the host has booted.
  environment.systemPackages = [
    (pkgs.runCommand "enroll-secureboot-tpm2" { } ''
      install -Dm755 ${../scripts/enroll-secureboot-tpm2.sh} $out/bin/enroll-secureboot-tpm2
    '')
  ];
  })

  (lib.mkIf (biosDisk != null) {
  boot.lanzaboote.enable = lib.mkForce false;
  boot.loader.efi.canTouchEfiVariables = lib.mkForce false;
  boot.loader.grub = {
    enable = true;
    device = biosDisk;
    configurationLimit = 10;
  };
  })
  ];
}
