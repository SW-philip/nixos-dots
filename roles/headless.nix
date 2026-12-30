# retro and pi: no home-manager, deployed from desktop over ssh.
{ config, lib, pkgs, inputs, ... }:
let
  user = config.myConfig.user;
in
{
  imports = [
    ./common.nix
    ./nix-hygiene.nix
  ];

  # identities/prepko.nix lists groups that don't exist here and sets zsh.
  users.users.${user} = {
    shell = lib.mkForce pkgs.bash;
    extraGroups = lib.mkForce [ "wheel" "networkmanager" ];
  };
  # Passwordless on purpose: remote deploys (nixos-rebuild --sudo over ssh) can't prompt, and
  # scoping NOPASSWD to deploy commands buys nothing since nix-env/systemd-run/switch-to-configuration
  # are root-equivalent. A wrong rule would lock out deploys.
  security.sudo.wheelNeedsPassword = false;

  # No home-manager here, so no themed ff: stock fastfetch under the usual name.
  environment.systemPackages = [ pkgs.fastfetch pkgs.ghostty.terminfo ];
  environment.shellAliases.ff = "fastfetch";

  # A post-quantum (age1pq) identity generated on the host; the SSH host key can't be one.
  # A missing file must fail activation, not mint a key nothing is encrypted to.
  sops.age.keyFile = "/var/lib/sops-nix/key.txt";
  sops.age.generateKey = false;
  sops.age.sshKeyPaths = [ ];

  services.tailscale.enable = true;
  # 26.05's 1.104 has no ML-KEM layer; peers need >= 1.106 for a post-quantum handshake.
  # drop when: retro and pi move to 26.11.
  services.tailscale.package = inputs.nixpkgs-unstable.legacyPackages.${pkgs.stdenv.hostPlatform.system}.tailscale;
  networking.firewall.checkReversePath = "loose";

  # Logs in RAM (SD card on the pi, idle fleet-status chatter on retro's SSD);
  # each host sets its own RuntimeMaxUse. extraConfig, not `settings` (roles/base.nix):
  # 26.05 has no journald.settings. drop when: retro and pi move to 26.11.
  services.journald.extraConfig = ''
    Storage=volatile
  '';
}
