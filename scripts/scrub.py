#!/usr/bin/env python3
"""Replace personal identifiers with stable placeholders before text reaches a model.

  scrub.py scrub            stdin -> stdout, placeholders substituted
  scrub.py check            stdin -> exit 1 and a list of hit kinds if anything matches
  scrub.py restore          stdin -> stdout, placeholders put back (for the model's replies)
  scrub.py hook             Claude Code hook: stdin is the event JSON
                              UserPromptSubmit -> blocks a prompt holding a secret (hooks can't rewrite prompts)
                              PostToolUse(Bash) -> replaces the output the model sees with the scrubbed one

Hooks scrub secret shapes and personal terms only. Email/IP/MAC are "soft": they
appear in commands the model must be able to re-type, so they are scrubbed in
hooks only with SCRUB_SOFT=1 (the scrub/check modes always include them).

Built-in patterns catch shapes that are never fine to send (password hashes, age
and API keys, MACs). Personal *terms* (names, hostnames, mail addresses) live in
~/.config/claude-scrub/terms.tsv, one `term<TAB>PLACEHOLDER` per line, and stay
out of the repo: the list is itself the personal data.
"""
import json
import os
import re
import sys
from pathlib import Path

TERMS = Path(os.environ.get("SCRUB_TERMS", Path.home() / ".config/claude-scrub/terms.tsv"))

SOFT = {"email", "mac", "tailnet-ip", "lan-ip"}

SHAPES = [
    ("password-hash", r"\$(?:2[aby]|5|6|y)\$[./A-Za-z0-9$,=-]{20,}", "<HASH>"),
    ("age-key", r"AGE-SECRET-KEY-[A-Z0-9]{20,}|age1[a-z0-9]{58}", "<AGE_KEY>"),
    ("api-key", r"\b(?:sk-[A-Za-z0-9_-]{20,}|gh[pousr]_[A-Za-z0-9]{30,}|xox[abp]-[A-Za-z0-9-]{10,}|AKIA[0-9A-Z]{16})\b", "<API_KEY>"),
    ("private-key", r"-----BEGIN [A-Z ]*PRIVATE KEY-----[\s\S]*?-----END [A-Z ]*PRIVATE KEY-----", "<PRIVATE_KEY>"),
    ("email", r"\b[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}\b", "<EMAIL>"),
    ("mac", r"\b(?:[0-9A-Fa-f]{2}:){5}[0-9A-Fa-f]{2}\b", "<MAC>"),
    ("tailnet-ip", r"\b100\.(?:6[4-9]|[7-9]\d|1[01]\d|12[0-7])\.\d{1,3}\.\d{1,3}\b", "<TAILNET_IP>"),
    ("lan-ip", r"\b(?:192\.168|10\.\d{1,3}|172\.(?:1[6-9]|2\d|3[01]))\.\d{1,3}\.\d{1,3}\b", "<LAN_IP>"),
]


def load_terms():
    if not TERMS.is_file():
        return []
    out = []
    for line in TERMS.read_text().splitlines():
        if not line.strip() or line.startswith("#"):
            continue
        term, _, ph = line.partition("\t")
        if term and ph:
            out.append((term.strip(), ph.strip()))
    # longest first so "SW-philip" wins over "philip"
    return sorted(out, key=lambda t: -len(t[0]))


def scrub(text, soft=True):
    hits = []
    for kind, pat, ph in SHAPES:
        if kind in SOFT and not soft:
            continue
        text, n = re.subn(pat, ph, text)
        if n:
            hits.append(kind)
    for term, ph in load_terms():
        text, n = re.subn(rf"(?<!\w){re.escape(term)}(?!\w)", ph, text, flags=re.IGNORECASE)
        if n:
            hits.append("term:" + ph)
    return text, hits


def restore(text):
    for term, ph in load_terms():
        text = text.replace(ph, term)
    return text


def walk(obj, soft, hits):
    if isinstance(obj, str):
        out, h = scrub(obj, soft)
        hits.extend(h)
        return out
    if isinstance(obj, list):
        return [walk(v, soft, hits) for v in obj]
    if isinstance(obj, dict):
        return {k: walk(v, soft, hits) for k, v in obj.items()}
    return obj


def hook(raw):
    soft = os.environ.get("SCRUB_SOFT") == "1"
    ev = json.loads(raw)
    name = ev.get("hook_event_name")
    if name == "UserPromptSubmit":
        _, hits = scrub(ev.get("prompt", ""), soft=False)
        secret = [h for h in hits if not h.startswith("term:")]
        if secret:
            print(json.dumps({"decision": "block", "reason": "scrub: prompt contains " + ", ".join(sorted(set(secret))) + ". Redact it and resend."}))
    elif name == "PostToolUse" and ev.get("tool_name") == "Bash":
        hits = []
        new = walk(ev.get("tool_response"), soft, hits)
        if hits:
            print(json.dumps({"hookSpecificOutput": {"hookEventName": "PostToolUse", "updatedToolOutput": new}}))
    return 0


def main(argv):
    mode = argv[1] if len(argv) > 1 else ""
    data = sys.stdin.read()
    if mode == "scrub":
        sys.stdout.write(scrub(data)[0])
    elif mode == "check":
        _, hits = scrub(data)
        if hits:
            print(", ".join(sorted(set(hits))))
            return 1
    elif mode == "hook":
        return hook(data)
    elif mode == "restore":
        sys.stdout.write(restore(data))
    else:
        print(__doc__, file=sys.stderr)
        return 64
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
