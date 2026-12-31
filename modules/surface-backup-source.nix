# The surface's half of its backup: hourly snapshots of /home and /persist, kept here and pruned
# here. The desktop fetches them (modules/surface-backup-pull.nix).
{ config, lib, pkgs, inventory, ... }:
let
  sources = { surface-home = "/home"; surface-persist = "/persist"; };
  # Paths are limited to the snapshots, which are read-only: `btrfs send -f` could otherwise
  # write a file anywhere below an allowed path.
  allow = lib.concatMapStringsSep " " (p: "--restrict-path ${p}/.snapshots") (lib.attrValues sources);
in
{
  services.btrbk = {
    ioSchedulingClass = "idle";
    instances.hourly = {
      onCalendar = "hourly";
      snapshotOnly = true;
      settings = {
        timestamp_format = "long";
        # An incremental copy needs a snapshot both sides still have, so the weeklies cover a
        # month away from the desktop; past that the next copy is a full one.
        snapshot_preserve_min = "latest";
        snapshot_preserve = "24h 7d 4w";
        snapshot_dir = ".snapshots";
        volume = lib.mapAttrs' (name: path: lib.nameValuePair path {
          subvolume.".".snapshot_name = name;
        }) sources;
      };
    };
  };

  systemd.tmpfiles.rules = map (p: "d ${p}/.snapshots 0750 btrbk btrbk -") (lib.attrValues sources);

  # The filter runs `sudo btrfs` by name.
  environment.systemPackages = [ pkgs.btrfs-progs ];

  # The desktop logs in with its host key and can only list and send snapshots: no snapshot or
  # delete role. Not services.btrbk.sshAccess, which can't add restrict/from.
  users.users.btrbk.openssh.authorizedKeys.keys = [
    ''restrict,from="${inventory.desktop.ip}",command="${pkgs.util-linux}/bin/ionice -t -c 3 ${pkgs.coreutils}/bin/nice -n 10 ${pkgs.btrbk}/share/btrbk/scripts/ssh_filter_btrbk.sh --sudo --info --send ${allow}" ${config.programs.ssh.knownHosts.desktop.publicKey}''
  ];
}
