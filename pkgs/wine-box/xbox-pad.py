"""Mirror each Sony pad as an Xbox 360 one until the calling scope is empty (wine-box --pad)."""
import os
import selectors

import evdev
from evdev import AbsInfo, UInput
from evdev import ecodes as E

SONY = 0x054C
# square and triangle sit on swapped codes in the xpad layout
BUTTONS = {
    E.BTN_SOUTH: E.BTN_A, E.BTN_EAST: E.BTN_B, E.BTN_WEST: E.BTN_X, E.BTN_NORTH: E.BTN_Y,
    E.BTN_TL: E.BTN_TL, E.BTN_TR: E.BTN_TR, E.BTN_SELECT: E.BTN_SELECT, E.BTN_START: E.BTN_START,
    E.BTN_THUMBL: E.BTN_THUMBL, E.BTN_THUMBR: E.BTN_THUMBR,
}
STICKS = (E.ABS_X, E.ABS_Y, E.ABS_RX, E.ABS_RY)
TRIGGERS = (E.ABS_Z, E.ABS_RZ)
HATS = (E.ABS_HAT0X, E.ABS_HAT0Y)
CAPS = {
    # BTN_MODE only keeps SDL's button numbering right. It is never sent, or
    # pegasus-controller-home would see each PS press twice.
    E.EV_KEY: [*BUTTONS.values(), E.BTN_MODE],
    E.EV_ABS: [(a, AbsInfo(0, -32768, 32767, 16, 128, 0)) for a in STICKS]
    + [(a, AbsInfo(0, 0, 255, 0, 0, 0)) for a in TRIGGERS]
    + [(a, AbsInfo(0, -1, 1, 0, 0, 0)) for a in HATS],
}


def is_sony_pad(dev):
    caps = dev.capabilities(absinfo=False)
    return dev.info.vendor == SONY and E.BTN_SOUTH in caps.get(E.EV_KEY, []) and E.ABS_X in caps.get(E.EV_ABS, [])


def xbox():
    return UInput(CAPS, name="Microsoft X-Box 360 pad", vendor=0x045E, product=0x028E, version=0x0110, bustype=E.BUS_USB)


def alone():
    with open("/proc/self/cgroup") as f:
        path = f.read().strip().split("::", 1)[1]
    with open(f"/sys/fs/cgroup{path}/cgroup.procs") as f:
        return f.read().split() == [str(os.getpid())]


def forward(pad, ev):
    if ev.type == E.EV_KEY and ev.code in BUTTONS:
        pad.write(E.EV_KEY, BUTTONS[ev.code], ev.value)
    elif ev.type == E.EV_ABS and ev.code in STICKS:
        pad.write(E.EV_ABS, ev.code, ev.value * 257 - 32768)
    elif ev.type == E.EV_ABS and ev.code in TRIGGERS + HATS:
        pad.write(E.EV_ABS, ev.code, ev.value)
    elif ev.type == E.EV_SYN:
        pad.syn()


def release(pad):
    for code in BUTTONS.values():
        pad.write(E.EV_KEY, code, 0)
    for code in STICKS + TRIGGERS + HATS:
        pad.write(E.EV_ABS, code, 0)
    pad.syn()


def main():
    sel = selectors.DefaultSelector()
    last = set()
    # Kept for the next pad to connect: a stream reconnect replaces the DS4, and
    # the game doesn't rebind its controls to a new Xbox pad.
    # The sandbox only sees pads that exist when it starts, so make one now.
    spare = [xbox()]
    print("ready", flush=True)
    # the game's scope outlives a loader exe, so it decides when to stop
    while not alone():
        paths = set(evdev.list_devices())
        new, last = paths - last, paths
        for path in new:
            try:
                dev = evdev.InputDevice(path)
            except OSError:
                last.discard(path)  # uaccess can land after the node appears; retry
                continue
            if is_sony_pad(dev):
                pad = spare.pop() if spare else xbox()
                sel.register(dev, selectors.EVENT_READ, pad)
            else:
                dev.close()
        for key, _ in sel.select(timeout=2):
            try:
                for ev in key.fileobj.read():
                    forward(key.data, ev)
            except OSError:
                sel.unregister(key.fileobj)
                key.fileobj.close()
                release(key.data)
                spare.append(key.data)


main()
