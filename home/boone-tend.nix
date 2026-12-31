# Backups, disk health and updates for Phil's dad's laptop (scripts/boone-tend.sh). It isn't a
# fleet member, so goodnight's own phases never see it.
{ pkgs, ... }:
let
  tend = pkgs.writeShellApplication {
    name = "boone-tend";
    runtimeInputs = with pkgs; [ coreutils git gnused jq nix nixos-rebuild-ng openssh rsync ];
    text = builtins.readFile ../scripts/boone-tend.sh;
  };
  unit = desc: verb: {
    Unit.Description = desc;
    Service = { Type = "oneshot"; ExecStart = "${tend}/bin/boone-tend ${verb}"; Nice = 19; };
  };
in
{
  home.packages = [ tend ];

  systemd.user.services.boone-tend = unit "Back up and update boone when it is on" "run";
  systemd.user.timers.boone-tend = {
    Unit.Description = "Try boone every hour; it does one round a day";
    Timer = { OnCalendar = "hourly"; RandomizedDelaySec = "10min"; };
    Install.WantedBy = [ "timers.target" ];
  };

  systemd.user.services.boone-check = unit "Say if boone needs a look" "check";
  systemd.user.timers.boone-check = {
    Unit.Description = "Daily look at boone's last round";
    Timer.OnCalendar = "daily";
  };
  goodnight.jobs.boone-check = { every = "day"; stage = "data"; };
}
