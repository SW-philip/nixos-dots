"""What a draft was told on the way out: what comes next, and the skies named over it.
Kept beside the drafts so it syncs with them."""

import json
from pathlib import Path

from .draft import write_atomic


class Notes:
    def __init__(self, folder, stem):
        self.path = Path(folder) / ".vespr" / f"{stem}.json"
        try:
            data = json.loads(self.path.read_text(encoding="utf-8"))
        except (OSError, ValueError):
            data = {}
        self.data = data if isinstance(data, dict) else {}

    @property
    def next(self):
        return self.data.get("next", "")

    @property
    def sky(self):
        """The name of the last sky, if any was named."""
        skies = self.data.get("skies") or [{}]
        return skies[-1].get("name", "")

    def leave(self, following, sky="", stars=(), day=None):
        data = {**self.data, "next": following.strip()}
        if sky.strip():
            data["skies"] = [*data.get("skies", []),
                             {"date": day.isoformat(), "name": sky.strip(), "stars": [list(s) for s in stars]}]
        if data == self.data:
            return
        write_atomic(self.path, json.dumps(data, ensure_ascii=False, indent=1).encode("utf-8"))
        self.data = data
