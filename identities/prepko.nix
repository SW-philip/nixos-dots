{ pkgs, inventory, ... }:
let
  # from= pins a key to its origin's tailnet IP, so a copy of the file (backup,
  # snapshot, stray repo) is useless off that machine.
  pinned = host: key:
    ''from="${inventory.${host}.ip}",no-agent-forwarding,no-X11-forwarding ${key}'';
  # id_fleet also carries interactive logins between the workstations, which
  # forward the agent so key prompts land on the screen you're at (home/agent-pick.nix).
  pinnedFwd = host: key:
    ''from="${inventory.${host}.ip}",no-X11-forwarding ${key}'';
in
{
  ############################################################
  # prepko — primary user account
  ############################################################
  users.users.prepko = {
    isNormalUser = true;
    shell = pkgs.zsh;
    extraGroups = [
      "wheel"
      "networkmanager"
      "video"
      "audio"
      "input"
      "plugdev"
      "i2c"
      "bluetooth"
      "lp"
      "dialout" # USB serial (ESP32 boards)
    ];
    openssh.authorizedKeys.keys = [
      # Passphrase-protected interactive keys, kept as a break-glass path.
      (pinned "desktop" "ssh-ed25519 AAAA-REPLACE-WITH-YOUR-PUBLIC-KEY")
      (pinned "surface" "ssh-ed25519 AAAA-REPLACE-WITH-YOUR-PUBLIC-KEY")
      # Passphrase-free id_fleet, for unattended jobs (goodnight, tree-sync, fleet-status).
      (pinnedFwd "desktop" "ssh-ed25519 AAAA-REPLACE-WITH-YOUR-PUBLIC-KEY")
      (pinnedFwd "surface" "ssh-ed25519 AAAA-REPLACE-WITH-YOUR-PUBLIC-KEY")
    ];
  };
}
