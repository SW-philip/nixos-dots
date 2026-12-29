# ~/nixos/modules/protonvpn.nix
{ config, lib, pkgs, ... }:
let
  cfg = config.protonvpn;
  secretOf = r: "protonvpn_${r}_conf";
  # interface protonvpn-<region>; the waybar/eww scripts list these names too
  names = map (r: "protonvpn-${r}") cfg.regions;
in
{
  options.protonvpn.regions = lib.mkOption {
    type = lib.types.listOf lib.types.str;
    default = [ "au" "ca" "ny" "oh" ];
    description = "Regions with a wg-quick config in secrets/shared.yaml as protonvpn_<region>_conf.";
  };

  config = lib.mkIf (cfg.regions != []) {
    sops.secrets = lib.genAttrs (map secretOf cfg.regions) (_: { sopsFile = ../secrets/shared.yaml; });

    networking.wg-quick.interfaces = lib.listToAttrs (map (r: lib.nameValuePair "protonvpn-${r}" {
      configFile = config.sops.secrets.${secretOf r}.path;
      autostart = false;
    }) cfg.regions);

    # wg-quick's full-tunnel rules (priority ~5208) sit ahead of tailscale's (5210+), so with a
    # tunnel up even 100.x traffic and tailscaled's own marked packets go out the VPN and the
    # tailnet dies. These sit ahead of both: tailnet addresses use tailscale's table, its
    # transport bypasses the tunnel. A unit hook, not wg-quick's postUp: that is ignored with configFile.
    systemd.services = lib.genAttrs (map (n: "wg-quick-${n}") names) (_: {
      postStart = ''
        ${pkgs.iproute2}/bin/ip rule add fwmark 0x80000/0xff0000 lookup main priority 5100 || true
        ${pkgs.iproute2}/bin/ip rule add to 100.64.0.0/10 lookup 52 priority 5101 || true
        ${pkgs.iproute2}/bin/ip -6 rule add to fd7a:115c:a1e0::/48 lookup 52 priority 5101 || true
        # The tunnel takes the IPv6 default route but has no IPv6 address, so every IPv6
        # connection hung until it timed out. Refuse it instead: programs fall back to IPv4 at
        # once and nothing leaks around the VPN. 51820 is wg-quick's table.
        ${pkgs.iproute2}/bin/ip -6 route replace unreachable default metric 1 table 51820 || true
      '';
      preStop = ''
        ${pkgs.iproute2}/bin/ip rule del priority 5100 || true
        ${pkgs.iproute2}/bin/ip rule del priority 5101 || true
        ${pkgs.iproute2}/bin/ip -6 rule del priority 5101 || true
        # left behind, wg-quick would see 51820 as taken and pick another table
        ${pkgs.iproute2}/bin/ip -6 route del unreachable default metric 1 table 51820 || true
      '';
    });

    # Not in trustedInterfaces: the tunnel is Proton's network, nothing here takes inbound from it.
    networking.networkmanager.unmanaged = names;

    security.sudo.extraRules = [{
      users = [ config.myConfig.user ];
      commands = lib.concatMap (name: [
        {
          command = "/run/current-system/sw/bin/systemctl start wg-quick-${name}.service";
          options = [ "NOPASSWD" ];
        }
        {
          command = "/run/current-system/sw/bin/systemctl stop wg-quick-${name}.service";
          options = [ "NOPASSWD" ];
        }
      ]) names;
    }];
  };
}
