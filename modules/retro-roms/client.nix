# The half of ROM and save sharing that mounts desktop's exports (./server.nix)
# and generates its own local collection metadata.
{ config, lib, pkgs, inventory, ports, ... }:
let
  desktopIp = inventory.desktop.ip;
  # The systems this Surface's iGPU can run: ppsspp, vita3k and libretro cores. Kept here, not
  # read from the mount: NFS serves symlinks as they are, and desktop's metadata.pegasus.txt
  # points into desktop's own store. See
  # docs/superpowers/specs/2026-08-05-surface-roms-nfs-migration-design.md.
  lightDirs = [ "nes" "snes" "genesis" "gba" "nds" "psx" "n64" "saturn" "psp" "vita" "dreamcast" ];
  retroSystems = builtins.filter (s: builtins.elem s.dir lightDirs)
    (import ../../lib/retro-systems.nix { inherit pkgs; });
  mkPegasusMetadata = import ../../lib/pegasus-metadata.nix { inherit pkgs; };
  desktopNfs = export: mode: {
    device  = "${desktopIp}:${export}";
    fsType  = "nfs";
    options = [
      "nfsvers=4.2" mode "soft" "timeo=30" "retrans=2" "_netdev" "nofail"
      "noauto" "x-systemd.mount-timeout=10s"
    ];
  };
  nfsPaths = lib.attrNames (lib.filterAttrs (_: f: f.fsType == "nfs") config.fileSystems);
in
{
  # Desktop's ROMs, read-only over NFS at /srv/roms-nfs (/srv/roms is local, see below).
  # All three NFS mounts are noauto: desktop-mounts (below) mounts them while desktop answers on
  # 2049 and lazily unmounts them when it doesn't. Not x-systemd.automount, where touching the
  # path with desktop away blocks for ~10 s and breaks eww.service's InaccessiblePaths mask.
  # `soft` with a short timeout leaves Pegasus an empty collection instead of a hung login. timeo
  # is in deciseconds.
  fileSystems."/srv/roms-nfs" = desktopNfs "/srv/roms" "ro";

  # The shared RetroArch saves, read-write so every account's land in one copy. Away from home the
  # dir is absent and RetroArch writes locally; those saves aren't merged back. See
  # docs/superpowers/specs/2026-08-29-shared-retroarch-saves-design.md.
  fileSystems."/srv/game-saves" = desktopNfs "/srv/game-saves" "rw";

  # desktop's /srv/prepko (Pictures/Downloads pass-through). Inside prepko's 0700 home on purpose:
  # all_squash makes every local user prepko on this mount, so the path must not be traversable by others.
  fileSystems."/home/${config.myConfig.user}/.desktop" = desktopNfs "/srv/prepko" "rw";

  # findmnt reads mountinfo, so checking a stale mount never touches the server.
  systemd.services.desktop-mounts = {
    description = "Mount desktop's NFS exports while it is reachable";
    after = [ "tailscaled.service" "network-online.target" ];
    wants = [ "network-online.target" ];
    serviceConfig = {
      Type = "oneshot";
      ExecStart = lib.getExe (pkgs.writeShellApplication {
        name = "desktop-mounts";
        # bash for the /dev/tcp probe: a system unit's PATH has none, and without it the probe
        # always failed, so nothing was ever mounted
        runtimeInputs = [ pkgs.bash pkgs.coreutils pkgs.util-linux pkgs.systemd ];
        text = ''
          paths=(${lib.escapeShellArgs nfsPaths})
          up=false
          if timeout 2 bash -c ': </dev/tcp/${desktopIp}/${toString ports.nfs}' 2>/dev/null; then up=true; fi
          for p in "''${paths[@]}"; do
            if findmnt -rn -M "$p" >/dev/null; then
              if [ "$up" = false ]; then umount -l "$p" || true; fi
            elif [ "$up" = true ]; then
              systemctl start "$(systemd-escape -p --suffix=mount "$p")" || true
            fi
          done
        '';
      });
    };
  };
  systemd.timers.desktop-mounts = {
    wantedBy = [ "timers.target" ];
    timerConfig = { OnBootSec = "10s"; OnUnitInactiveSec = "30s"; AccuracySec = "5s"; };
  };

  # NFSv4 only: no rpcbind/statd needed (NixOS enables rpcbind for any NFS use).
  # Revert: drop this line and the nfsvers option above.
  services.rpcbind.enable = lib.mkForce false;

  # /srv/roms is a small local tree of generated metadata: desktop's copies are symlinks into its
  # own store and dangle here. Each file's `directories:` points at the data in
  # /srv/roms-nfs/<dir>. Owned by root, since nothing writes to it at runtime.
  systemd.tmpfiles.rules =
    [ "d /srv/roms 0755 root root -" ]
    ++ (map (s: "d /srv/roms/${s.dir} 0755 root root -") retroSystems)
    ++ (map (s: "L+ /srv/roms/${s.dir}/metadata.pegasus.txt - - - - ${
      mkPegasusMetadata { inherit s; name = "pegasus-metadata-surface-${s.dir}"; directories = "/srv/roms-nfs/${s.dir}"; }
    }") retroSystems);

  # Scraped metadata (Skyscraper's skyscraper*.metadata.pegasus.txt plus any
  # hand-written sidecars from add-rom.sh) lives on desktop under /srv/roms/<dir>
  # with absolute `file:`/`assets.*` paths rooted at /srv/roms. Pegasus only
  # loads sidecars from the local collection dir here, and the ROMs and media
  # are at /srv/roms-nfs, so mirror each sidecar locally with the prefix
  # rewritten. Desktop stays the single source: rerunning skyscraper-deploy.sh
  # there is picked up within the hour (or 3 min after boot) with no rebuild.
  # A dead NFS mount leaves the previous mirror in place.
  systemd.services.pegasus-sidecar-sync =
    let
      dirs = lib.concatStringsSep " " (map (s: s.dir) retroSystems);
      script = pkgs.writeShellScript "pegasus-sidecar-sync" ''
        shopt -s nullglob
        for d in ${dirs}; do
          src=/srv/roms-nfs/$d dst=/srv/roms/$d
          ls "$src" >/dev/null 2>&1 || continue
          keep=()
          for f in "$src"/*.metadata.pegasus.txt; do
            b=$(basename "$f"); keep+=("$b")
            ${pkgs.gnused}/bin/sed 's#/srv/roms/#/srv/roms-nfs/#g' "$f" > "$dst/$b.tmp" \
              && mv "$dst/$b.tmp" "$dst/$b"
          done
          for f in "$dst"/*.metadata.pegasus.txt; do
            b=$(basename "$f")
            [[ " ${"$"}{keep[*]} " == *" $b "* ]] || rm -f "$f"
          done
        done
      '';
    in {
      description = "Mirror desktop's Pegasus sidecars with NFS paths";
      after = [ "network-online.target" "tailscaled.service" ];
      wants = [ "network-online.target" ];
      # No wantedBy: a boot-time run always hit "Network is unreachable" (tailscale
      # isn't routing yet), so the timer's OnBootSec is the first real sync.
      serviceConfig = { Type = "oneshot"; ExecStart = script; };
    };
  systemd.timers.pegasus-sidecar-sync = {
    wantedBy = [ "timers.target" ];
    timerConfig = { OnBootSec = "3min"; OnUnitActiveSec = "1h"; };
  };
}
