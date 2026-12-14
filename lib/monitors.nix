# The desktop's two monitors, named by EDID rather than connector. Moving a cable
# to another GPU port renames the output (DP-3 became DP-1 after the 2026-12-03
# NVMe swap), and every config keyed on "DP-3" broke with it.
#
# niri and kanshi match "make model serial" directly (`id`). waybar, pandora,
# wlr-randr and niri-bridge only take connector names: resolve those at run time
# with `monitor-port left|right`.
{ pkgs }:
let
  mk = serial: rec {
    make = "Hewlett Packard";
    model = "HP P240va";
    inherit serial;
    id = "${make} ${model} ${serial}";
  };
  left = mk "CNK9080SRB";
  right = mk "CNK84621Y6";
in
{
  inherit left right;

  # The living-room TV, matched by EDID identity: matching its connector would
  # fire for anything in that port.
  tv.id = "Samsung Electric Company SAMSUNG 0x01000E00";

  # PipeWire node names: the TV's own audio, and the desk speakers' S/PDIF.
  sinks = {
    tv = "alsa_output.pci-0000_01_00.1.hdmi-stereo";
    desk = "alsa_output.pci-0000_00_1f.3.iec958-stereo";
  };

  # Prints the connector the monitor is plugged into now; exits 1 if it isn't
  # connected. wlr-output-management, so it works under niri and Pinnacle.
  port = pkgs.writeShellApplication {
    name = "monitor-port";
    runtimeInputs = [ pkgs.wlr-randr pkgs.jq ];
    text = ''
      case "''${1:-}" in
        left)  serial=${left.serial} ;;
        right) serial=${right.serial} ;;
        *) echo "usage: monitor-port left|right" >&2; exit 2 ;;
      esac
      wlr-randr --json | jq -er --arg s "$serial" 'first(.[] | select(.serial == $s) | .name)'
    '';
  };
}
