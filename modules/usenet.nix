{ config, lib, pkgs, ports, sandbox, ... }:
# Request (Seerr) -> fetch (Sonarr/Radarr via Prowlarr indexers, SABnzbd)
# -> watch (Jellyfin) -> clean up (Maintainerr).
#
# Everything this stack downloads lands under /srv/Videos/downloads, its own
# Jellyfin libraries, so Maintainerr's deletes can never reach the rips or the
# ErsatzTV channel media. SABnzbd's working dirs sit on the same /srv
# filesystem, so imports are renames, not copies.
#
# Provider, indexer and API keys are entered in the web UIs and live in each
# service's state dir, not in git.
let
  usenet  = "/srv/usenet";
  library = "/srv/Videos/downloads";
  maintainerrData = "/var/lib/maintainerr";
  # Prowlarr and Seerr upstream use DynamicUser, whose state sits under
  # /var/lib/private. Impermanence can't give that parent the 0700 systemd
  # requires without persisting all of it, so they get fixed users instead.
  staticUsers = [ "prowlarr" "seerr" "maintainerr" ];
in
{
  # prepko and jellyfin are in `users` too; everything here stays group-writable.
  services.sonarr = {
    enable = true;
    group = "users";
    settings.server.port = ports.sonarr;
  };
  services.radarr = {
    enable = true;
    group = "users";
    settings.server.port = ports.radarr;
  };
  services.prowlarr = {
    enable = true;
    settings.server.port = ports.prowlarr;
  };

  services.sabnzbd = {
    enable = true;
    group = "users";
    # stateVersion 25.11 still defaults to the legacy hand-edited ini.
    configFile = null;
    # Servers and keys are set in the web UI; Nix settings still win on start.
    allowConfigWrite = true;
    settings = {
      misc = {
        host = "127.0.0.1";
        port = ports.sabnzbd;
        download_dir = "${usenet}/incomplete";
        complete_dir = "${usenet}/complete";
        permissions = "775";
      };
      # Sonarr and Radarr tag their jobs with these; each lands in its own dir.
      categories = {
        tv     = { name = "tv";     dir = "tv"; };
        movies = { name = "movies"; dir = "movies"; };
      };
    };
  };

  services.seerr = {
    enable = true;
    port = ports.seerr;
    stateRevision = 1;
  };

  users.users = lib.genAttrs staticUsers (name: { isSystemUser = true; group = name; }) // {
    sonarr.extraGroups = [ "users" ];
    radarr.extraGroups = [ "users" ];
  };
  users.groups = lib.genAttrs staticUsers (_: { });

  systemd.services = lib.genAttrs [ "sonarr" "radarr" "sabnzbd" ] (_: {
    unitConfig.RequiresMountsFor = [ "/srv" ];
    serviceConfig.UMask = lib.mkForce "0002";
  }) // lib.genAttrs [ "prowlarr" "seerr" ] (name: {
    serviceConfig = { DynamicUser = lib.mkForce false; User = name; Group = name; };
  }) // {
    # Upstream forks with -d, so multi-user.target waited ~8s on Python startup.
    # In the foreground it's started as soon as it execs. Upstream ships no
    # sandbox; it only writes its state dir and /srv/usenet.
    sabnzbd.serviceConfig = sandbox // {
      Type = lib.mkForce "exec";
      ExecStart = lib.mkForce "${lib.getExe config.services.sabnzbd.package} -f /var/lib/sabnzbd/sabnzbd.ini";
      ReadWritePaths = [ usenet ];
      RestrictAddressFamilies = [ "AF_INET" "AF_INET6" "AF_UNIX" ];
    };
    maintainerr = {
      description = "Maintainerr media library cleanup";
      wantedBy = [ "multi-user.target" ];
      after = [ "network.target" "jellyfin.service" ];
      environment = {
        DATA_DIR = maintainerrData;
        UI_HOSTNAME = "127.0.0.1";
        UI_PORT = toString ports.maintainerr;
        TELEMETRY = "off";
        HOME = maintainerrData;
      };
      serviceConfig = sandbox // {
        User = "maintainerr";
        Group = "maintainerr";
        StateDirectory = "maintainerr";
        ExecStart = lib.getExe pkgs.maintainerr;
        Restart = "on-failure";
        RestartSec = "15s";
        RestrictAddressFamilies = [ "AF_INET" "AF_INET6" "AF_UNIX" ];
      };
    };
  };

  systemd.tmpfiles.settings."10-usenet" = {
    ${usenet}.d                   = { mode = "2775"; user = "sabnzbd"; group = "users"; };
    "${usenet}/incomplete".d      = { mode = "2775"; user = "sabnzbd"; group = "users"; };
    "${usenet}/complete".d        = { mode = "2775"; user = "sabnzbd"; group = "users"; };
    ${library}.d                  = { mode = "2775"; user = "root";    group = "users"; };
    "${library}/tv".d             = { mode = "2775"; user = "sonarr";  group = "users"; };
    "${library}/movies".d         = { mode = "2775"; user = "radarr";  group = "users"; };
  };

  # Seerr is the one page meant for other devices; the rest stay on the desktop.
  networking.firewall.interfaces.tailscale0.allowedTCPPorts = [ ports.seerr ];

  environment.persistence."/persist".directories = [
    { directory = "/var/lib/sonarr";  user = "sonarr";  group = "users"; mode = "0750"; }
    { directory = "/var/lib/radarr";  user = "radarr";  group = "users"; mode = "0750"; }
    { directory = "/var/lib/sabnzbd"; user = "sabnzbd"; group = "users"; mode = "0750"; }
  ] ++ map (name: { directory = "/var/lib/${name}"; user = name; group = name; mode = "0750"; }) staticUsers;
}
