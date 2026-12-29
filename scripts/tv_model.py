"""What the block editor (tv-gui.py) does to a schedule, with no GTK in it."""
import copy
import re
from itertools import groupby

DAY_START, DAY_END = 6, 30
GUESS = 25.0  # minutes, for a show nobody has measured yet


def runs(pattern):
    """[main, ads, ads] → [["main", 1], ["ads", 2]]"""
    return [[k, len(list(g))] for k, g in groupby(pattern)]


def flat(cards):
    return [k for k, n in cards for _ in range(n)]


def pool_label(key):
    words = re.sub(r"(?<=[a-z0-9])(?=[A-Z])", " ", key).replace("-", " ").lower()
    return words[:1].upper() + words[1:]


def pool_key(name):
    """'Old commercials' → oldCommercials; block names are slugs, so they can't clash."""
    words = re.findall(r"[a-z0-9]+", name.lower())
    return "".join([*words[:1], *(w.capitalize() for w in words[1:])])


def average(lineup, shows):
    known = [lineup["runtime"][s] for s in shows if s in lineup["runtime"]]
    eps = sum(r["eps"] for r in known)
    return sum(r["eps"] * r["mins"] for r in known) / eps if eps else GUESS


def day(lineup, record):
    """[(start minute, what, minutes)] the way modules/ersatztv.nix (`fit`) lays
    a block out: whole rounds, the steps that still fit, then the filler."""
    episode = average(lineup, record.get("shows", []))
    cost = {k: p.get("mins", 2.5) for k, p in lineup["clips"].items()} | {"main": episode}
    pattern = record.get("pattern") or ["main"]
    at = record.get("from", DAY_START) * 60
    out = []
    if "until" not in record:
        for step in pattern * (24 // len(pattern) + 1):
            out.append((at, step, cost[step]))
            at += cost[step]
        return out
    end = record["until"] * 60
    if "movie" in record:
        film = min(record["movieMins"], end - at)
        out.append((at, "main", film))
        at += film
        while at + episode <= end:
            out.append((at, "main", episode))
            at += episode
        return out + ([(at, "pad", end - at)] if end - at > 0.5 else [])
    budget = 0.95 * (end - at)
    per_round = sum(cost[s] for s in pattern)
    steps = pattern * int(budget // per_round)
    left = budget - len(steps) // len(pattern) * per_round
    for s in pattern:
        if cost[s] > left:
            break
        steps.append(s)
        left -= cost[s]
    for step in steps:
        out.append((at, step, cost[step]))
        at += cost[step]
    if end - at > 0.5:
        out.append((at, "pad", end - at))
    return out


def summary(items):
    episodes = sum(k == "main" for _, k, _ in items)
    between = sum(m for _, k, m in items if k not in ("main", "pad"))
    total = sum(m for *_, m in items) or 1
    pad = sum(m for _, k, m in items if k == "pad")
    text = f"About {episodes} episode{'s' * (episodes != 1)}, with {between / total * 60:.0f} minutes of clips an hour"
    return text + (f", then {pad:.0f} minutes of filler at the end" if pad else "")


def move_edge(blocks, i, hour):
    """Where block i ends and i+1 starts; each keeps at least an hour."""
    if not 0 <= i < len(blocks) - 1:
        return False
    hour = max(blocks[i]["from"] + 1, min(hour, blocks[i + 1]["until"] - 1))
    changed = blocks[i]["until"] != hour
    blocks[i]["until"] = blocks[i + 1]["from"] = hour
    return changed


def free_name(blocks, clips, want):
    """A block's name is also an ErsatzTV content key, shared with the pools."""
    taken = {b["name"] for b in blocks} | set(clips)
    n, name = 2, want
    while name in taken:
        name, n = f"{want}-{n}", n + 1
    return name


def split(blocks, clips, i):
    b = blocks[i]
    if b["until"] - b["from"] < 2:
        return False
    middle = (b["from"] + b["until"]) // 2
    blocks.insert(i + 1, copy.deepcopy(b) | {"name": free_name(blocks, clips, b["name"]), "from": middle})
    b["until"] = middle
    return True


def remove(blocks, i):
    if len(blocks) < 2:
        return False
    gone = blocks.pop(i)
    if i:
        blocks[i - 1]["until"] = gone["until"]
    else:
        blocks[0]["from"] = gone["from"]
    return True


def use_blocks(channel, clips, pad):
    """Turn an all-day channel into one long block, ready to split."""
    block = {"name": free_name([], clips, "all-day"), "from": DAY_START, "until": DAY_END, "shows": channel.pop("shows"),
             "pattern": channel.pop("pattern", ["main"]), "pad": pad}
    if "order" in channel:
        block["order"] = channel.pop("order")
    channel["blocks"] = [block]


def problems(lineup):
    out = []
    for c in lineup["channels"].values():
        for b in c.get("blocks", [c]):
            where = f"{c['name']}, {b['name']}" if "blocks" in c else c["name"]
            if "shows" in b and not b["shows"]:
                out.append(f"{where} has no shows")
            if "main" not in b.get("pattern", ["main"]):
                out.append(f"{where} never plays an episode")
            out += [f"{where} uses {pool_label(p)}, which is gone"
                    for p in dict.fromkeys([*b.get("pattern", []), *([b["pad"]] if "pad" in b else [])])
                    if p != "main" and p not in lineup["clips"]]
    return out
