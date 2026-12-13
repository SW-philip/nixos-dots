#!/usr/bin/env python3
"""Upload photos and videos other people sent in Messages to Immich, tagged "sent to me".

Usage: iphone-sent-photos.py <backup-dir> [--dry-run]

Reads an unencrypted iOS device backup. Skips attachments you sent, stickers,
ones never downloaded to the phone, and files already in the photo library
(byte-identical: those are photos you saved). Each upload is dated by when its
message arrived, since forwarded media often has its capture date stripped.

Env: IMMICH_URL, and the API key in ~/.config/immich/api-key.
"""

import hashlib
import json
import mimetypes
import os
import plistlib
import sqlite3
import sys
import urllib.error
import urllib.request
import uuid
from datetime import UTC, datetime
from pathlib import Path

LIBRARY = Path("/srv/prepko/Pictures/Library")
TAG = "sent to me"
STATE = Path.home() / ".local/share/iphone-messages/immich-sent.json"
KEY_FILE = Path.home() / ".config/immich/api-key"
SMS_DB = ("HomeDomain", "Library/SMS/sms.db")
MEDIA_EXT = {".jpg", ".jpeg", ".png", ".heic", ".heif", ".gif", ".webp", ".tif", ".tiff",
             ".dng", ".mov", ".mp4", ".m4v", ".3gp", ".avi"}
APPLE_EPOCH = 978307200  # 2001-01-01 UTC


def die(msg):
    sys.exit(f"iphone-sent-photos: {msg}")


def ro(path):
    return sqlite3.connect(f"file:{path}?mode=ro&immutable=1", uri=True)


def backup_file(backup, manifest, domain, rel):
    row = manifest.execute(
        "SELECT fileID FROM Files WHERE domain = ? AND relativePath = ?", (domain, rel)
    ).fetchone()
    if not row:
        return None
    path = backup / row[0][:2] / row[0]
    return path if path.is_file() else None


def message_time(raw):
    # iOS 11+ stores nanoseconds since 2001, older versions seconds
    secs = raw / 1e9 if raw > 1e11 else raw
    return datetime.fromtimestamp(APPLE_EPOCH + secs, UTC)


def received_media(backup):
    info = plistlib.loads((backup / "Manifest.plist").read_bytes())
    if info.get("IsEncrypted"):
        die("backup is encrypted; this step only reads unencrypted backups")
    manifest = ro(backup / "Manifest.db")
    sms_path = backup_file(backup, manifest, *SMS_DB)
    if not sms_path:
        die("no Messages database in this backup")
    sms = ro(sms_path)
    cols = {r[1] for r in sms.execute("PRAGMA table_info(attachment)")}
    sticker = "AND coalesce(a.is_sticker, 0) = 0" if "is_sticker" in cols else ""
    rows = sms.execute(f"""
        SELECT a.ROWID, a.filename, a.mime_type, a.transfer_name, min(m.date)
        FROM attachment a
        JOIN message_attachment_join j ON j.attachment_id = a.ROWID
        JOIN message m ON m.ROWID = j.message_id
        WHERE m.is_from_me = 0 AND a.filename IS NOT NULL {sticker}
        GROUP BY a.ROWID
    """)
    missing = 0
    for rowid, filename, mime, transfer, date in rows:
        ext = Path(filename).suffix.lower()
        if not ((mime or "").startswith(("image/", "video/")) or ext in MEDIA_EXT):
            continue
        rel = filename.split("Library/SMS/", 1)
        if len(rel) != 2:
            continue
        path = backup_file(backup, manifest, "MediaDomain", "Library/SMS/" + rel[1])
        if not path:
            missing += 1
            continue
        yield {
            "path": path,
            "name": transfer or Path(filename).name,
            "mime": mime or mimetypes.guess_type(filename)[0] or "application/octet-stream",
            "when": message_time(date or 0),
        }
    if missing:
        print(f"{missing} received attachments aren't in the backup (never downloaded to the phone)")


def digest(path, algo):
    h = hashlib.new(algo)
    with open(path, "rb") as f:
        for chunk in iter(lambda: f.read(1 << 20), b""):
            h.update(chunk)
    return h.hexdigest()


