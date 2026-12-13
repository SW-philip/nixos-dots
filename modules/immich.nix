{ pkgs, ports, ... }:
# Immich: self-hosted photo timeline, albums, tags, faces and search over the
# photo library. Proton Drive (home/proton-backup.nix) stays the off-site copy.
#
# The library is mounted read-only as an Immich external library: Immich
# indexes it in place and can never edit or delete the originals. Its own
# files (thumbnails, encoded video, uploads, nightly DB dumps) live on the /srv
# disk, off the NVMe.
#
# Admin account, the external library (import path /mnt/library) and API keys
# are set in the web UI and live in Postgres, not in git.
let
  media   = "/srv/immich";
  library = "/srv/prepko/Pictures/Library";
  # prepko-readable copies of Immich's nightly DB dumps, for proton-backup
  dumps   = "/srv/prepko/archive/immich-db";
in
{
  services.immich = {
    enable = true;
    # firewall opens it on the tailnet only
    host = "0.0.0.0";
    port = ports.immich;
    machine-learning.port = ports.immich-ml;
    mediaLocation = media;
  };

  # /srv/prepko is 0700, so the immich user can't reach the library through it
  systemd.services.immich-server.serviceConfig.BindReadOnlyPaths = [ "${library}:/mnt/library" ];

  systemd.tmpfiles.rules = [
    "d ${media}         0700 immich immich - -"
    "d ${media}/backups 0700 immich immich - -"
    "d ${dumps}         0700 prepko users  - -"
  ];

  # Albums, tags and faces exist only in Postgres. Immich's dumps are 0600
  # (UMask 0077 beats any default ACL), so root mirrors the finished ones out,
  # each landing whole: proton-backup never re-sends a file it already has.
  systemd.paths.immich-dump-mirror = {
    wantedBy = [ "paths.target" ];
    pathConfig.PathChanged = "${media}/backups";
  };
  systemd.services.immich-dump-mirror = {
    description = "Copy Immich DB dumps where prepko can read them";
    serviceConfig.Type = "oneshot";
    path = [ pkgs.coreutils ];
    script = ''
      for f in ${media}/backups/*.sql.gz; do
        [ -e "$f" ] || continue
        name=$(basename "$f")
        [ -e "${dumps}/$name" ] && continue
        install -o prepko -g users -m 0600 "$f" "${dumps}/.$name"
        mv "${dumps}/.$name" "${dumps}/$name"
      done
      # keep what Immich keeps
      for f in ${dumps}/*.sql.gz; do
        [ -e "$f" ] || continue
        [ -e "${media}/backups/$(basename "$f")" ] || rm -f "$f"
      done
    '';
  };

  networking.firewall.interfaces.tailscale0.allowedTCPPorts = [ ports.immich ];

  environment.persistence."/persist".directories = [
    { directory = "/var/lib/postgresql"; user = "postgres"; group = "postgres"; mode = "0750"; }
    { directory = "/var/lib/immich";     user = "immich";   group = "immich";   mode = "0700"; }
    # ML models (~1-2 GB); without it they re-download every boot
    { directory = "/var/cache/immich";   user = "immich";   group = "immich";   mode = "0700"; }
    { directory = "/var/lib/redis-immich"; user = "redis-immich"; group = "redis-immich"; mode = "0700"; }
  ];
}
