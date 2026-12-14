# The half of ROM and save sharing that mounts desktop's exports (./server.nix)
# and generates its own local collection metadata.
{ config, pkgs, lib, inventory, ports, ... }:
let
  desktopIp = inventory.desktop.ip;
  # The subset of lib/retro-systems.nix this Surface's Intel iGPU can run —
  # ppsspp, vita3k + libretro cores only, no heavy standalone emulators. The list
  # stays a local value (not the NFS mount) because NFS serves symlinks
  # as-is: a metadata.pegasus.txt symlinked into desktop's /nix/store (as
  # desktop's own tmpfiles rules do) dangles on any other host, since the
  # client resolves the target in its own store. See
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
  ############################################################
  # Retro — ROM storage. The ROM *data* is desktop's export, mounted
  # read-only over NFS at /srv/roms-nfs (not /srv/roms itself — see below).
  #
  # `soft` + a short mount-timeout means Pegasus just sees an empty
  # collection instead of hanging login when surface is away from home or
  # desktop's off. All three NFS mounts here are `noauto`; desktop-mounts
  # (below) mounts them while desktop answers on 2049 and lazily unmounts them
  # when it doesn't. Not x-systemd.automount: stat-ing an automount path with
  # desktop away blocks ~10 s per touch and made eww.service's InaccessiblePaths
  # mask fail with 226/NAMESPACE. `timeo` is in deciseconds — timeo=30 is a
  # 3s per-retry timeout, not 30s.
  ############################################################
  fileSystems."/srv/roms-nfs" = desktopNfs "/srv/roms" "ro";

  # Shared RetroArch save store: desktop's /srv/game-saves, mounted read-WRITE
  # (unlike roms) so every account's saves land in one copy. Same
  # soft/nofail/automount options as the roms mount; away from home the dir is
  # simply absent and RetroArch writes locally (not auto-merged back).
  # See docs/superpowers/specs/2026-08-29-shared-retroarch-saves-design.md.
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

  ############################################################
  # Retro — /srv/roms itself stays a small LOCAL tree, not the NFS mount
  # directly. Each metadata.pegasus.txt has to resolve on the host reading
  # it, and desktop's own copy is a symlink into desktop's /nix/store —
  # NFS hands clients the symlink itself, not its target, so that link
  # dangles on surface. Pegasus's `directories:` field can point anywhere,
  # so surface generates its own local metadata pointing at the NFS data
  # path (/srv/roms-nfs/<dir>) instead of co-locating (`directories: .`)
  # the way desktop does. game_dirs.txt in home/kid is unchanged —
  # it still points at /srv/roms/<dir>.
  #
  # Owned root:root, not a per-app user — the retro kiosk account that used
  # to own this tree was retired (Pegasus is a system package now, and the
  # Retro kiosk session execs pegasus-fe by full store path regardless of
  # which account is logged in), and nothing writes into this tree at
  # runtime, it only holds generated metadata symlinks.
  ############################################################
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
