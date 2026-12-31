# HP ProBook 6460b: Sandy Bridge i5-2450M, HD 3000, BCM43224 wifi (brcmsmac).
{ config, lib, pkgs, modulesPath, ... }:
{
  imports = [ (modulesPath + "/installer/scan/not-detected.nix") ];

  boot.initrd.availableKernelModules = [ "ahci" "ehci_pci" "xhci_pci" "firewire_ohci" "usb_storage" "sd_mod" "sr_mod" "sdhci_pci" ];
  boot.initrd.kernelModules = [ "i915" ]; # the splash starts at the panel's own size
  boot.kernelModules = [ "kvm-intel" ];
  # Makes the wireless button's light follow the radio. b43 can't drive this card and is
  # incompatible with the rebuilt bcma.
  boot.extraModulePackages = [ (config.boot.kernelPackages.callPackage ../../pkgs/brcmsmac-led { }) ];
  boot.blacklistedKernelModules = [ "b43" ];
  hardware.cpu.intel.updateMicrocode = lib.mkDefault config.hardware.enableRedistributableFirmware;

  # At its default APM level (128) the disk keeps parking its heads: 408,678 of
  # a rated 600,000 cycles by 2026-12-30. 254 is the least parking it offers; the drive may forget it in suspend.
  environment.etc."systemd/system-sleep/disk-apm".source = pkgs.writeShellScript "disk-apm" ''
    [ "$1" = post ] || exit 0
    ${pkgs.hdparm}/bin/hdparm -q -B 254 /dev/sda
  '';

  # The webcam comes up with no mains filter, and drops to 15 fps in lamplight.
  services.udev.extraRules = ''
    ACTION=="add", SUBSYSTEM=="video4linux", ATTRS{idVendor}=="1bcf", ATTRS{idProduct}=="2888", ENV{ID_V4L_CAPABILITIES}=="*:capture:*", RUN+="${pkgs.v4l-utils}/bin/v4l2-ctl -d $devnode -c power_line_frequency=2,exposure_dynamic_framerate=0"
    ACTION=="add|change", SUBSYSTEM=="block", KERNEL=="sda", ATTR{queue/rotational}=="1", RUN+="${pkgs.hdparm}/bin/hdparm -q -B 254 $devnode"
  '';

  fileSystems."/" = {
    device = "/dev/disk/by-label/boone-root";
    fsType = "ext4";
    options = [ "noatime" ];
  };
}
