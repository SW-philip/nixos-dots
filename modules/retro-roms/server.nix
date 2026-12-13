# The half of ROM and save sharing that holds the data: local trees, collection
# metadata and the NFS exports. ./client.nix is the other end.
{ config, pkgs, lib, inventory, ports, ... }:
let
  # Full emulated-system list (the client filters this to its iGPU subset).
  retroSystems = import ../../lib/retro-systems.nix { inherit pkgs; };
  mkPegasusMetadata = import ../../lib/pegasus-metadata.nix { inherit pkgs; };
  surfaceIp = inventory.surface.ip;
in
{
  ############################################################
  # Retro — ROM storage + Pegasus collection metadata (one directory
  # and one metadata.pegasus.txt per emulated system). No dedicated
  # kiosk account or session anymore — prepko's own niri session runs
  # Pegasus directly (home/pegasus), same retirement already done for
  # surface's `retro` account. See ./client.nix for the
  # matching NFS-client side of this.
  #
  # /srv/game-saves — shared RetroArch save store for every emulation
  # account on both hosts (desktop prepko, surface prepko/kid
  # NFS-mount it, see the export below). Group `gamesaves`, not world:
  # the guest account must not touch these. 2770 + setgid, NOT sticky:
  # accounts must be able to create, overwrite AND rename-replace each
  # other's saves, and the sticky bit blocks cross-owner rename/unlink.
  # The A+ default ACL forces every file created underneath — local or via
  # the all_squash NFS client (which writes as gid 984 = gamesaves) —
  # group-writable regardless of the writer's umask (RetroArch writes .srm
  # 0644), so any member can overwrite any save. Per-account ~/.config/retroarch/saves/ trees stay
  # in place as backups after the one-time game-save-merge.sh (archived).
  # See docs/superpowers/specs/2026-08-29-shared-retroarch-saves-design.md.
  ############################################################
  systemd.tmpfiles.rules =
    [ "d /srv/roms 0755 prepko users -"
      "d /srv/game-saves 2770 root gamesaves -"
      "A+ /srv/game-saves - - - - d:group::rwx,d:other::---,d:mask::rwx,group::rwx,other::---,mask::rwx"
    ]
    ++ (map (s: "d /srv/roms/${s.dir} 0755 prepko users -") retroSystems)
    ++ (map (s: "L+ /srv/roms/${s.dir}/metadata.pegasus.txt - - - - ${mkPegasusMetadata { inherit s; }}") retroSystems);

  users.users.${config.myConfig.user}.extraGroups = [ "gamesaves" ];
  # The old `retro` group's gid, which surface's all_squash NFS writes already carry.
  users.groups.gamesaves.gid = 984;
  # tmpfiles' A+ fixes ACLs recursively but not ownership or setgid on the
  # subdirs (without it a new save takes its writer's primary group, e.g. users).
  systemd.services.game-saves-perms = {
    description = "Keep /srv/game-saves group gamesaves with setgid dirs";
    after = [ "srv.mount" "systemd-tmpfiles-setup.service" ];
    wantedBy = [ "multi-user.target" ];
    unitConfig.RequiresMountsFor = "/srv/game-saves";
    serviceConfig.Type = "oneshot";
    script = ''
      ${pkgs.coreutils}/bin/chgrp -R gamesaves /srv/game-saves
      ${pkgs.findutils}/bin/find /srv/game-saves -type d -exec ${pkgs.coreutils}/bin/chmod 2770 {} +
      ${pkgs.findutils}/bin/find /srv/game-saves -type f -exec ${pkgs.coreutils}/bin/chmod o-rwx {} +
    '';
  };

  # NFS export of /srv/roms for surface, which no longer stores its own
  # copy of the ROMs (docs/superpowers/specs/2026-08-05-surface-roms-nfs-migration-design.md).
  # Restricted to surface's Tailscale IP; all_squash + a fixed anonuid/anongid
  # (1002:984; 984 is the gamesaves group, which owns /srv/game-saves, and
  # /srv/roms is world-readable) gives every NFS client a consistent identity regardless of
  # its own local uid/gid mapping. No firewall rule needed — tailscale0 is
  # opened on tailscale0 below.
  #
  # /srv/game-saves is exported read-WRITE (unlike roms) so surface's two
  # accounts write shared saves back to the single copy here. Same
  # all_squash identity — every NFS-written save lands 1002:984 (gamesaves),
  # and the dir's default ACL keeps it overwritable by the group.
  # See docs/superpowers/specs/2026-08-29-shared-retroarch-saves-design.md.
  ############################################################
  # v4 only: single TCP port 2049, no rpcbind/statd (NixOS turns rpcbind on for
  # any NFS server). Revert: remove the settings + mkForce lines.
  services.nfs.settings.nfsd = { vers2 = "n"; vers3 = "n"; vers4 = "y"; };
  services.rpcbind.enable = lib.mkForce false;
  # nfs-server Wants rpc-statd, which Requires rpcbind.socket; statd is v3-only.
  systemd.services.rpc-statd.enable = false;
  # /srv is nofail so local-fs.target doesn't wait for it, and its spinning-disk
  # mount takes ~3s: without this nfs-server came up ~1.4s before /srv existed.
  systemd.services.nfs-server.after = [ "srv.mount" "tailscaled.service" ];
  # Shutdown with surface's NFSv4 client attached hung 90s in nfs-server and
  # another 90s in nfs-mountd (tailscaled is already gone, so the client never
  # detaches); nvidia-persistenced stalled the same window. Cap them, and stop
  # nfs-server before tailscaled.
  systemd.services.nfs-server.serviceConfig.TimeoutStopSec = 10;
  systemd.services.nfs-mountd.serviceConfig.TimeoutStopSec = 10;
  networking.firewall.interfaces.tailscale0.allowedTCPPorts = [ ports.nfs ];
  services.nfs.server = {
    enable = true;
    exports = ''
      /srv/roms ${surfaceIp}(ro,all_squash,anonuid=1002,anongid=${toString config.users.groups.gamesaves.gid},no_subtree_check)
      /srv/game-saves ${surfaceIp}(rw,all_squash,anonuid=1002,anongid=${toString config.users.groups.gamesaves.gid},no_subtree_check)
      # anonuid/gid are prepko (1000:users) so files surface writes here are owned by prepko
      /srv/prepko ${surfaceIp}(rw,all_squash,anonuid=1000,anongid=100,no_subtree_check)
    '';
  };
}
