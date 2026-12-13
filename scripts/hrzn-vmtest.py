#!/usr/bin/env python3
"""hrzn-vmtest — install hrzn into a legacy-BIOS (SeaBIOS) QEMU VM from the stick ISO,
then boot the installed disk and poke at it.

  hrzn-vmtest.py iso                 build the ISO (scripts/hrzn-iso.sh; tree must be clean)
  hrzn-vmtest.py install [--mem MB]  fresh disk, unattended hrzn-install over serial
  hrzn-vmtest.py boot [--mem MB]     boot the disk in the background, type the LUKS passphrase
  hrzn-vmtest.py shot <name>         screenshot -> <state>/<name>.png
  hrzn-vmtest.py type <text>         type text + Enter on the VM's keyboard
  hrzn-vmtest.py key <qemu-key>      one key combo, e.g. ctrl-alt-f3
  hrzn-vmtest.py stop

State (ISO link, disk, logs, sockets) lives in $HRZN_VMTEST_DIR, default
~/.local/share/hrzn-vmtest: a reboot mid-test must not take the disk image with it.
The installed host is `probe`; prepko's password is `hrzntest`, the LUKS one `hrzntest123`.
"""
import argparse
import glob
import os
import re
import socket
import subprocess
import sys
import time

REPO = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
S = os.environ.get("HRZN_VMTEST_DIR", os.path.expanduser("~/.local/share/hrzn-vmtest"))
SER, MON, DISK = f"{S}/ser.sock", f"{S}/mon.sock", f"{S}/disk.qcow2"
LUKS_PASS, USER_PASS = "hrzntest123", "hrzntest"
KEYS = {" ": "spc", "-": "minus", "=": "equal", "|": "shift-backslash", "/": "slash",
        ".": "dot", ",": "comma", ">": "shift-dot", "<": "shift-comma", "_": "shift-minus",
        ":": "shift-semicolon", ";": "semicolon", "'": "apostrophe", "*": "shift-8",
        "+": "shift-equal", "~": "shift-grave_accent", "$": "shift-4", "&": "shift-7"}


def iso_path():
    isos = glob.glob(f"{S}/iso/iso/*.iso")
    if not isos:
        sys.exit("no ISO; run `hrzn-vmtest.py iso` first")
    return isos[0]


def qemu(mem, extra, background=False):
    for p in (SER, MON):
        if os.path.exists(p):
            os.unlink(p)
    args = ["qemu-system-x86_64", "-enable-kvm", "-m", str(mem), "-smp", "2",
            "-machine", "pc", "-vga", "std", "-display", "none",
            "-nic", "user,model=e1000",
            "-serial", f"unix:{SER},server,nowait",
            "-monitor", f"unix:{MON},server,nowait"] + extra
    p = subprocess.Popen(args, stdout=open(f"{S}/qemu.log", "w"), stderr=subprocess.STDOUT,  # noqa: SIM115
                         start_new_session=background)
    for _ in range(50):
        if os.path.exists(SER) and os.path.exists(MON):
            break
        time.sleep(0.2)
    return p


class Serial:
    def __init__(self):
        self.s = socket.socket(socket.AF_UNIX)
        self.s.connect(SER)
        self.s.settimeout(1)
        self.buf = b""
        self.log = open(f"{S}/serial.log", "ab")  # noqa: SIM115 — lives as long as the VM

    def wait(self, pattern, timeout):
        """Wait for a regex; returns the match. The shell echoes what we send, so a
        pattern must not match the command line itself."""
        rx = re.compile(pattern.encode())
        end = time.time() + timeout
        while time.time() < end:
            try:
                d = self.s.recv(65536)
                self.log.write(d); self.log.flush()
                self.buf += d
            except TimeoutError:
                pass
            m = rx.search(self.buf)
            if m:
                self.buf = self.buf[m.end():]
                return m
        sys.exit(f"timeout waiting for {pattern!r}; tail:\n{self.buf[-800:].decode(errors='replace')}")

    def send(self, line):
        self.s.sendall(line.encode() + b"\n")


def hmp(cmd):
    s = socket.socket(socket.AF_UNIX)
    s.connect(MON)
    s.settimeout(2)
    time.sleep(0.2)
    try:
        s.recv(65536)
    except TimeoutError:
        pass
    s.sendall(cmd.encode() + b"\n")
    time.sleep(0.3)
    try:
        return s.recv(65536).decode(errors="replace")
    except TimeoutError:
        return ""
    finally:
        s.close()