def library_matches(items):
    """Indexes of items byte-identical to a library file; compares only same-size files."""
    by_size = {}
    for i, it in enumerate(items):
        by_size.setdefault(it["path"].stat().st_size, []).append(i)
    found, hashes = set(), {}
    for root, _, files in os.walk(LIBRARY):
        for name in files:
            p = os.path.join(root, name)
            try:
                size = os.stat(p).st_size
            except OSError:
                continue
            if size not in by_size:
                continue
            lib = digest(p, "sha256")
            for i in by_size[size]:
                if i not in hashes:
                    hashes[i] = digest(items[i]["path"], "sha256")
                if hashes[i] == lib:
                    found.add(i)
    return found


class Immich:
    def __init__(self, url, key):
        self.url, self.key = url.rstrip("/"), key

    def call(self, method, path, body=None, ctype="application/json"):
        if body is not None and ctype == "application/json":
            body = json.dumps(body).encode()
        req = urllib.request.Request(self.url + "/api" + path, data=body, method=method)
        req.add_header("x-api-key", self.key)
        req.add_header("Accept", "application/json")
        if body is not None:
            req.add_header("Content-Type", ctype)
        try:
            with urllib.request.urlopen(req, timeout=600) as r:
                return json.load(r)
        except urllib.error.HTTPError as e:
            die(f"{method} {path}: HTTP {e.code} {e.read().decode(errors='replace')[:300]}")
        except urllib.error.URLError as e:
            die(f"can't reach Immich at {self.url}: {e.reason}")

    def upload(self, it):
        boundary = uuid.uuid4().hex
        when = it["when"].isoformat()
        parts = []
        for k, v in (("fileCreatedAt", when), ("fileModifiedAt", when), ("filename", it["name"])):
            parts.append(f'--{boundary}\r\nContent-Disposition: form-data; name="{k}"\r\n\r\n{v}\r\n'.encode())
        safe = it["name"].replace('"', "_")
        parts.append(
            f'--{boundary}\r\nContent-Disposition: form-data; name="assetData"; filename="{safe}"\r\n'
            f'Content-Type: {it["mime"]}\r\n\r\n'.encode()
        )
        parts.append(it["path"].read_bytes())
        parts.append(f"\r\n--{boundary}--\r\n".encode())
        return self.call("POST", "/assets", b"".join(parts), f"multipart/form-data; boundary={boundary}")


def main():
    args = [a for a in sys.argv[1:] if a != "--dry-run"]
    dry = "--dry-run" in sys.argv[1:]
    if len(args) != 1:
        die("usage: iphone-sent-photos.py <backup-dir> [--dry-run]")
    backup = Path(args[0])

    items, seen = [], set()
    for it in received_media(backup):
        h = digest(it["path"], "sha1")
        if h in seen:  # same file forwarded into several chats
            continue
        seen.add(h)
        it["sha1"] = h
        items.append(it)
    print(f"{len(items)} distinct photos/videos received")

    # Assets this tool created and tagged, by sha1: reruns skip them without
    # re-sending. A duplicate it didn't create (say, the phone app backed up a
    # photo you saved) isn't "sent to me", so it stays untagged.
    state = json.loads(STATE.read_text()) if STATE.is_file() else {}
    done = sum(it["sha1"] in state for it in items)
    items = [it for it in items if it["sha1"] not in state]
    saved = library_matches(items)
    items = [it for i, it in enumerate(items) if i not in saved]
    print(f"{done} imported on an earlier run, {len(saved)} already in the library (saved by you)")
    print(f"{len(items)} to upload, tagged \"{TAG}\"")
    if dry or not items:
        return

    if not KEY_FILE.is_file():
        die(f"put an Immich API key in {KEY_FILE} (Immich → Account Settings → API Keys)")
    immich = Immich(os.environ.get("IMMICH_URL", "http://127.0.0.1:2283"), KEY_FILE.read_text().strip())
    tag_id = immich.call("PUT", "/tags", {"tags": [TAG]})[0]["id"]

    tagged = 0
    for start in range(0, len(items), 50):
        batch = {}
        for it in items[start:start + 50]:
            res = immich.upload(it)
            if res["status"] == "created":
                batch[it["sha1"]] = res["id"]
        if batch:
            immich.call("PUT", "/tags/assets", {"tagIds": [tag_id], "assetIds": list(batch.values())})
            tagged += len(batch)
        # saved only once tagged, so an interrupted run redoes the whole batch
        state.update(batch)
        STATE.parent.mkdir(parents=True, exist_ok=True)
        STATE.write_text(json.dumps(state))
        print(f"  {min(start + 50, len(items))}/{len(items)} uploaded")
    print(f"tagged {tagged} assets \"{TAG}\"")


if __name__ == "__main__":
    main()
