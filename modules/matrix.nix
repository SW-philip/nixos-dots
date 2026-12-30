# Closed family Matrix homeserver, tailnet only.
# Spec: docs/superpowers/specs/2026-12-22-family-chat-design.md
# Accounts are made by hand in the admin room; the first one comes from the one-time
# registration token Continuwuity prints to the journal on its first start.
{ config, lib, pkgs, ports, inventory, sandbox, ... }:
let
  https = toString ports.matrix-serve-https;
  ts = "${config.services.tailscale.package}/bin/tailscale";
  baseUrl = "https://${inventory.desktop.ts}.example.ts.net:${https}";
in
{
  services.matrix-continuwuity = {
    enable = true;
    settings.global = {
      # Permanent: it is part of every account id. Nothing resolves it while federation is off.
      server_name = "chat.philipjrepko.com";
      address = [ "127.0.0.1" ];
      port = [ ports.continuwuity ];
      allow_federation = false;
      allow_registration = false;
      trusted_servers = [ ];
      allow_announcements_check = false;
      well_known.client = baseUrl;
      # Advertised OAuth makes FluffyChat log in through a browser page, which
      # kid's Firefox allowlist blocks; password login stays in the app.
      oauth.compatibility_mode = "disabled";
    };
  };

  # Upstream runs it as a DynamicUser (state under /var/lib/private), which impermanence
  # can't persist without the whole of /var/lib/private; same fix as modules/usenet.nix.
  systemd.services.continuwuity.serviceConfig = {
    DynamicUser = lib.mkForce false;
    # It exits if resolv.conf lists no nameserver, which at boot is so until tailscale connects.
    # Give it tailscale's resolver up front: it is what resolv.conf ends up with.
    BindReadOnlyPaths = [ "${pkgs.writeText "continuwuity-resolv.conf" "nameserver 100.100.100.100\n"}:/etc/resolv.conf" ];
  };
  environment.persistence."/persist".directories = [
    { directory = "/var/lib/continuwuity"; user = "continuwuity"; group = "continuwuity"; mode = "0700"; }
  ];

  networking.firewall.interfaces.tailscale0.allowedTCPPorts = [ ports.matrix-serve-https ];
  systemd.services.matrix-tailscale-serve = {
    description = "Serve the Matrix homeserver over HTTPS on the tailnet";
    wantedBy = [ "multi-user.target" ];
    after = [ "tailscaled.service" "continuwuity.service" ];
    wants = [ "tailscaled.service" ];
    # Same shape and sandbox as jellyfin-tailscale-serve (modules/jellyfin.nix).
    serviceConfig = sandbox // {
      Type = "exec";
      RemainAfterExit = true;
      ExecStart = "${pkgs.bash}/bin/sh -c '${pkgs.coreutils}/bin/timeout 2m ${ts} wait && exec ${ts} serve --bg --https=${https} http://127.0.0.1:${toString ports.continuwuity}'";
      ExecStop = "${ts} serve --https=${https} off";
      Restart = "on-failure";
      RestartSec = "30s";
      RestrictAddressFamilies = [ "AF_UNIX" "AF_NETLINK" ];
      IPAddressDeny = "any";
      MemoryDenyWriteExecute = true;
      SystemCallFilter = [ "@system-service" "~@privileged @resources" ];
      UMask = "0077";
    };
  };
}
