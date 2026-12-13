#!/usr/bin/env python3
"""Clear out bulk/work mail in Proton while keeping every personal message.

  proton-triage login                   # once: save the Bridge login
  proton-triage scan [-o senders.tsv]   # build a per-sender keep/delete list
  (edit the list: change keep <-> delete in the first column)
  proton-triage delete senders.tsv      # preview what would go to Trash
  proton-triage delete senders.tsv --only bulk   # just one class
  proton-triage delete senders.tsv --apply

How the scan decides (only "delete" rows are ever touched):
  keep   personal   you've sent mail to this address
  keep   freemail   gmail/icloud/yahoo/etc. sender with no bulk headers
  keep   review     anything unclear (custom domains, people at companies)
  delete auto       machine-looking address (verizon-notification@, email.x.com)
  delete bulk       List-Unsubscribe / Precedence: bulk / noreply-style sender

Delete never touches Sent, Drafts, Starred (flagged) messages, or any sender
not marked "delete". Matches are exact addresses parsed from From:, not
substrings. Mail goes to Trash, not gone: you can still pull it back.

Login: `proton-triage login` once (stored in the GNOME keyring).
Runbook: docs/mail-cleanup.md
"""
import argparse
import email
import email.errors
import email.header
import email.utils
import os
import re
import sys
from collections import defaultdict

sys.path.insert(0, os.path.dirname(os.path.realpath(__file__)))
from proton_bridge import connect, login

FREEMAIL = {
    "gmail.com", "googlemail.com", "icloud.com", "me.com", "mac.com",
    "yahoo.com", "ymail.com", "hotmail.com", "outlook.com", "live.com",
    "msn.com", "aol.com", "proton.me", "protonmail.com", "pm.me",
    "comcast.net", "verizon.net", "att.net", "sbcglobal.net", "gmx.com",
    "fastmail.com", "hey.com", "zoho.com", "mail.com",
}
ROBOT = re.compile(
    r"^(no-?reply|do-?not-?reply|notification|notify|alert|mailer|bounce|"
    r"newsletter|news|marketing|info|support|hello|team|updates?|digest|"
    r"receipts?|billing|accounts?|security|auto)[^@]*@", re.IGNORECASE)
# Machine words anywhere in the local part (verizon-notification@, no_reply@)
# or a sending subdomain (email.apple.com, mtxmsg.brightmls.com).
AUTO_LOCAL = re.compile(
    r"(^|[._+-])(no_?reply|reply|notifications?|alerts?|recommendations?|"
    r"surveys?|service|community|mail|matchmail|informeddelivery|messages?|"
    r"orders?|shipping|rewards|offers|deals|promo|apps)([._+-]|\d|$)", re.IGNORECASE)
AUTO_DOMAIN = re.compile(
    r"^(e|em|email|mail|mailer|news|newsletter|notifications?|alerts?|info|"
    r"txn-email|ecrm-mail|mtxmsg|connect|discover|ss\.email|sfmc\w*|"
    r"\w*mail\w*)\.", re.IGNORECASE)
# A sending subdomain alone isn't enough when the local part could be a
# person (james@mail.example.net): those stay in review.
NAMELIKE = re.compile(r"^[a-z]+([._-][a-z]+)?$")
SKIP_FOLDERS = {"All Mail", "Sent", "Drafts", "Starred", "Trash", "Spam"}
HDRS = "(FLAGS BODY.PEEK[HEADER.FIELDS (FROM TO CC SUBJECT LIST-UNSUBSCRIBE PRECEDENCE)])"


def folders(m):
    _, data = m.list()
    out = []
    for line in data:
        name = line.decode().rsplit(' "/" ', 1)[-1].strip().strip('"')
        if name in SKIP_FOLDERS or name.startswith("Labels/"):
            continue
        out.append(name)
    return out


def headers(m, mailbox):
    """Yield (uid, flags, parsed header message) for every message in mailbox."""
    typ, _ = m.select(f'"{mailbox}"', readonly=True)
    if typ != "OK":
        return
    _, data = m.uid("SEARCH", None, "ALL")
    uids = data[0].split()
    for i in range(0, len(uids), 500):
        batch = b",".join(uids[i : i + 500]).decode()
        _, resp = m.uid("FETCH", batch, HDRS)
        for j, item in enumerate(resp):
            if not isinstance(item, tuple):
                continue
            # Bridge sends UID (and possibly FLAGS) after the literal, as the
            # next untupled chunk: b' UID 1)'.
            meta = item[0].decode()
            nxt = resp[j + 1] if j + 1 < len(resp) else b""
            if isinstance(nxt, bytes):
                meta += nxt.decode(errors="replace")
            uid = re.search(r"UID (\d+)", meta)
            if not uid:
                continue
            flags = re.search(r"FLAGS \(([^)]*)\)", meta)
            yield uid.group(1), (flags.group(1) if flags else ""), email.message_from_bytes(item[1])
        print(f"\r  {mailbox}: {min(i + 500, len(uids))}/{len(uids)}", end="", file=sys.stderr)
    if uids:
        print(file=sys.stderr)


