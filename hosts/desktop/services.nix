{ config, lib, pkgs, ports, ... }:

let
  # by-id: sda/sdb swap between boots, and hdparm on the wrong one hits the SSD.
  hdd = "/dev/disk/by-id/ata-ST3000DM008-2DM166_Z505GAGT";
  ssd = "/dev/disk/by-id/ata-ADATA_SU630_2J1320139530";
in
{
  # ── Services ──
  # fwupd: roles/base.nix.

  # acpid is switched on unconditionally by the nvidia driver module and has no
  # handlers here; keep it to its unix socket + acpi netlink events. No
  # ProtectSystem/syscall filter: a future handler script would need a normal
  # root environment.
  systemd.services.acpid.serviceConfig = {
    NoNewPrivileges = true;
    PrivateTmp = true;
    ProtectHome = true;
    ProtectKernelModules = true;
    ProtectKernelLogs = true;
    ProtectClock = true;
    ProtectHostname = true;
    ProtectControlGroups = true;
    RestrictRealtime = true;
    RestrictSUIDSGID = true;
    RestrictNamespaces = true;
    LockPersonality = true;
    MemoryDenyWriteExecute = true;
    SystemCallArchitectures = "native";
    RestrictAddressFamilies = [ "AF_UNIX" "AF_NETLINK" ];
  };

  # ── btrfs scrub ──
  # Root (NVMe) and backup-vault (HDD) are separate filesystems — one mount
  # per filesystem is enough since subvolumes share the underlying device.
  # backup-vault uses nofail so the scrub service has to tolerate it being absent.
  services.btrfs.autoScrub = {
    enable = true;
    interval = "monthly";
  };

  # ── Smartd (drive monitoring) ──
  services.smartd = {
    devices = let
      hddOpts = lib.concatStringsSep " " [
        "-a" "-n standby"
        "-s S/../.././02"
        "-s L/../../7/02"
        "-W 4,50,55"
        "-l error" "-l selftest"
      ];
      ssdOpts = lib.concatStringsSep " " [
        "-a"
        "-s S/../.././02"
        "-s L/../../7/02"
        "-W 4,55,65"
        "-l error" "-l selftest"
      ];
    in [
      { device = hdd; options = hddOpts; }
      { device = ssd; options = ssdOpts; }
    ];
  };

  # ── Packages ──
  environment.systemPackages = with pkgs; [
    nvtop
  ];

  # ── CPU power management ──
  powerManagement.cpuFreqGovernor = "powersave";

  # Disable APM head-parking on the HDD (ST3000DM008).
  # Load_Cycle_Count was accumulating rapidly (141k+) due to aggressive
  # APM spinning down heads during writes, causing btrfs write_io_errs.
  # APM level 255 = fully disabled; drive handles its own spindown on idle.
  systemd.services.hdparm-apm-disable = {
    description = "Disable APM head-parking on the HDD";
    wantedBy = [ "multi-user.target" ];
    after = [ "systemd-udev-settle.service" ];
    serviceConfig = {
      Type = "oneshot";
      RemainAfterExit = true;
      ExecStart = "${pkgs.hdparm}/bin/hdparm -B 255 ${hdd}";
    };
  };

  # ── Firewall ──
  # Jellyfin and iptv-serve are NOT in global allowedTCPPorts — access is via:
  #   tailscale0 (per-service ports: syncthing, sunshine, nfs, niri-bridge)
  #   enp4s0 (LAN, explicit allow below; jellyfin only from the Rokus)
  networking.firewall.interfaces."enp4s0".allowedTCPPorts =
    lib.optional config.iptv.enable ports.iptv-serve;
  # Jellyfin's plain-http port on the LAN is for the Rokus only (they can't run
  # tailscale); everything else uses https via tailscale serve (modules/jellyfin.nix).
  # Keep these addresses reserved in the router's DHCP table.
  networking.firewall.extraInputRules = ''
    iifname "enp4s0" ip saddr { 10.0.0.142, 10.0.0.66, 10.0.0.183 } tcp dport ${toString ports.jellyfin} accept
    iifname "enp4s0" udp sport 1900 accept  # uniremote SSDP replies (see hosts/surface/config.nix)
  '';

  # ── PS4/PS5 controller lightbar LED permissions ──
  # The lightbar is three LED class devices (red/green/blue) under the controller's HID node.
  # TAG+="uaccess" does nothing for them, since it sets ACLs on /dev nodes and LEDs have none, so
  # chgrp/chmod the sysfs file, as nixpkgs' brightnessctl rules do. prepko is already in "input".
  # Limited to Sony's vendor ID (054C), and the path match covers Bluetooth (uhid) and USB.
  # Used by home/ps-controller-colors.nix. The :red LED also starts its recolor oneshot, since a
  # USB plug-in sends no bluez signal.
  services.udev.extraRules = ''
    SUBSYSTEM=="leds", DEVPATH=="*:054C:*/leds/*", RUN+="${pkgs.coreutils}/bin/chgrp input /sys%p/brightness", RUN+="${pkgs.coreutils}/bin/chmod g+w /sys%p/brightness"
    SUBSYSTEM=="leds", DEVPATH=="*:054C:*/leds/*:red", ACTION=="add", TAG+="systemd", ENV{SYSTEMD_USER_WANTS}+="drmis-ps-controller-colors.service"
  '';

}
