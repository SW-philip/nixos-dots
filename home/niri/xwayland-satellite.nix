{ lib, pkgs, ... }:

let
  # niri starts xwayland-satellite when an X11 client connects but never stops it after the last X
  # window closes. This does.
  idleCleanupScript = pkgs.writeShellScript "xwayland-satellite-idle-cleanup" ''
    export PATH="${lib.makeBinPath [
      pkgs.niri
      pkgs.jq
      pkgs.procps
      pkgs.gnugrep
      pkgs.coreutils
    ]}:$PATH"

    satellite_pids=$(pgrep -f '^xwayland-satellite' || true)
    [[ -z "$satellite_pids" ]] && exit 0

    still_in_use=0
    while IFS= read -r wpid; do
        if grep -qx "$wpid" <<<"$satellite_pids"; then
            still_in_use=1
            break
        fi
    done < <(niri msg --json windows 2>/dev/null | jq -r '.[].pid')

    # It gets reparented to niri, outside any unit's cgroup, so it has to be killed by pid.
    if [[ "$still_in_use" -eq 0 ]]; then
        kill $satellite_pids
    fi
    exit 0
  '';
in
{
  systemd.user.services.xwayland-satellite-idle-cleanup = {
    Unit.Description = "Kill xwayland-satellite once no XWayland windows remain";
    Service = {
      Type = "oneshot";
      ExecStart = "${idleCleanupScript}";
    };
  };

  systemd.user.timers.xwayland-satellite-idle-cleanup = {
    Unit.Description = "Periodic idle check for xwayland-satellite";
    Timer = {
      OnUnitActiveSec = "2min";
      AccuracySec = "1min";
      OnActiveSec = "2min";
    };
    Install.WantedBy = [ "timers.target" ];
  };
}
