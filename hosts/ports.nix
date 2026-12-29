# Every TCP/UDP port a service of ours listens on, fleet-wide. NixOS and
# home-manager services share one network namespace but no option tree, so
# this plain file is the one place both read from. Two names on one port
# throw at eval time, which fails every host (and scripts/check-hosts.sh).
# Add the port here first, then reference `ports.<name>`.
let
  ports = {
    ssh = 22;
    adguard-dns = 53;
    tailscale-serve-https = 443; # jellyfin, tailnet interface only
    adguard-ui = 3080;
    go-librespot = 3678;
    go-librespot-kid = 3679; # their own device, home/kid/music.nix
    qbittorrent-webui = 8080; # web UI + API, 127.0.0.1 only
    nfs = 2049; # desktop exports, tailnet only
    jackett = 9117;
    flaresolverr = 8191; # Jackett's Cloudflare helper, desktop only
    jellyfin = 8096;
    continuwuity = 6167; # matrix homeserver, 127.0.0.1 only (modules/matrix.nix)
    matrix-serve-https = 8443; # tailscale serve in front of it, tailnet only
    ersatztv = 8409;
    iptv-serve = 8765;
    sqlch-http-bridge = 8766;
    myln-inference = 8767; # systemd socket clients connect to
    myln-embedding = 8768;
    myln-inference-backend = 8769; # llama-server behind the socket
    ersatztv-logos = 8770;
    ersatztv-guide = 8771; # XMLTV for Jellyfin, posters dressed for the season
    sonarr = 8989; # modules/usenet.nix; only seerr is open on the tailnet
    radarr = 7878;
    prowlarr = 9696;
    sabnzbd = 8085; # upstream default 8080 is qbittorrent's
    seerr = 5055;
    maintainerr = 6246;
    immich = 2283; # modules/immich.nix; tailnet only
    immich-ml = 3003; # machine-learning backend, localhost
    syncthing-sync = 22000;
    sunshine = 47989; # base port; the derived ones are below
    kid-dashboard = 47823;
    retro-remote = 5140; # retro's input/launch daemon, tailnet interface only
    niri-bridge = 42420; # upstream default; desktop<->surface edge hand-off over the tailnet
  };

  # Ports a service takes implicitly. Not referenced elsewhere; listed so a
  # new entry can't land on top of them.
  derived = {
    sunshine = [ 47984 47990 48010 47998 47999 48000 48002 ]; # 47990 = web UI (base + 1)
  };

  claims =
    map (name: { inherit name; port = ports.${name}; }) (builtins.attrNames ports)
    ++ builtins.concatMap
      (name: map (port: { name = "${name} (derived)"; inherit port; }) derived.${name})
      (builtins.attrNames derived);

  byPort = builtins.groupBy (c: toString c.port) claims;
  clashes = builtins.filter (p: builtins.length byPort.${p} > 1) (builtins.attrNames byPort);
in
if clashes == [ ] then ports
else throw "hosts/ports.nix: port clash — ${
  builtins.concatStringsSep "; " (map (p: "${p}: ${builtins.concatStringsSep ", " (map (c: c.name) byPort.${p})}") clashes)
}"
