#!/usr/bin/env python3
"""Return once the login keyring is unlocked. Reads Locked, which never opens a prompt."""
import time

from jeepney import DBusAddress, MessageType, Properties
from jeepney.io.blocking import open_dbus_connection

LOGIN = DBusAddress("/org/freedesktop/secrets/collection/login", "org.freedesktop.secrets",
                    "org.freedesktop.Secret.Collection")


def unlocked(conn):
    try:
        reply = conn.send_and_get_reply(Properties(LOGIN).get("Locked"), timeout=30)
    except TimeoutError:
        return False
    return reply.header.message_type == MessageType.method_return and reply.body[0] == ("b", False)


def main():
    with open_dbus_connection("SESSION") as conn:
        while not unlocked(conn):
            time.sleep(2)


if __name__ == "__main__":
    main()
