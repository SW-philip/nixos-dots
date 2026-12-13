{ inputs, pkgs, ... }:
{
  imports = [ inputs.tether.nixosModules.default ];

  # Overlay (not inputs.tether.packages) so it builds against our nixpkgs, not the input's own copy.
  # bearer-backoff: an accepted BR/EDR dial reset the backoff, so a phone that
  # refuses every profile was redialled every 5s forever (thousands of bluetoothd
  # errors an hour). Drop once upstream counts a dial with no link as a failure.
  nixpkgs.overlays = [
    inputs.tether.overlays.default
    (_: prev: { tether = prev.tether.overrideAttrs (o: {
      patches = (o.patches or [ ]) ++ [ ../pkgs/tether/bearer-backoff.patch ];
    }); })
  ];

  programs.tether = {
    enable = true;
    package = pkgs.tether;
    wifi = { enable = true; openFirewall = true; };
    bluetooth = { enable = true; adapters = [ "hci0" ]; };
  };
}
