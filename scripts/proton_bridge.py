"""Shared Bridge IMAP login for proton-sweep / proton-triage.

The login lives in the GNOME keyring (service=proton-bridge, field=user|pass);
PROTON_BRIDGE_USER / PROTON_BRIDGE_PASS override it.
"""
import getpass
import imaplib
import os
import ssl
import subprocess
import sys

HOST, PORT = "127.0.0.1", 1143
HOW = "run `proton-triage login` (values from `protonmail-bridge --cli` -> info)"


def _keyring(field):
    try:
        r = subprocess.run(
            ["secret-tool", "lookup", "service", "proton-bridge", "field", field],
            capture_output=True, text=True, check=False)
    except FileNotFoundError:
        return None
    return r.stdout.strip() or None


def login():
    print("From `protonmail-bridge --cli` -> info (stop the service first).")
    user = input("Bridge username: ").strip()
    pw = getpass.getpass("Bridge password: ").strip()
    for field, value in (("user", user), ("pass", pw)):
        subprocess.run(
            ["secret-tool", "store", f"--label=Proton Bridge {field}",
             "service", "proton-bridge", "field", field],
            input=value, text=True, check=True)
    print("saved to the keyring")


def connect():
    user = os.environ.get("PROTON_BRIDGE_USER") or _keyring("user")
    pw = os.environ.get("PROTON_BRIDGE_PASS") or _keyring("pass")
    if not (user and pw):
        sys.exit(f"no Bridge login: {HOW}")
    ctx = ssl.create_default_context()
    ctx.check_hostname = False
    ctx.verify_mode = ssl.CERT_NONE  # Bridge's self-signed localhost cert
    try:
        m = imaplib.IMAP4(HOST, PORT)
    except ConnectionRefusedError:
        sys.exit("Bridge isn't listening: systemctl --user start protonmail-bridge")
    m.starttls(ssl_context=ctx)
    try:
        m.login(user, pw)
    except imaplib.IMAP4.error as e:
        sys.exit(f"Bridge rejected the login ({e}); {HOW}")
    return m
