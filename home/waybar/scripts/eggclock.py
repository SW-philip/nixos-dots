#!/usr/bin/env python3
"""eggclock: one egg hatches each hour into an animal, by rarity (eggclock-rarity.json),
never one that hatched in the last 12 hours; a golden egg takes one or two random hours
a day instead. Each hour's hatch is decided once and kept in history.json, so running
this any number of times (waybar, the rail, by hand) shows the same thing.

Prints one waybar JSON frame. EGGCLOCK_NOW=2026-12-10T14:03 fakes the time (tests)."""

import fcntl
import json
import os
import random
import sys
from datetime import datetime, timedelta
from pathlib import Path

# Their lore, word for word: written when they was about two. Don't edit.
LORE = {
    "🐣": "Baby chicks hatch from their moms. -Kid",
    "🐥": "Baby Chick is confused. -Kid",
    "🐤": "Baby Chick is turning around, not caring. - Kid",
    "🐔": "Chickens are 'Henry's.",
    "🐓": "Rises early. Crow optional.",
    "🐦": "Spies on you from trees.",
    "🐧": "AHHHH SO COLD SO COLD--it's freezing.",
    "🐸": "Hop. Hop. Hop Hop Hop; Ne. Ver. Stop.",
    "🐢": "What the heck...?",
    "🦎": "Lizards are slimy and nice.",
    "🐊": "See you later, Crocodile.",
    "🐍": "Snakes look a their own butts.",
    "🦆": "Mallard.",
    "🦅": "President Razor Pigeon.",
    "🦉": "Knows something you don't.",
    "🐠": "Just keep...something...",
    "🐟": "Just a fish. Or is it?",
    "🐡": "Fugu? More like 'FU, GUY!'.",
    "🦐": "Gimme summa dem scrampies.",
    "🦑": "Ink-based defense mechanism. Respect.",
    "🪺": "Home is wherever it lands.",
    "🐛": "Ambiguous intentions.",
    "🦋": "Proof that change is real.",
    "🐜": "Collectivist. Ruthless. Inspiring.",
    "🪲": "Slow and something.",
    "🐝": "Make that honey.",
    "🦖": "Rawr, and all that...",
    "🦄": "Boo! I see you!",
}

RARITY_FILE = Path(__file__).resolve().with_name("eggclock-rarity.json")
NO_REPEAT_HOURS = 12
SHOW_MINUTES = 5  # the hatch stays out this long, so a once-a-minute poll can't miss it
GOLDEN = "🥚✨"
WAITING = [  # (minutes left at least, line)
    (51, "Long way to go..."),
    (41, "Count to triangle..."),
    (31, "Almost Halfway..."),
    (21, "Medium Roast..."),
    (11, "It's bubbling..."),
    (1, "The egg is bright and clean..."),
    (0, "Any second now…"),
]


# Lines changed in the wizard (eggclock-wizard.py) replace hers one animal at a
# time; an animal without one keeps their line from LORE.
LORE_FILE = Path(os.environ.get("XDG_DATA_HOME", Path.home() / ".local/share")) / "eggclock/lore.json"


def load_lore(path=LORE_FILE):
    try:
        saved = json.loads(Path(path).read_text(encoding="utf-8"))
    except (FileNotFoundError, ValueError):
        return dict(LORE)
    return {a: saved.get(a) or line for a, line in LORE.items()}


def load_rarity(path=RARITY_FILE):
    """{animal: weight}: each animal's tier weight. Animals missing from the file are common."""
    data = json.loads(path.read_text())
    tiers = data["tiers"]
    return {a: tiers[data["animals"].get(a, "common")] for a in LORE}


def golden_hours(day):
    """The day's golden hours: one or two, 7:00 to 19:00, the same for every caller."""
    rng = random.Random(f"golden-{day.isoformat()}")
    return set(rng.sample(range(7, 20), rng.choice((1, 1, 2))))


def hour_key(t):
    return t.strftime("%Y-%m-%dT%H")


def pick(history, now, weights, rng):
    """What hatches in now's hour, given earlier hatches {hour_key: animal}."""
    if now.hour in golden_hours(now.date()):
        return GOLDEN
    recent = {history.get(hour_key(now - timedelta(hours=h))) for h in range(1, NO_REPEAT_HOURS)}
    pool = [a for a in weights if a not in recent] or list(weights)
    return rng.choices(pool, weights=[weights[a] for a in pool])[0]


def hatch(state, now, weights, rng=random):
    """The hour's hatch, deciding and recording it on first call. Mutates state."""
    history = state.setdefault("history", {})
    key = hour_key(now)
    if key not in history:
        animal = pick(history, now, weights, rng)
        history[key] = animal
        if animal == GOLDEN:
            state["golden"] = state.get("golden", 0) + 1
        else:
            state["seen"] = sorted(set(state.get("seen", [])) | {animal})
        cutoff = hour_key(now - timedelta(days=2))
        state["history"] = {k: v for k, v in history.items() if k >= cutoff}
    return state["history"][key]


def frame(state, now, animal, lore=LORE):
    seen, gold = len(state.get("seen", [])), state.get("golden", 0)
    if now.minute < SHOW_MINUTES:
        if animal == GOLDEN:
            return {"text": f"{GOLDEN} Golden Egg!", "tooltip": "I WANT IT NOOOOOOOOOWWWWW!!!!!"
                    f"\n\nGolden eggs found: {gold}\nAnimals found: {seen}/{len(LORE)}"}
        return {"text": animal, "tooltip": f"{lore[animal]}\n\nYou've found {seen}/{len(LORE)} animals!"
                f"\nGolden eggs found: {gold}"}
    left = 60 - now.minute
    line = next(text for least, text in WAITING if left >= least)
    return {"text": f"🥚 {left} min to hatch", "tooltip": line}


def state_dir():
    return Path(os.environ.get("XDG_CACHE_HOME", Path.home() / ".cache")) / "eggclock"


def load_state(d):
    try:
        return json.loads((d / "state.json").read_text())
    except (FileNotFoundError, ValueError):
        pass
    # carry over what the old script kept
    state = {}
    try:
        state["seen"] = sorted(json.loads((d / "seen_animals.json").read_text()))
    except (FileNotFoundError, ValueError):
        pass
    try:
        state["golden"] = int((d / "golden_egg_count").read_text().strip())
    except (FileNotFoundError, ValueError):
        pass
    return state


def main():
    now = datetime.fromisoformat(os.environ["EGGCLOCK_NOW"]) if "EGGCLOCK_NOW" in os.environ else datetime.now()
    d = state_dir()
    d.mkdir(parents=True, exist_ok=True)
    with open(d / "lock", "w") as lock:
        fcntl.flock(lock, fcntl.LOCK_EX)  # two callers in the same second agree
        state = load_state(d)
        animal = hatch(state, now, load_rarity())
        tmp = d / "state.json.tmp"
        tmp.write_text(json.dumps(state, ensure_ascii=False, indent=1))
        tmp.replace(d / "state.json")
    print(json.dumps(frame(state, now, animal, load_lore()), ensure_ascii=False), flush=True)
    return 0


if __name__ == "__main__":
    sys.exit(main())