def addr(value):
    return email.utils.parseaddr(value or "")[1].lower()


def decode(value):
    try:
        return str(email.header.make_header(email.header.decode_header(value or "")))
    except (UnicodeDecodeError, LookupError, email.errors.HeaderParseError):
        return value or ""


def scan(args):
    m = connect()
    sent_to = set()
    print("reading Sent to find people you write to...", file=sys.stderr)
    for _, _, msg in headers(m, "Sent"):
        for field in ("To", "Cc"):
            for _, a in email.utils.getaddresses(msg.get_all(field, [])):
                sent_to.add(a.lower())

    stats = defaultdict(lambda: {"n": 0, "bulk": 0, "subject": ""})
    for f in folders(m):
        for _, _, msg in headers(m, f):
            a = addr(msg["From"])
            if not a:
                continue
            s = stats[a]
            s["n"] += 1
            prec = (msg["Precedence"] or "").lower()
            if msg["List-Unsubscribe"] or prec in ("bulk", "list", "junk"):
                s["bulk"] += 1
            if not s["subject"]:
                s["subject"] = " ".join(decode(msg["Subject"]).split())[:80]

    rows = []
    for a, s in stats.items():
        local, _, domain = a.rpartition("@")
        if a in sent_to:
            action, why = "keep", "personal"
        elif domain in FREEMAIL and not ROBOT.search(a):
            # A personal-provider address with list headers is usually a
            # person's own newsletter or group post: a human decides.
            action, why = ("keep", "review") if s["bulk"] else ("keep", "freemail")
        elif s["bulk"] or ROBOT.search(a):
            action, why = "delete", "bulk"
        elif AUTO_LOCAL.search(local) or (AUTO_DOMAIN.search(domain) and not NAMELIKE.match(local)):
            action, why = "delete", "auto"
        else:
            action, why = "keep", "review"
        rows.append((action, why, s["n"], a, s["subject"]))

    order = {"review": 0, "auto": 1, "bulk": 2, "freemail": 3, "personal": 4}
    rows.sort(key=lambda r: (order[r[1]], -r[2]))
    with open(args.output, "w") as fh:
        fh.write("# action\tclass\tcount\tsender\tsample subject\n")
        fh.writelines("\t".join(map(str, r)) + "\n" for r in rows)

    total = defaultdict(lambda: [0, 0])
    for action, why, n, *_ in rows:
        total[why][0] += 1
        total[why][1] += n
    for why in order:
        print(f"{why:9} {total[why][0]:6} senders {total[why][1]:8} messages")
    print(f"\nwrote {args.output} — review it, flip 'keep'/'delete', then run delete")


def delete(args):
    doomed, kept = set(), set()
    with open(args.plan) as fh:
        lines = fh.readlines()
    for line in lines:
        if line.startswith("#") or not line.strip():
            continue
        fields = line.rstrip("\n").split("\t")
        if len(fields) < 4:
            continue
        action, cls, _, sender = (f.strip() for f in fields[:4])
        if action == "delete" and (not args.only or cls in args.only):
            doomed.add(sender.lower())
        else:
            kept.add(sender.lower())
    doomed -= kept

    m = connect()
    plan = defaultdict(list)
    for f in folders(m):
        for uid, flags, msg in headers(m, f):
            if "\\Flagged" in flags:
                continue
            if addr(msg["From"]) in doomed:
                plan[f].append(uid)

    n = sum(len(v) for v in plan.values())
    for f, uids in plan.items():
        print(f"{len(uids):8}  {f}")
    print(f"{n} message(s) from {len(doomed)} sender(s) would go to Trash")
    if not args.apply:
        print("dry run — rerun with --apply")
        return
    for f, uids in plan.items():
        m.select(f'"{f}"')
        for i in range(0, len(uids), 500):
            m.uid("MOVE", ",".join(uids[i : i + 500]), "Trash")
    print("done — check Trash before emptying it")
    m.logout()


def main():
    p = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    sub = p.add_subparsers(dest="cmd", required=True)
    s = sub.add_parser("scan")
    s.add_argument("-o", "--output", default=os.path.expanduser("~/proton-senders.tsv"))
    d = sub.add_parser("delete")
    d.add_argument("plan")
    d.add_argument("--only", action="append", metavar="CLASS",
                   help="limit to rows of this class, e.g. --only bulk (repeatable)")
    d.add_argument("--apply", action="store_true")
    sub.add_parser("login", help="save the Bridge login to the keyring")
    a = p.parse_args()
    if a.cmd == "login":
        return login()
    {"scan": scan, "delete": delete}[a.cmd](a)


if __name__ == "__main__":
    main()
