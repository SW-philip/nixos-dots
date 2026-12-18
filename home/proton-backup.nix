{ pkgs, ... }:
let
  backup = pkgs.writeShellApplication {
    name = "proton-backup";
    runtimeInputs = with pkgs; [ proton-drive-cli coreutils findutils gnugrep ];
    text = builtins.readFile ../scripts/proton-backup.sh;
  };
in
{
  home.packages = [ backup pkgs.proton-drive-cli ];

  # The Drive side already holds a partial Library from the 12-02 browser upload;
  # skip/merge fills it in rather than duplicating.
  xdg.configFile."proton-backup/sources".text = ''
    /srv/prepko/Pictures/Library /my-files/Library
    # off Proton for now, by Phil's choice (2026-12-11):
    # /srv/prepko/iPhone/archives  /my-files/iPhone     flat
    /srv/prepko/archive/immich-db /my-files/Immich-db  flat
  '';

  goodnight.jobs.proton-backup = { every = "day"; stage = "long"; };

  # The CLI's session lives in gnome-keyring, which stays locked after a reboot
  # until the lock screen is unlocked (hosts/desktop/config.nix).
  systemd.user.services.proton-backup = {
    Unit.Description = "Upload new photos to Proton Drive";
    Service = {
      Type = "oneshot";
      ExecStart = "${backup}/bin/proton-backup";
      Nice = 19;
      IOSchedulingClass = "idle";
    };
  };

  systemd.user.timers.proton-backup = {
    Unit.Description = "Nightly Proton Drive upload";
    Timer = { OnCalendar = "daily"; RandomizedDelaySec = "1h"; Persistent = true; };
    Install.WantedBy = [ "timers.target" ];
  };
}
