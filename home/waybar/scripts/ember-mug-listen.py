#!/usr/bin/env python3
"""Stay connected to the Ember mug and keep its state in the cache the bar reads.

The mug announces each change (temperature, battery, liquid, charger) over the open
connection, so nothing is polled while it is in range. Out of range, or with the radio off,
this only checks back once a minute.
"""
import asyncio
import json
import os
import signal
import subprocess
import sys
import time
from pathlib import Path

DEFAULT_MAC = "00:00:00:00:00:01"
# Reading the name needs the model number, which BlueZ doesn't always have cached. It never
# changes, so it is set here instead.
MUG_NAME = "Work Mug"
CACHE_PATH = Path(os.environ.get("XDG_CACHE_HOME", Path.home() / ".cache")) / "waybar" / "ember-mug" / "status.json"

ONCE = ("meta", "firmware")
LIVE = ("battery", "current_temp", "target_temp", "led_colour", "liquid_state")
RETRY = 60        # between connection attempts
TICK = 5          # how long an announced change can wait
HEARTBEAT = 60    # rewrite the cache this often: readers call it stale after 150 s
FULL_READ = 300   # catches a missed announcement, and a link that died silently
TIMEOUT = 30      # one connect or full read


def radio_on():
    """Whether the Bluetooth adapter is powered. Off, every connect fails at once and
    bluetoothd logs four errors a try (modules/bluetooth-idle-off.nix turns it off after
    three idle minutes). If bluez can't say, assume it is on and let the connect find out."""
    try:
        proc = subprocess.run(["busctl", "get-property", "org.bluez", "/org/bluez/hci0",
                               "org.bluez.Adapter1", "Powered"],
                              capture_output=True, text=True, timeout=5, check=False)
    except (OSError, subprocess.TimeoutExpired):
        return True
    return proc.stdout.strip() != "b false"


def fields(data):
    return {
        "battery_pct": float(data.battery.percent),
        "charging": data.battery.on_charging_base,
        "current_temp": float(data.current_temp),
        "target_temp": float(data.target_temp),
        "led_colour": str(data.led_colour),
        "name": MUG_NAME,
        "liquid_state": str(data.liquid_state),
        "serial_number": data.meta.serial_number if data.meta else "",
        "firmware_version": str(data.firmware.version) if data.firmware else "",
    }


def write_cache(values, path=None, now=None):
    """Atomic (tmp file + rename), so a reader never sees a half-written file."""
    path = path or CACHE_PATH
    path.parent.mkdir(parents=True, exist_ok=True)
    payload = {"ok": values is not None, "fetched_at": time.time() if now is None else now}
    payload.update(values or {})
    tmp = path.with_suffix(f".json.tmp.{os.getpid()}")
    tmp.write_text(json.dumps(payload))
    tmp.replace(path)


async def find_mug(mac):
    from ember_mug.mug import EmberMug
    from ember_mug.scanner import find_device
    from ember_mug.utils import get_model_info_from_advertiser_data
    device, advertisement = await find_device(mac)
    if device is None:
        return None
    return EmberMug(device, get_model_info_from_advertiser_data(advertisement), use_metric=False)


async def read(mug, attrs):
    async with asyncio.timeout(TIMEOUT):
        mug.data.update_info(**{a: await getattr(mug, f"get_{a}")() for a in attrs})


def connected(mug):
    # no public accessor, and the update calls would quietly reconnect
    return mug._client is not None and mug._client.is_connected


async def follow(mug):
    """Publish the mug's state until the connection drops."""
    await read(mug, LIVE)
    try:
        await read(mug, ONCE)
    except Exception as e:  # only the serial and firmware: not worth losing the rest over
        print(f"no serial or firmware: {e!r}", flush=True)
    write_cache(fields(mug.data))
    written = full = time.monotonic()
    while True:
        await asyncio.sleep(TICK)
        if not connected(mug):
            return
        async with asyncio.timeout(TIMEOUT):
            changed = await mug.update_queued_attributes()
        now = time.monotonic()
        if now - full >= FULL_READ:
            await read(mug, LIVE)
            full = now
        if changed or now - written >= HEARTBEAT:
            write_cache(fields(mug.data))
            written = now


async def session(mac):
    """One connection, start to finish. True if the mug was reached."""
    mug = None
    reached = False
    try:
        async with asyncio.timeout(TIMEOUT):
            mug = await find_mug(mac)
            if mug is None:
                return False
            await mug._ensure_connection()
        reached = True
        print("connected", flush=True)
        await follow(mug)
        print("disconnected", flush=True)
    except Exception as e:  # bleak, D-Bus and timeouts all just mean "try again later"
        if reached:
            print(f"lost the mug: {e!r}", flush=True)
    finally:
        if mug is not None:
            await mug.disconnect()
    return reached


async def run(mac):
    while True:
        # A drop gets one quick retry before the cache says the mug is gone: `ember-mug set`
        # (the theme's LED sync) shares this connection and closes it when done.
        if radio_on() and await session(mac):
            await asyncio.sleep(TICK)
            continue
        write_cache(None)
        await asyncio.sleep(RETRY)


async def main():
    task = asyncio.current_task()
    # leave the mug properly: a client that vanishes mid-read can wedge the link
    asyncio.get_running_loop().add_signal_handler(signal.SIGTERM, task.cancel)
    try:
        await run(sys.argv[1] if len(sys.argv) > 1 else DEFAULT_MAC)
    except asyncio.CancelledError:
        write_cache(None)


if __name__ == "__main__":
    asyncio.run(main())
