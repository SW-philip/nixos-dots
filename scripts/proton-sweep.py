#!/usr/bin/env python3
"""Bulk actions on Proton Mail through the local Bridge (IMAP 127.0.0.1:1143).

  proton-sweep read                     # mark every unread message read
  proton-sweep spam --from @spammy.com  # move matching mail to Spam
  proton-sweep spam --unread            # move every unread message to Spam

Dry run by default; add --apply to act. Works on "All Mail", so it covers
every address tied to the account (Bridge must be in combined-address mode,
otherwise run it once per address).

Login: `proton-triage login` once (stored in the GNOME keyring).
Runbook: docs/mail-cleanup.md
"""
import argparse
import os
import sys

sys.path.insert(0, os.path.dirname(os.path.realpath(__file__)))
from proton_bridge import connect, login

SCOPE = '"All Mail"'




def search(m, criteria):
    typ, data = m.uid("SEARCH", None, *criteria)
    if typ != "OK":
        sys.exit(f"search failed: {data}")
    return data[0].split()


def show(m, uids, n=15):
    for uid in uids[:n]:
        _, d = m.uid("FETCH", uid, "(BODY.PEEK[HEADER.FIELDS (FROM SUBJECT)])")
        hdr = d[0][1].decode(errors="replace").strip().replace("\r\n", "  ")
        print("  ", hdr[:140])
    if len(uids) > n:
        print(f"   ... and {len(uids) - n} more")


def chunks(seq, size=500):
    for i in range(0, len(seq), size):
        yield seq[i : i + size]


def main():
    p = argparse.ArgumentParser()
    p.add_argument("action", choices=["read", "spam", "login"])
    p.add_argument("--from", dest="sender", action="append", default=[],
                   help="sender address or domain fragment (repeatable)")
    p.add_argument("--unread", action="store_true", help="limit to unread")
    p.add_argument("--apply", action="store_true", help="actually do it")
    a = p.parse_args()
    if a.action == "login":
        return login()

    if a.action == "spam" and not (a.sender or a.unread):
        sys.exit("spam needs --from and/or --unread; refusing to spam everything")

    m = connect()
    # All Mail is a virtual folder in Bridge; MOVE out of it is unreliable,
    # so spam works on INBOX (which already spans every address).
    scope = SCOPE if a.action == "read" else "INBOX"
    m.select(scope, readonly=not a.apply)

    crit = []
    if a.action == "read" or a.unread:
        crit.append("UNSEEN")
    if a.sender:
        # OR together multiple senders
        ors = [["FROM", f'"{s}"'] for s in a.sender]
        expr = ors[0]
        for o in ors[1:]:
            expr = ["OR"] + expr + o
        crit += expr
    uids = search(m, crit or ["ALL"])
    print(f"{len(uids)} message(s) match {' '.join(crit)} in {scope}")
    show(m, uids)

    if not uids:
        return
    if not a.apply:
        print("\ndry run — rerun with --apply")
        return

    for batch in chunks(uids):
        s = b",".join(batch).decode()
        if a.action == "read":
            m.uid("STORE", s, "+FLAGS.SILENT", r"(\Seen)")
        else:
            m.uid("MOVE", s, "Spam")
    print("done")
    m.logout()


if __name__ == "__main__":
    main()
