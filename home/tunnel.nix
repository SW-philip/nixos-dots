{ lib, pkgs, ports, ... }:
let
  tunnel = pkgs.writeShellApplication {
    name = "ssh-tunnel";
    runtimeInputs = with pkgs; [ jq (import ./rofi/menu.nix { inherit pkgs; }) openssh libnotify xdg-utils iproute2 systemd gnused gawk gnugrep coreutils ];
    runtimeEnv.TUNNEL_DEFAULT_PORT = toString ports.adguard-ui;
    text = builtins.readFile ../scripts/tunnel.sh;
  };
in
{
  home.packages = [ tunnel ];
  # The Pinnacle panel's Tunnels page: named ports to pick from (it shows only where this exists).
  xdg.dataFile."pinnacle/ports.lua".text = "return " + lib.generators.toLua { } ports + "\n";
}
