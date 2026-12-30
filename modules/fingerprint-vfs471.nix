# The Validity VFS471 swipe reader (138a:003c, 2011-ish HP laptops) at the login and lock
# screens. The password box comes first: a password works as before, and Enter on an
# empty box waits for a finger. sudo and polkit stay password-only.
# Enrol: the Fingerprint window (fingerprint-setup), or sudo fprintd-enroll -f right-index-finger <user>
{ config, lib, pkgs, ... }:
let
  driver = pkgs.validity-vfs471;
  state = "/var/lib/vfs471/ValidityPersistentData";
  ready = "/tmp/vcsSemKey_ServiceReady";
  fprintd = pkgs.fprintd.override { libfprint = pkgs.libfprint-vfs471; };

  # Anything typed was a wrong password by the time this runs: fail now, not after a swipe.
  emptyBox = pkgs.writeShellScript "pam-empty-box" ''
    IFS= read -r -n 1 c 2>/dev/null
    [ -z "$c" ]
  '';
  swipe = service: let unix = config.security.pam.services.${service}.rules.auth.unix.order; in {
    rules.auth.fprint-asked = {
      order = unix + 10;
      control = "[success=ignore default=1]"; # 1: skip the swipe, on to pam_deny
      modulePath = "${config.security.pam.package}/lib/security/pam_exec.so";
      args = [ "quiet" "expose_authtok" "${emptyBox}" ];
    };
    rules.auth.fprint-swipe = {
      order = unix + 20;
      control = "sufficient";
      modulePath = "${fprintd}/lib/security/pam_fprintd.so";
      args = [ "max-tries=2" "timeout=10" ];
    };
  };
in
{
  services.fprintd = {
    enable = true;
    enablePam = false;
    package = fprintd;
  };
  # greetd's stack is login's.
  security.pam.services = lib.genAttrs [ "login" "gtklock" ] swipe;
  greetd.passwordHint = "Password, or Enter to swipe";

  systemd.tmpfiles.rules = [
    "d /var/lib/vfs471 0700 root root -"
    "f ${state} 0600 root root -"
  ];

  # Closed code from 2017 that wants root: it gets the USB bus, its state file and nothing else.
  systemd.services.vfs471 = {
    description = "Validity VFS471 fingerprint reader";
    wantedBy = [ "multi-user.target" ];
    after = [ "systemd-tmpfiles-setup.service" ];
    path = [ pkgs.coreutils ];
    serviceConfig = {
      Type = "forking";
      ExecStartPre = "${pkgs.coreutils}/bin/rm -f ${ready}";
      ExecStart = "${driver}/bin/vcsFPService";
      # Stopped while waiting for a finger, it hangs at the next start and is fine at the one after.
      ExecStartPost = pkgs.writeShellScript "vfs471-ready" ''
        for _ in {1..16}; do [ -e ${ready} ] && exit 0; sleep 0.5; done
        echo "no answer from the reader, starting again"
        exit 1
      '';
      Restart = "on-failure";
      RestartSec = 1;
      # Paths compiled into it.
      TemporaryFileSystem = "/usr/sbin";
      BindReadOnlyPaths = "${driver}/share/validity/HPUsbVFS471.img:/usr/sbin/HPUsbVFS471.img";
      BindPaths = "${state}:/etc/ValidityPersistentData";
      # It talks to vfs-capture through /tmp and SysV shared memory, both world-writable.
      PrivateTmp = true;
      PrivateIPC = true;
      PrivateNetwork = true;
      DevicePolicy = "closed";
      DeviceAllow = "char-usb_device rw";
      ProtectSystem = "strict";
      ProtectHome = true;
      ProtectKernelTunables = true;
      ProtectKernelModules = true;
      ProtectKernelLogs = true;
      ProtectControlGroups = true;
      NoNewPrivileges = true;
      CapabilityBoundingSet = "";
      RestrictAddressFamilies = [ "AF_UNIX" "AF_NETLINK" ];
      MemoryMax = "64M";
    };
  };
  systemd.services.fprintd = {
    requires = [ "vfs471.service" ];
    after = [ "vfs471.service" ];
    unitConfig.JoinsNamespaceOf = "vfs471.service";
    serviceConfig.PrivateIPC = true;
  };

  # The reader loses its firmware over suspend; a fresh start loads it again.
  environment.etc."systemd/system-sleep/vfs471".source = pkgs.writeShellScript "vfs471-sleep" ''
    case "$1" in
      pre)  ${config.systemd.package}/bin/systemctl stop vfs471.service ;;
      post) ${config.systemd.package}/bin/systemctl --no-block start vfs471.service ;;
    esac
  '';
}
