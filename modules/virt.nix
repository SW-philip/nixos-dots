{ config, lib, pkgs, ... }:
{
  # ── Libvirt / KVM ──

  # libvirt >= 12.2.0 sets LoadCredentialEncrypted, which needs /dev/tpmrm0. Cleared when this
  # machine had no TPM; it has one now, so this may be removable (untested).
  systemd.services.libvirtd.serviceConfig.LoadCredentialEncrypted = "";

  # No VMs run day to day: start libvirtd on demand through its sockets
  # (virt-manager and virsh connecting wake it) instead of at every boot.
  systemd.services.libvirtd.wantedBy = lib.mkForce [ ];

  virtualisation.libvirtd = {
    enable = true;
    onBoot = "ignore";
    qemu = {
      package = pkgs.qemu_kvm;
      runAsRoot = false;
      swtpm.enable = true;
    };
  };

  programs.virt-manager.enable = true;

  virtualisation.spiceUSBRedirection.enable = true;

  # libvirtd starts systemd-machined itself, so the socket finds it running and logs a failure on
  # every boot. Nothing uses the socket.
  systemd.sockets.systemd-machined.enable = false;

  # ── User access ──
  users.users.${config.myConfig.user}.extraGroups = [ "libvirtd" "kvm" ];

  # ── Packages ──
  environment.systemPackages = with pkgs; [
    virt-viewer    # remote-viewer — SPICE client
    virtiofsd      # host-side virtiofs daemon for shared folders
  ];
}
