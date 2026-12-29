# PS/Home button on any gamepad: start Pegasus if it isn't running, focus it if
# it is, and from a focused Pegasus jump back to the previous window (the game).
{ config, osConfig, pkgs, ... }:
let
  niri = "${pkgs.niri}/bin/niri";
  watcher = pkgs.writers.writePython3Bin "pegasus-controller-home" {
    libraries = [ pkgs.python3Packages.evdev ];
    flakeIgnore = [ "E501" ];
  } ''
    import ctypes
    import fcntl
    import json
    import os
    import selectors
    import struct
    import subprocess

    import evdev
    from evdev import ecodes

    NIRI = "${niri}"
    # The couch session (modules/couch.nix) has its own PS button handling.
    COUCH_TTY = "${osConfig.couch.tty or ""}"


    def is_pad(dev):
        # libvirtualhid's keyboard also advertises BTN_MODE; real pads have sticks
        caps = dev.capabilities()
        axes = [code for code, _ in caps.get(ecodes.EV_ABS, [])]
        return ecodes.BTN_MODE in caps.get(ecodes.EV_KEY, []) and ecodes.ABS_X in axes


    def only_home_button(dev):
        # A pad at rest still streams ~200 stick-jitter events a second. EVIOCSMASK drops them
        # in the kernel, for this fd only, so select() wakes for BTN_MODE and nothing else.
        # Masking type EV_SYN picks which event types pass.
        EVIOCSMASK = 0x40104593
        for ev_type, code, size in ((ecodes.EV_SYN, ecodes.EV_KEY, 8), (ecodes.EV_KEY, ecodes.BTN_MODE, 96)):
            bits = ctypes.create_string_buffer((1 << code).to_bytes(size, "little"), size)
            fcntl.ioctl(dev.fd, EVIOCSMASK, struct.pack("IIQ", ev_type, size, ctypes.addressof(bits)))


    def niri(*args):
        return subprocess.run([NIRI, "msg", *args], capture_output=True, text=True)


    def pinnacle_home():
        env = dict(os.environ, PATH="${pkgs.protobuf}/bin:" + os.environ.get("PATH", ""))
        lua = "dofile('${./pegasus-home.lua}').run('${pkgs.pegasus-frontend}/bin/pegasus-fe')"
        subprocess.run(["/run/current-system/sw/bin/pinnacle", "client", "-e", lua], env=env, timeout=10)


    def couch_showing():
        with open("/sys/class/tty/tty0/active") as f:
            return f.read().strip() == COUCH_TTY


    def home():
        if couch_showing():
            return
        if os.environ.get("XDG_CURRENT_DESKTOP") == "pinnacle":
            pinnacle_home()
            return
        try:
            windows = json.loads(niri("--json", "windows").stdout)
        except json.JSONDecodeError:
            return
        peg = [w for w in windows if "pegasus" in (w.get("app_id") or "").lower()]
        if not peg:
            niri("action", "spawn", "--", "${pkgs.pegasus-frontend}/bin/pegasus-fe")
        elif peg[0].get("is_focused"):
            niri("action", "focus-window-previous")
        else:
            niri("action", "focus-window", "--id", str(peg[0]["id"]))


    def main():
        sel = selectors.DefaultSelector()
        watched = {}
        last = set()
        while True:
            # rescan only when the device list changes: pads come and go over Bluetooth
            paths = set(evdev.list_devices())
            new, last = paths - last, paths
            for path in new:
                if path in watched:
                    continue
                try:
                    dev = evdev.InputDevice(path)
                except OSError:
                    last.discard(path)  # uaccess can land after the node appears; retry
                    continue
                if is_pad(dev):
                    only_home_button(dev)
                    watched[path] = dev
                    sel.register(dev, selectors.EVENT_READ)
                else:
                    dev.close()
            for key, _ in sel.select(timeout=5):
                dev = key.fileobj
                try:
                    events = list(dev.read())
                except OSError:
                    sel.unregister(dev)
                    del watched[dev.path]
                    dev.close()
                    continue
                for ev in events:
                    if ev.type == ecodes.EV_KEY and ev.code == ecodes.BTN_MODE and ev.value == 1:
                        home()


    main()
  '';
in
{
  systemd.user.services.pegasus-controller-home = {
    Unit = config.lib.session.unit { wayland = false; pinnacle = true; } {
      Description = "PS button opens or focuses Pegasus";
    };
    Install.WantedBy = [ "graphical-session.target" ];
    Service = {
      ExecStart = "${watcher}/bin/pegasus-controller-home";
      Restart = "always";
      RestartSec = 2;
    };
  };
}
