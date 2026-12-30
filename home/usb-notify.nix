{ config, lib, pkgs, ... }:
let
  usbNotifyScript = pkgs.writeShellApplication {
    name = "usb-notify";
    runtimeInputs = [ pkgs.systemd pkgs.gawk pkgs.libnotify pkgs.pipewire ];
    text = ''
      # udevadm prints KEY=VALUE lines and a blank line per event: collect, then act on the blank.
      # DEVTYPE usb_device gives one toast per device, not one per interface. The hwdb name is
      # nicer but rarely there, so it falls back to udev's own, underscores cleaned up.
      udevadm monitor --udev --property --subsystem-match=usb | awk '
        /^UDEV/       { action=""; devtype=""; vendor=""; model=""; next }
        /^ACTION=/    { action = substr($0, 8) }
        /^DEVTYPE=/   { devtype = substr($0, 9) }
        /^ID_VENDOR_FROM_DATABASE=/ { vendor = substr($0, 25) }
        /^ID_MODEL_FROM_DATABASE=/  { model = substr($0, 24) }
        /^ID_VENDOR=/ {
          if (vendor == "") { vendor = substr($0, 11); gsub(/_/, " ", vendor) }
        }
        /^ID_MODEL=/ {
          if (model == "") { model = substr($0, 10); gsub(/_/, " ", model) }
        }
        /^$/ {
          if (devtype == "usb_device" && action != "") {
            label = vendor
            if (model != "") { label = (label == "" ? model : label " " model) }
            if (label == "") { label = "device" }
            print action "|" label
            fflush()
          }
          action=""; devtype=""; vendor=""; model=""
        }
      ' | while IFS='|' read -r action label; do
        case "$action" in
          add)
            notify-send -a usb -u normal "USB" "$label connected" 2>/dev/null || true
            [ -e "''${XDG_STATE_HOME:-$HOME/.local/state}/notify-quiet" ] || pw-play ${../assets/sounds/connect.wav} >/dev/null 2>&1 || true ;;
          remove)
            notify-send -a usb -u low "USB" "$label disconnected" 2>/dev/null || true
            [ -e "''${XDG_STATE_HOME:-$HOME/.local/state}/notify-quiet" ] || pw-play ${../assets/sounds/disconnect.wav} >/dev/null 2>&1 || true ;;
        esac
      done
    '';
  };
in
{
  systemd.user.services.usb-notify = {
    Unit = config.lib.session.unit { wayland = true; pinnacle = true; } {
      Description = "Notify on USB device plug/unplug";
    };
    Service = {
      ExecStart = "${usbNotifyScript}/bin/usb-notify";
      Restart = "on-failure";
      RestartSec = "2s";
    };
    Install.WantedBy = [ "graphical-session.target" ];
  };
}
