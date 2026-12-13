# The pad's PS button opens Horizon, over whatever they has open. A rail feed, so
# Pinnacle starts it, restarts it and ends it with the config; one JSON line per press
# reaches binds.lua's padhome listener.
{ pkgs, ... }:
let
  watch = pkgs.writers.writePython3 "pad-home-watch" { libraries = [ pkgs.python3Packages.evdev ]; } ''
    import time

    import evdev
    from evdev import ecodes

    # Assumed, not yet seen on their pad: check with `evtest` on the surface.
    HOME_BUTTON = ecodes.BTN_MODE


    def find_pad():
        # hid-sony/hid-playstation register several nodes per pad (gamepad,
        # touchpad, motion), all "Wireless Controller": take the one with
        # the button.
        for path in evdev.list_devices():
            dev = evdev.InputDevice(path)
            keys = dev.capabilities().get(ecodes.EV_KEY, [])
            if "Wireless Controller" in dev.name and HOME_BUTTON in keys:
                return dev
        return None


    while True:
        dev = find_pad()
        if dev is None:
            time.sleep(5)
            continue
        try:
            for ev in dev.read_loop():
                pressed = ev.type == ecodes.EV_KEY and ev.value == 1
                if pressed and ev.code == HOME_BUTTON:
                    print('{"press": true}', flush=True)
        except OSError:
            pass
  '';
in
{
  pinnacle.feeds.padhome.exec = "${watch}";
}
