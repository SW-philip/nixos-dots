# Guard for user units that only make sense inside a niri session. niri
# --session exports XDG_CURRENT_DESKTOP (not _SESSION) after graphical-session
# starts, so the condition alone is evaluated too early and silently skips the
# whole session unless the unit is also ordered After= and tied PartOf= it.
# Usage: Unit = config.lib.session.unit { wayland = true; } { Description = "..."; };
# After = [...] adds ordering deps. wayland = true also requires WAYLAND_DISPLAY (units that talk
# to the compositor).
{ config, lib, pkgs, ... }:
{
  # An After in attrs is appended to graphical-session.target, not a replacement.
  # pinnacle = true also runs the unit in a Pinnacle session ("|" ORs the two).
  # pinnacleOnly = true runs the unit only under Pinnacle.
  config.lib.session.unit = { wayland ? false, pinnacle ? false, pinnacleOnly ? false }: attrs: {
    PartOf = [ "graphical-session.target" ];
    ConditionEnvironment = lib.optional wayland "WAYLAND_DISPLAY"
      ++ (if pinnacleOnly then [ "XDG_CURRENT_DESKTOP=pinnacle" ]
          else if pinnacle then [ "|XDG_CURRENT_DESKTOP=niri" "|XDG_CURRENT_DESKTOP=pinnacle" ]
            ++ lib.optional config.myConfig.labwc "|XDG_CURRENT_DESKTOP=labwc"
          else [ "XDG_CURRENT_DESKTOP=niri" ]);
  } // attrs // {
    After = [ "graphical-session.target" ] ++ (attrs.After or [ ]);
  };

  # ExecStopPost for daemons whose Restart= hides crashes (eww, waybar).
  # SERVICE_RESULT is "success" for a requested stop (nrs, systemctl restart),
  # so only real deaths toast.
  config.lib.session.crashToast = name: pkgs.writeShellScript "crash-toast-${name}" ''
    [ "$SERVICE_RESULT" = success ] && exit 0
    # On logout the compositor dies first, so these units "crash" too. With
    # the session stopping, notify-send waits out two D-Bus activation timeouts
    # for swaync, stalling the teardown (and greetd's greeter) ~50s.
    ${pkgs.systemd}/bin/systemctl --user is-active --quiet graphical-session.target || exit 0
    ${pkgs.coreutils}/bin/timeout 5 ${pkgs.libnotify}/bin/notify-send -u critical -a ${name} "${name} crashed" "$SERVICE_RESULT (exit ''${EXIT_STATUS:-?}); systemd is restarting it"
  '';
}
