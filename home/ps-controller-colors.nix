{ config, lib, pkgs, ... }:
let
  # Gives each connected PS4/PS5 controller a lightbar colour from the palette, and the same
  # controller the same colour every time: players are numbered by first-seen MAC, persisted.
  # hid-playstation names its power_supply node by MAC, but the LED devices only by an arbitrary
  # inputN. Both sit under the controller's HID device dir, so going up from the first finds the
  # leds/ that belong to it.
  colorScript = pkgs.writeShellApplication {
    name = "ps-controller-colors";
    runtimeInputs = [ pkgs.coreutils pkgs.gnugrep ];
    text = ''
      # waybar/palette.sh is the copy drmis keeps live; theme/palette.sh is fixed at build time.
      PALETTE="$HOME/.config/waybar/palette.sh"
      [[ -f "$PALETTE" ]] || exit 0
      # shellcheck source=/dev/null
      source "$PALETTE"

      STATE_DIR="$HOME/.local/state/ps-controller-colors"
      ORDER_FILE="$STATE_DIR/order"
      mkdir -p "$STATE_DIR"
      touch "$ORDER_FILE"

      # Player 1..4: primary accent, then the secondary accents. Not FLARE
      # (it's SUN in most themes) and no surface colors (DUSK/FADE are
      # backgrounds and read as "off" on a lightbar).
      COLORS=("$SUN" "$MOON" "$STAR" "$METEOR")

      hex_channel() { # $1=#rrggbb  $2=0|1|2 (r/g/b)
        local h="''${1:1}" off=$(( $2 * 2 ))
        printf '%d' "0x''${h:off:2}"
      }

      # Locally-administered MAC (bit 1 of the first octet): a Sunshine
      # virtual pad, which gets a fresh random MAC every stream. Persisting
      # those grew the order file each session and pushed a second real
      # controller past them, so they never enter it.
      is_virtual() { (( 0x''${1:0:2} & 2 )); }

      # Prune virtual entries written before they were excluded.
      kept=""
      while IFS= read -r m; do
        [[ -n "$m" ]] && ! is_virtual "$m" && kept+="$m"$'\n'
      done < "$ORDER_FILE"
      printf '%s' "$kept" > "$ORDER_FILE"

      # The same physical controller reports the same MAC over USB
      # (hid-playstation reads it via feature report) and Bluetooth, so one
      # entry covers both connections.
      virtual_seen=0
      shopt -s nullglob
      for supply in /sys/class/power_supply/ps-controller-battery-*; do
        mac=$(basename "$supply")
        mac=$(tr '[:upper:]' '[:lower:]' <<<"''${mac#ps-controller-battery-}")

        if is_virtual "$mac"; then
          virtual_seen=$(( virtual_seen + 1 ))
          real_count=$(grep -c . "$ORDER_FILE" || true)
          index=$(( real_count + virtual_seen ))
        else
          if ! grep -qxF "$mac" "$ORDER_FILE"; then
            echo "$mac" >> "$ORDER_FILE"
          fi
          index=$(grep -m1 -nxF "$mac" "$ORDER_FILE" | cut -d: -f1)
        fi
        color="''${COLORS[$(( (index - 1) % ''${#COLORS[@]} ))]}"

        # supply -> …/<hid-id>/power_supply/ps-controller-battery-<mac>
        # (under uhid/ for Bluetooth, under usb*/ for a cable); two dirnames
        # up is the HID device dir the leds/ siblings live in.
        uhid_dir=$(dirname "$(dirname "$(readlink -f "$supply")")")
        leds_dir="$uhid_dir/leds"
        [[ -d "$leds_dir" ]] || continue

        for channel in red green blue; do
          off=0; [[ "$channel" == green ]] && off=1; [[ "$channel" == blue ]] && off=2
          raw=$(hex_channel "$color" "$off")
          leds=("$leds_dir"/*:"$channel")
          for led in "''${leds[@]}"; do
            [[ -w "$led/brightness" ]] || continue
            max=$(<"$led/max_brightness")
            echo $(( (raw * max + 127) / 255 )) > "$led/brightness"
          done
        done

        # "global" is the lightbar's master brightness on this driver —
        # without it at max the RGB mix above is invisible.
        globals=("$leds_dir"/*:global)
        for led in "''${globals[@]}"; do
          [[ -w "$led/brightness" ]] || continue
          cat "$led/max_brightness" > "$led/brightness"
        done
      done
    '';
  };

  consumer = import ./theme/theme-consumer.nix { inherit lib; } {
    name = "ps-controller-colors";
    description = "Recolor connected controller lightbars after a drmis theme change";
    exec = "${colorScript}/bin/ps-controller-colors";
  };

  watchScript = pkgs.writeShellApplication {
    name = "ps-controller-colors-watch";
    runtimeInputs = [ pkgs.glib pkgs.bluez colorScript ];
    text = ''
      # Catch-up pass: controllers already connected when this service
      # (re)starts (after nrs, after login) won't fire another Connected
      # signal for gdbus to see.
      ps-controller-colors || true

      # gdbus, not a bluetoothctl REPL: see home/bluetooth-device-probe.nix. Any connect triggers
      # a rescan; it's cheap, so there's no need to check that it's a controller.
      gdbus monitor --system --dest org.bluez | while IFS= read -r line; do
        case "$line" in
          *dev_*"'org.bluez.Device1'"*"'Connected': <true>"*)
            ps-controller-colors || true
            ;;
        esac
      done
    '';
  };
in
{
  home.packages = [ colorScript ];

  systemd.user.services.ps-controller-colors = {
    Unit = config.lib.session.unit { wayland = false; pinnacle = true; } {
      Description = "Color connected PS4/PS5 controller lightbars from the active theme palette";
    };
    Service = {
      ExecStart = "${watchScript}/bin/ps-controller-colors-watch";
      # gdbus monitor exiting (e.g. bluez restart) drops out of the read
      # loop with a clean status, so "always", not "on-failure".
      Restart = "always";
      RestartSec = "2s";
    };
    Install.WantedBy = [ "graphical-session.target" ];
  };

  # Also started by udev (SYSTEMD_USER_WANTS in hosts/desktop/services.nix)
  # when a controller's LEDs appear: a USB plug-in never fires the bluez
  # Connected signal the watcher listens for.
  systemd.user.services.drmis-ps-controller-colors = consumer.service;
  systemd.user.paths.drmis-ps-controller-colors = consumer.path;
}
