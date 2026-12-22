# The tablet's way into the TV: scripts/retro-remote.py (see
# docs/superpowers/specs/2026-12-19-retro-remote-design.md). Keys and pointer go
# through virtual uinput devices, so they reach the menu, Jellyfin and a Moonlight
# stream alike; launch/quit go to the menu over /run/retro-remote/menu.sock.
{ config, pkgs, ports, ... }:
let
  python = pkgs.python3.withPackages (ps: [ ps.evdev ]);
in
{
  hardware.uinput.enable = true;
  users.users.retro.extraGroups = [ "uinput" ];

  # Anyone on the tailnet can type on the TV, so it's open on tailscale0 only.
  networking.firewall.interfaces.tailscale0.allowedTCPPorts = [ ports.retro-remote ];

  systemd.services.retro-remote = {
    description = "Tablet remote for the retro TV";
    wantedBy = [ "multi-user.target" ];
    after = [ "network.target" ];
    serviceConfig = {
      ExecStart = "${python.interpreter} ${../../scripts/retro-remote.py} ${toString ports.retro-remote}";
      User = "retro";
      # The menu binds its socket in here; a daemon restart must not unlink it.
      RuntimeDirectory = "retro-remote";
      RuntimeDirectoryPreserve = "yes";
      Restart = "on-failure";
      RestartSec = 2;
      NoNewPrivileges = true;
      ProtectSystem = "strict";
      ProtectHome = true;
    };
  };
}