def type_text(text):
    for c in text:
        hmp(f"sendkey {KEYS.get(c) or (f'shift-{c.lower()}' if c.isupper() else c)}")
    hmp("sendkey ret")


def cmd_iso(_):
    subprocess.run([f"{REPO}/scripts/hrzn-iso.sh", f"{S}/iso"], cwd=REPO, check=True)


def cmd_install(a):
    iso = iso_path()
    for f in (DISK, f"{S}/serial.log"):
        if os.path.exists(f):
            os.unlink(f)
    h = subprocess.run(["nix", "run", "nixpkgs#mkpasswd", "--", "-m", "sha-512", USER_PASS],
                       check=True, capture_output=True, text=True).stdout.strip()
    subprocess.run(["qemu-img", "create", "-f", "qcow2", DISK, "40G"], check=True,
                   stdout=subprocess.DEVNULL)
    p = qemu(a.mem, ["-drive", f"file={DISK},if=ide,format=qcow2", "-cdrom", iso, "-boot", "d"])
    ser = Serial()
    ser.wait(r"nixos@hrzn-rescue", 300)
    time.sleep(3)
    ser.send("test -d /sys/firmware/efi && echo FW=UEFI || echo FW=BIOS")
    print("firmware:", ser.wait(r"FW=(UEFI|BIOS)\r?\n", 30).group(1).decode())
    ser.send(f"printf %s {LUKS_PASS} > /tmp/pass")
    ser.send("sudo env HRZN_NAME=probe HRZN_NICK=SWprobe HRZN_LAPTOP=yes HRZN_TOUCH=no "
             "HRZN_HIDPI=no HRZN_DISK=/dev/sda HRZN_WIPE=yes HRZN_LUKS_PASS_FILE=/tmp/pass "
             f"HRZN_TEST_HASH='{h}' hrzn-install; echo INSTALL-RC=$?")
    t0 = time.time()
    rc = int(ser.wait(r"INSTALL-RC=(\d+)", 3600).group(1))
    print(f"hrzn-install rc={rc} after {int(time.time() - t0)}s (log: {S}/serial.log)")
    ser.send("sudo sgdisk -p /dev/sda; echo PARTS-END$((1+1))")
    print(ser.wait(r"(Number[\s\S]*?)PARTS-END2", 30).group(1).decode(errors="replace").strip())
    ser.send("sudo poweroff")
    try:  # swapoff + unmounting the new disk can take a few minutes at 4 GB
        p.wait(timeout=600)
    except subprocess.TimeoutExpired:
        hmp("quit")
    sys.exit(rc)


def cmd_boot(a):
    if not os.path.exists(DISK):
        sys.exit("no disk; run `hrzn-vmtest.py install` first")
    qemu(a.mem, ["-drive", f"file={DISK},if=ide,format=qcow2", "-boot", "c"], background=True)
    time.sleep(a.luks_after)
    type_text(LUKS_PASS)
    print("booting; LUKS passphrase typed. `hrzn-vmtest.py shot <name>` to look")


def cmd_shot(a):
    ppm, png = f"{S}/{a.name}.ppm", f"{S}/{a.name}.png"
    hmp(f"screendump {ppm}")
    time.sleep(1)
    subprocess.run(["nix", "run", "nixpkgs#imagemagick", "--", ppm, png], check=True)
    os.unlink(ppm)
    print(png)


def main():
    os.makedirs(S, exist_ok=True)
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    sub = ap.add_subparsers(dest="cmd", required=True)
    sub.add_parser("iso").set_defaults(f=cmd_iso)
    for n, f in (("install", cmd_install), ("boot", cmd_boot)):
        sp = sub.add_parser(n)
        sp.add_argument("--mem", type=int, default=4096, help="MB; 4096 matches the ProBook")
        sp.set_defaults(f=f)
    sub.choices["boot"].add_argument("--luks-after", type=int, default=25,
                                     help="seconds before typing the passphrase")
    sp = sub.add_parser("shot"); sp.add_argument("name"); sp.set_defaults(f=cmd_shot)
    sp = sub.add_parser("type"); sp.add_argument("text"); sp.set_defaults(f=lambda a: type_text(a.text))
    sp = sub.add_parser("key"); sp.add_argument("combo"); sp.set_defaults(f=lambda a: hmp(f"sendkey {a.combo}"))
    sub.add_parser("stop").set_defaults(f=lambda a: hmp("quit"))
    a = ap.parse_args()
    a.f(a)


if __name__ == "__main__":
    main()
