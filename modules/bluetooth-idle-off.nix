{ pkgs, sandbox, ... }:
let
  idleOffScript = pkgs.writeShellApplication {
    name = "bluetooth-idle-off";
    runtimeInputs = [ pkgs.bluez pkgs.glib pkgs.coreutils pkgs.gnugrep ];
    text = ''
      IDLE_SECS=180
      timer_pid=""

      connected_count() {
        bluetoothctl devices Connected | wc -l
      }

      is_powered() {
        bluetoothctl show | grep -q "Powered: yes"
      }

      cancel_timer() {
        # jobs -rp, not kill -0: it lists only this shell's own running jobs, so a recycled pid
        # can't match and get someone else's process signalled.
        if [[ -n "$timer_pid" ]] && jobs -rp | grep -qx "$timer_pid"; then
          kill "$timer_pid" 2>/dev/null || true
        fi
        timer_pid=""
      }

      start_timer() {
        cancel_timer
        # kill reaches only the wrapper subshell, not a `sleep` running under it, which would live
        # on and still power off the radio. So the wrapper backgrounds the sleep, waits on it, and
        # kills it from a TERM trap.
        (
          trap 'kill "$!" 2>/dev/null; exit 0' TERM
          sleep "$IDLE_SECS" &
          wait "$!"
          bluetoothctl power off
        ) &
        timer_pid=$!
      }

      # gdbus, not a bluetoothctl REPL: see home/bluetooth-device-probe.nix. Matching the
      # interface name skips MediaControl1's own `Connected` on the same path.
      # The initial check and the loop share one brace group, so they run in one subshell with one
      # job table: a timer armed outside it could never be cancelled from the loop.
      gdbus monitor --system --dest org.bluez | {
        # Initial state sync - covers service (re)start while already idle.
        if is_powered && [[ "$(connected_count)" -eq 0 ]]; then
          start_timer
        fi

        while IFS= read -r line; do
          case "$line" in
            *"'org.bluez.Adapter1'"*"'Powered': <true>"*)
              [[ "$(connected_count)" -eq 0 ]] && start_timer
              ;;
            *"'org.bluez.Adapter1'"*"'Powered': <false>"*)
              cancel_timer
              ;;
            *"'org.bluez.Device1'"*"'Connected': <true>"*)
              cancel_timer
              ;;
            *"'org.bluez.Device1'"*"'Connected': <false>"*)
              [[ "$(connected_count)" -eq 0 ]] && start_timer
              ;;
          esac
        done
      }
    '';
  };
in
{
  systemd.services.bluetooth-idle-off = {
    description = "Power off Bluetooth after 3 minutes idle";
    after = [ "bluetooth.service" ];
    bindsTo = [ "bluetooth.service" ];
    wantedBy = [ "multi-user.target" ];
    serviceConfig = sandbox // {
      ExecStart = "${idleOffScript}/bin/bluetooth-idle-off";
      Restart = "always";
      RestartSec = 2;

      # bluetoothctl and gdbus only need the D-Bus system socket, and bluez's policy lets any user
      # call it: no capabilities, device nodes or network.
      DynamicUser = true;
      RestrictAddressFamilies = [ "AF_UNIX" ];
      MemoryDenyWriteExecute = true;
      UMask = "0077";
    };
  };
}
