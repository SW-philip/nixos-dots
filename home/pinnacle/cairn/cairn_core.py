"""cairn's state, pure: cairnd feeds it D-Bus calls, CLI commands and timer
expiries, and carries out the effects each returns:
  ("timer", id, seconds | None)  (re)arm or cancel the item's timer: its
                                 toast's, or with an explicit expire_timeout
                                 its whole lifetime
  ("closed", id, reason)         emit NotificationClosed
  ("invoked", id, key)           emit ActionInvoked
"""
import re

CAP = 100
STACK = 3
TIMEOUT = {0: 4.0, 1: 6.0}  # by urgency; critical stays until dismissed
SILENT = re.compile(r"^(battery|usb|monitor|Tether)$")
EXPIRED, DISMISSED, CLOSED = 1, 2, 3
HIDDEN = ("resident", "expires")  # daemon-only fields


def flag(current, arg):
    """on | off | toggle -> bool (KeyError otherwise)."""
    return {"on": True, "off": False, "toggle": not current}[arg]


class Core:
    def __init__(self):
        self.items = []  # oldest first
        self.next_id = 1
        self.dnd = False
        self.center = False

    def _find(self, nid):
        return next((i for i in self.items if i["id"] == nid), None)

    def _remove(self, item, reason):
        self.items.remove(item)
        return [("timer", item["id"], None), ("closed", item["id"], reason)]

    def _hide(self, item):
        item["toast"] = False
        return [] if item["expires"] else [("timer", item["id"], None)]

    def notify(self, app, replaces_id, icon, summary, body, actions, hints, expire_timeout, now):
        urgency = hints.get("urgency", 1)
        urgency = urgency if type(urgency) is int and urgency in (0, 1, 2) else 1
        old = self._find(replaces_id) if replaces_id else None
        if old:
            nid = old["id"]
            self.items.remove(old)
        else:
            nid = self.next_id
            self.next_id += 1
        item = {
            "id": nid,
            "app": app or "",
            "entry": str(hints.get("desktop-entry") or ""),
            "icon": icon or "",
            "summary": summary or "",
            "body": body or "",
            "actions": [[k, v] for k, v in zip(actions[0::2], actions[1::2])],
            "urgency": urgency,
            "time": int(now),
            "read": self.center,
            "toast": not self.center and (urgency == 2 or not self.dnd),
            "resident": bool(hints.get("resident")),
            "expires": expire_timeout > 0,
        }
        self.items.append(item)
        if expire_timeout > 0:
            secs = expire_timeout / 1000
        elif expire_timeout == 0:  # FDO: never expire
            secs = None
        else:
            secs = TIMEOUT.get(urgency)
        effects = [("timer", nid, secs if item["toast"] or item["expires"] else None)]
        if item["toast"]:
            shown = [i for i in self.items if i["toast"]]
            for extra in shown[:-STACK]:
                effects += self._hide(extra)
        while len(self.items) > CAP:
            victim = next((i for i in self.items if i["read"]), self.items[0])
            effects += self._remove(victim, EXPIRED)
        return nid, effects

    def frame(self, quiet):
        items = list(reversed(self.items))
        return {
            "items": [{k: v for k, v in i.items() if k not in HIDDEN} for i in items],
            "dnd": self.dnd,
            "quiet": bool(quiet),
            "center": self.center,
            "unread": sum(not i["read"] for i in items),
        }

    def expire(self, nid):
        item = self._find(nid)
        if not item:
            return []
        if item["expires"]:
            self.items.remove(item)
            return [("closed", nid, EXPIRED)]
        item["toast"] = False
        return []

    def dismiss(self, nid):
        item = self._find(nid)
        return self._remove(item, DISMISSED) if item else []

    def close(self, nid):
        item = self._find(nid)
        return self._remove(item, CLOSED) if item else []

    def action(self, nid, key):
        item = self._find(nid)
        if not item or key not in [k for k, _ in item["actions"]]:
            return []
        effects = [("invoked", nid, key)]
        if item["resident"]:
            return effects + self._hide(item)
        return effects + self._remove(item, DISMISSED)

    def clear(self, app):
        effects = []
        for item in [i for i in self.items if app is None or i["app"] == app]:
            effects += self._remove(item, DISMISSED)
        return effects

    def set_dnd(self, on):
        self.dnd = on
        effects = []
        if on:
            for item in self.items:
                if item["toast"] and item["urgency"] != 2:
                    effects += self._hide(item)
        return effects

    def set_center(self, on):
        self.center = on
        effects = []
        if on:
            for item in self.items:
                item["read"] = True
                if item["toast"]:
                    effects += self._hide(item)
        return effects

    def read_all(self):
        for item in self.items:
            item["read"] = True
        return []

    def sound_for(self, nid, quiet, muted):
        """'notify' | 'alert' | None, with swaync's notify-sound-once rules."""
        item = self._find(nid)
        if not item or quiet or self.dnd or self.center or SILENT.match(item["app"]):
            return None
        if item["urgency"] != 2 and item["app"] in muted:
            return None
        return "alert" if item["urgency"] == 2 else "notify"
