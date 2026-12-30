# Proton and Google calendars, read-only, in the rail clock's popup.
{ pkgs, ... }:
let
  python = pkgs.python3.withPackages (p: [ p.icalendar p.recurring-ical-events ]);
  calendar-links = pkgs.writeShellScriptBin "calendar-links" ''
    exec ${python}/bin/python3 ${../scripts/calendar-links.py} "$@"
  '';
in
{
  home.packages = [ calendar-links ];

  systemd.user.services.calendar-links = {
    Unit = {
      Description = "Refresh the rail's linked calendars";
      ConditionPathExists = "%h/.config/horizn/calendar-links.json";
    };
    Service = {
      Type = "oneshot";
      ExecStart = "${calendar-links}/bin/calendar-links sync";
      Nice = 10;
    };
  };

  systemd.user.timers.calendar-links = {
    Unit.Description = "Refresh the rail's linked calendars";
    Timer = { OnStartupSec = "1min"; OnUnitActiveSec = "15min"; };
    Install.WantedBy = [ "timers.target" ];
  };
}
