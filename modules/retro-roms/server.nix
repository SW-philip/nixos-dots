# The half of ROM and save sharing that holds the data: local trees, collection
# metadata and the NFS exports. ./client.nix is the other end.
{ config, lib, pkgs, inventory, ports, ... }:
let
  # Full emulated-system list (the client filters this to its iGPU subset).
  retroSystems = import ../../lib/retro-systems.nix { inherit pkgs; };
  mkPegasusMetadata = import ../../lib/pegasus-metadata.nix { inherit pkgs; };
  surfaceIp = inventory.surface.ip;
in
{
  # ROM storage and Pegasus metadata: one directory and one metadata.pegasus.txt per system.
  # /srv/game-saves is the RetroArch save store shared by every emulation account on both hosts.
  # Group `gamesaves`, so the guest can't touch it. 2770 and setgid but not sticky: accounts
  # replace each other's saves by rename, which the sticky bit blocks. The A+ default ACL keeps
  # new files group-writable whatever the writer's umask (RetroArch writes 0644), NFS clients
  # included. See docs/superpowers/specs/2026-08-29-shared-retroarch-saves-design.md.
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

  # /srv/roms and /srv/game-saves for surface, at its Tailscale IP only; roms read-only, saves
  # read-write so both its accounts write to this one copy. all_squash with a fixed
  # anonuid/anongid gives every client the same identity whatever its local uids: 984 is
  # gamesaves, which owns the save store, and the default ACL there keeps files writable by the
  # group. See docs/superpowers/specs/2026-08-05-surface-roms-nfs-migration-design.md and
  # docs/superpowers/specs/2026-08-29-shared-retroarch-saves-design.md.
  # NFSv4 only, on the single port 2049: no rpcbind or statd, which NixOS turns on for any NFS
  # server.
  services.nfs.settings.nfsd = { vers2 = "n"; vers3 = "n"; vers4 = "y"; };
  services.rpcbind.enable = lib.mkForce false;
  # nfs-server Wants rpc-statd, which Requires rpcbind.socket; statd is v3-only.
  systemd.services.rpc-statd.enable = false;
  # /srv is nofail, so local-fs.target doesn't wait for it, and its disk takes ~3 s to mount:
  # without this nfs-server starts before /srv exists.
  systemd.services.nfs-server.after = [ "srv.mount" "tailscaled.service" ];
  # With surface's client attached, shutdown hung 90 s in nfs-server and another 90 s in
  # nfs-mountd: tailscaled is already gone, so the client never detaches. Cap both, and stop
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
