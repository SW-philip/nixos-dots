"""A plain-text draft on disk. ~/Documents syncs between hosts, so the file can
change underneath us: whatever was there is always kept, never overwritten."""

import os
from datetime import datetime
from pathlib import Path

KEEP_SNAPSHOTS = 50
SIDE_COPIES = (".other-", ".sync-conflict-")


def drafts(folder):
    return [p for p in Path(folder).glob("*.txt")
            if p.is_file() and not any(s in p.name for s in SIDE_COPIES)]


def latest(folder):
    return max(drafts(folder), key=lambda p: p.stat().st_mtime, default=None)


def fresh(folder, today):
    """An unused dated path: 2026-12-17.txt, then 2026-12-17-2.txt."""
    path, n = Path(folder) / f"{today.isoformat()}.txt", 2
    while path.exists():
        path, n = Path(folder) / f"{today.isoformat()}-{n}.txt", n + 1
    return path


def unused(path):
    n, out = 2, path
    while out.exists():
        out, n = path.with_name(f"{path.stem}-{n}{path.suffix}"), n + 1
    return out


def write_atomic(path, data):
    path.parent.mkdir(parents=True, exist_ok=True)
    tmp = path.with_name(f".{path.name}.tmp")  # syncthing ignores *.tmp
    try:
        with open(tmp, "wb") as f:
            f.write(data)
            f.flush()
            os.fsync(f.fileno())
        if path.exists():
            os.chmod(tmp, path.stat().st_mode & 0o777)
        os.replace(tmp, path)
    finally:
        tmp.unlink(missing_ok=True)


class Draft:
    def __init__(self, path, snapshots):
        self.path = Path(path).resolve()  # os.replace on a symlink would replace the link
        self.snapshots = Path(snapshots) / self.path.stem
        self.saved = self._read()  # bytes last known on disk; None while there is no file
        self.text = (self.saved or b"").decode("utf-8")

    def _read(self):
        try:
            return self.path.read_bytes()
        except FileNotFoundError:
            return None

    def changed_elsewhere(self):
        """The file's new text if something else rewrote it since our last read or save."""
        disk = self._read()
        if disk is None or disk == self.saved:
            return None
        return disk.decode("utf-8", "replace")

    def reload(self):
        self.saved = self._read()
        self.text = (self.saved or b"").decode("utf-8")
        return self.text

    def save(self, text):
        """Write text; returns the path the other version was kept at, if there was one."""
        data = text.encode("utf-8")
        disk = self._read()
        if data == disk or (disk is None and self.saved is None and not text):
            self.saved, self.text = disk, text
            return None
        kept = None
        if disk is not None and disk != self.saved:
            stamp = datetime.now().strftime("%Y%m%d-%H%M%S")
            kept = unused(self.path.with_name(f"{self.path.stem}.other-{stamp}.txt"))
            write_atomic(kept, disk)
        write_atomic(self.path, data)
        self.saved, self.text = data, text
        return kept

    def snapshot(self, text):
        if not text.strip():
            return
        old = sorted(self.snapshots.glob("*.txt"))
        data = text.encode("utf-8")
        if old and old[-1].read_bytes() == data:
            return
        write_atomic(self.snapshots / datetime.now().strftime("%Y%m%d-%H%M%S-%f.txt"), data)
        for p in old[:max(0, len(old) + 1 - KEEP_SNAPSHOTS)]:
            p.unlink(missing_ok=True)
