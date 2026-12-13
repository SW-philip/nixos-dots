# The ghost account: a fresh tmpfs home per login (like guest) with a small allowlist
# bind-mounted in from /persist/ghost, a real password, and nothing else of the fleet.
# Spec: docs/superpowers/specs/2026-11-30-pinnacle-ghost-design.md §1.
{ config, lib, pkgs, ... }:
let
  user = config.users.users.ghost;
  unit = "user@${toString user.uid}.service";
  persistRoot = "/persist/ghost";

  # Relative to the home. Everything else is gone at logout.
  persisted = [
    ".local/share/keyrings"
    ".config/rclone"
    ".local/share/protonmail"
    ".config/protonmail"
    ".config/Proton Pass"
    ".local/state/ghost"
    "Drive"
  ];

  mountScript = pkgs.writeShellScript "ghost-home-up" ''
    set -eu
    mount=${pkgs.util-linux}/bin/mount
    $mount -t tmpfs -o size=${config.ghost.homeSize},mode=0700,uid=${toString user.uid},gid=${toString config.users.groups.${user.group}.gid},nosuid,nodev ghost-home ${user.home}
    ${lib.concatMapStringsSep "\n" (d: ''
      install -d -m 0700 -o ${toString user.uid} -g ${user.group} '${persistRoot}/${d}' '${user.home}/${d}'
      $mount --bind '${persistRoot}/${d}' '${user.home}/${d}'
    '') persisted}
    # install -d made the intermediate dirs (.local/share …) as root; -xdev skips the binds.
    ${pkgs.findutils}/bin/find ${user.home} -xdev ! -user ${toString user.uid} -exec chown ${toString user.uid}:${user.group} {} +
  '';
in
{
  options.ghost = {
    homeSize = lib.mkOption {
      type = lib.types.str;
      default = "2G";
      description = "tmpfs cap for ghost's home (RAM-backed: keep it small on the 8 GB surface).";
    };
    passwordFromSops = lib.mkEnableOption ''
      ghost's password from sops (`ghost_password_hash` in secrets/passwords.yaml, add it
      with `secrets add`). Off: the account is locked, so a missing key can't fail activation
    '';
  };

  imports = [ ../identities/ghost.nix ];

  config = {
    systemd.services.ghost-home = {
      description = "Fresh tmpfs home for the ghost session, with its persisted allowlist";
      requiredBy  = [ unit ];
      before      = [ unit ];
      partOf      = [ unit ];
      path        = [ pkgs.coreutils ];
      serviceConfig = {
        Type = "oneshot";
        RemainAfterExit = true;
        ExecStart = mountScript;
        # Lazy: the persisted binds sit inside the tmpfs and go with it.
        ExecStop  = "${pkgs.util-linux}/bin/umount --recursive --lazy ${user.home}";
      };
    };

    systemd.tmpfiles.rules = [ "d ${persistRoot} 0700 ${toString user.uid} ${user.group} -" ];

    services.logind.settings.Login = {
      KillUserProcesses = true;
      KillOnlyUsers     = [ "ghost" ];
      UserStopDelaySec  = 0;  # else a quick re-login inherits the previous tmpfs (see guest.nix)
    };

    services.openssh.settings.DenyUsers = [ "ghost" ];

    sops.secrets.ghost_password_hash = lib.mkIf config.ghost.passwordFromSops {
      sopsFile = ../secrets/passwords.yaml;
      neededForUsers = true;
    };
    users.users.ghost = if config.ghost.passwordFromSops
      then { hashedPasswordFile = config.sops.secrets.ghost_password_hash.path; }
      else { hashedPassword = "!"; };

    # Pinnacle is its only session; the greeter refuses any other choice.
    greetd.pinnedSessions.ghost = "pinnacle";
  };
}
