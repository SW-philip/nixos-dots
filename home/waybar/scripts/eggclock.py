#!/usr/bin/env python3
"""eggclock: one egg hatches each hour into an animal, by rarity (eggclock-rarity.json),
never one that hatched in the last 12 hours; a golden egg takes one or two random hours
a day instead. Each hour's hatch is decided once and kept in state.json, so running
this any number of times (waybar, the rail, by hand) shows the same thing.
Hours nothing ran in are filled in afterwards, for the replay.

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

# What each animal is called, wherever it sits: not something My Eggs can change.
# The order is the order of My Eggs' picker.
NAMES = {
    "🐣": "Nugget", "🐥": "Fluff Meatball", "🐤": "Peep Squeak", "🐔": "Cluck Norris", "🐓": "Alarm Chicken", "🐦": "Tiny Snoop", "🐧": "Waiter Bird", "🐸": "Boing Pickle",
    "🐢": "Grumpy Helmet", "🦎": "Wall Noodle", "🐊": "Snappy Log", "🐍": "Danger Spaghetti", "🦆": "Bread Inspector", "🦅": "Screamy Majesty", "🦉": "Night Professor", "🐠": "Fancy Snack",
    "🐟": "Wet Triangle", "🐡": "Spiky Balloon", "🦐": "Curly Scampi", "🦑": "Ink Wiggler", "🪺": "Stick Hotel", "🐛": "Squishy Train", "🦋": "Flappy Confetti", "🐜": "Crumb Bandit",
    "🪲": "Shiny Button", "🐝": "Spicy Raisin", "🦖": "Tiny Arms McGee", "🦄": "Pointy Horse",
    "🐶": "Boop Snoot", "🐕": "Zoomie Machine", "🐩": "Cloud Haircut", "🐺": "Moon Yeller", "🦊": "Sneaky Toast", "🦝": "Trash Panda", "🐱": "Loaf Face", "🐈": "Table Pusher",
    "🦁": "Big Hairdo", "🐯": "Stripy Grumbler", "🐅": "Pyjama Cat", "🐆": "Freckle Zoomer", "🐴": "Long Face", "🐎": "Clip Clop", "🦓": "Barcode Pony", "🦌": "Head Branches",
    "🦬": "Fuzzy Boulder", "🐮": "Moo Factory", "🐂": "Door Charger", "🐄": "Milk Truck", "🐷": "Snort Button", "🐖": "Mud Sausage", "🐗": "Hairy Bacon", "🐏": "Bonk Master",
    "🐑": "Walking Sweater", "🐐": "Scream Lawnmower", "🐪": "One Hump Grump", "🐫": "Two Hump Grump", "🦙": "Spit Wizard", "🦒": "Sky Noodle",
    "🐘": "Nose Hose", "🦣": "Shaggy Nose Hose", "🦏": "Grumpy Tank", "🦛": "River Potato", "🐭": "Cheese Detective", "🐁": "Squeaky Bean", "🐀": "Pizza Goblin", "🐹": "Cheek Stuffer",
    "🐰": "Ear Flopper", "🐇": "Hop Muffin", "🐿️": "Tree Goblin", "🦫": "Lumber Puppy", "🦔": "Ouch Potato", "🦇": "Night Umbrella", "🐻": "Honey Burglar", "🐻‍❄️": "Snow Chonk",
    "🐨": "Sleepy Ears", "🐼": "Bamboo Vacuum", "🦥": "Professional Napper", "🦦": "Water Sausage", "🦨": "Stink Kitty", "🦘": "Pocket Boxer", "🦡": "Cranky Stripe", "🐵": "Cheeky Face",
    "🐒": "Banana Thief", "🦍": "Gentle Refrigerator", "🦧": "Orange Grandpa",
    "🦃": "Gobble Balloon", "🕊️": "Fancy Pigeon", "🦢": "Angry Pillow", "🦤": "Oopsie Bird", "🦩": "Fancy Leg", "🦚": "Show Off", "🦜": "Copycat", "🪿": "Honk Menace",
    "🐲": "Grumpy Lantern", "🐉": "Sky Spaghetti", "🦕": "Leaf Vacuum", "🐳": "Bath Bus", "🐋": "Ocean Blimp", "🐬": "Giggle Torpedo", "🦭": "Blubber Puppy", "🦈": "Chompy Submarine",
    "🐙": "Hug Machine", "🐚": "Ocean Telephone", "🪼": "Zappy Pudding", "🪸": "Underwater Broccoli", "🦀": "Sideways Pincher", "🦞": "Fancy Pincher", "🦪": "Pearl Purse",
    "🐌": "Slime Taxi", "🐞": "Polka Dot Beetle", "🦗": "Leg Fiddler", "🪳": "Nope Raisin", "🕷️": "Eight Leg Greg", "🦂": "Pinchy Tail", "🦟": "Itch Fairy", "🪰": "Buzz Pest",
    "🪱": "Dirt Noodle", "👻": "Boo Blanket", "👽": "Space Pickle", "🤖": "Beep Boop", "👾": "Pixel Gremlin", "🧚": "Glitter Pest", "🧜‍♀️": "Splash Princess", "⛄": "Sir Melts-a-Lot",
}

RARITY_FILE = Path(__file__).resolve().with_name("eggclock-rarity.json")
NO_REPEAT_HOURS = 12
SHOW_MINUTES = 5  # the hatch stays out this long, so a once-a-minute poll can't miss it
GOLDEN = "🥚✨"
GOLDEN_CRY = "I WANT IT NOOOOOOOOOWWWWW!!!!!"
FIRST_HOUR = 7  # nothing before this is filled in or replayed
WAITING = [  # (minutes left at least, line)
    (51, "Long way to go..."),
    (41, "Count to triangle..."),
    (31, "Almost Halfway..."),
    (21, "Medium Roast..."),
    (11, "It's bubbling..."),
    (1, "The egg is bright and clean..."),
    (0, "Any second now…"),
]


# Changes from My Eggs (pkgs/my-eggs) or the wizard, never written over LORE. An
# egg is named by its animal in LORE: {"🐸": "new line"} changes the line,
# {"🦄": {"animal": "🐉", "line": "…"}} the animal too, which keeps the egg's rarity.
# "extra" holds eggs of their own, {animal: line}, all common.
LORE_FILE = Path(os.environ.get("XDG_DATA_HOME", Path.home() / ".local/share")) / "eggclock/lore.json"


def load_eggs(path=LORE_FILE):
    """({egg: (animal, line)} for every egg in LORE, {animal: line} for the extras)."""
    try:
        saved = json.loads(Path(path).read_text(encoding="utf-8"))
    except (FileNotFoundError, ValueError):
        saved = {}
    if not isinstance(saved, dict):
        saved = {}
    eggs = {}
    for egg, line in LORE.items():
        change = saved.get(egg)
        if not isinstance(change, dict):
            change = {"line": change}
        eggs[egg] = (change.get("animal") or egg, change.get("line") or line)
    extra = saved.get("extra")
    return eggs, dict(extra) if isinstance(extra, dict) else {}


def save_eggs(eggs, extra, path=LORE_FILE):
    """Saves only what differs from LORE, so a reset egg drops out of the file."""
    out = {}
    for egg, (animal, line) in eggs.items():
        line = line or LORE[egg]
        if animal != egg:
            out[egg] = {"animal": animal, "line": line}
        elif line != LORE[egg]:
            out[egg] = line
    if extra:
        out["extra"] = extra
    path = Path(path)
    path.parent.mkdir(parents=True, exist_ok=True)
    tmp = path.with_name(path.name + ".tmp")
    tmp.write_text(json.dumps(out, ensure_ascii=False, indent=2), encoding="utf-8")
    tmp.replace(path)


def load_lore(path=LORE_FILE):
    """{animal: line} for everything that can hatch."""
    eggs, extra = load_eggs(path)
    return {**extra, **dict(eggs.values())}


def load_rarity(path=RARITY_FILE, lore_file=LORE_FILE):
    """{animal: weight}: each animal's tier weight. Animals missing from the file are common."""
    data = json.loads(path.read_text())
    tiers = data["tiers"]
    eggs, extra = load_eggs(lore_file)
    weights = {a: tiers["common"] for a in extra}
    weights.update({animal: tiers[data["animals"].get(egg, "common")] for egg, (animal, _) in eggs.items()})
    return weights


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


def count(state, animal):
    if animal == GOLDEN:
        state["golden"] = state.get("golden", 0) + 1
    else:
        state["seen"] = sorted(set(state.get("seen", [])) | {animal})


def hatch(state, now, weights, rng=random, live=True):
    """The hour's hatch, deciding and recording it on first call. Mutates state.
    Only a live one counts as found."""
    history = state.setdefault("history", {})
    key = hour_key(now)
    if key not in history:
        history[key] = pick(history, now, weights, rng)
        if live:
            count(state, history[key])
        cutoff = hour_key(now - timedelta(days=2))
        state["history"] = {k: v for k, v in history.items() if k >= cutoff}
    return state["history"][key]


def replays(state, now):
    """[(hour, animal)] of yesterday's and today's daytime hatches, newest first."""
    first = hour_key((now - timedelta(days=1)).replace(hour=FIRST_HOUR))
    return [(datetime.strptime(k, "%Y-%m-%dT%H"), a)
            for k, a in sorted(state.get("history", {}).items(), reverse=True)
            if first <= k <= hour_key(now) and int(k[-2:]) >= FIRST_HOUR]


def catch_up(state, now, weights, rng=random):
    """Fills the hours nothing ran in since yesterday morning, then hatches this one."""
    fresh = state.get("version") != 2
    t = (now - timedelta(days=1)).replace(hour=FIRST_HOUR, minute=0, second=0, microsecond=0)
    while hour_key(t) < hour_key(now):
        if t.hour >= FIRST_HOUR:
            hatch(state, t, weights, rng, live=False)
        t += timedelta(hours=1)
    animal = hatch(state, now, weights, rng)
    if fresh:  # the count restarts, from what has hatched today
        state.update(version=2, seen=[], golden=0)
        for when, a in replays(state, now):
            if when.date() == now.date():
                count(state, a)
    return animal


def when_text(t):
    return f"{t.hour % 12 or 12} o'clock"


def frame(state, now, animal, lore=LORE):
    seen, gold = len(set(state.get("seen", [])) & set(lore)), state.get("golden", 0)
    if now.minute < SHOW_MINUTES:
        if animal == GOLDEN:
            return {"text": f"{GOLDEN} Golden Egg!", "tooltip": f"{GOLDEN_CRY}\n\nGolden eggs found: {gold}\nAnimals found: {seen}/{len(lore)}"}
        # an animal swapped out after it hatched this hour is only in LORE, or nowhere
        line = lore.get(animal) or LORE.get(animal, "")
        name = f"{NAMES[animal]}\n\n" if animal in NAMES else ""
        return {"text": animal, "tooltip": f"{name}{line}\n\nYou've found {seen}/{len(lore)} animals!"
                f"\nGolden eggs found: {gold}"}
    left = 60 - now.minute
    line = next(text for least, text in WAITING if left >= least)
    last = next(((t, a) for t, a in replays(state, now) if hour_key(t) < hour_key(now)
                 or now.minute >= SHOW_MINUTES), None)
    if last:
        t, a = last
        what = "a Golden Egg" if a == GOLDEN else f"{a} {NAMES.get(a, '')}".strip()
        line += f"\n\nLast hatch: {what}, {when_text(t)}"
    return {"text": f"🥚 {left} min to hatch", "tooltip": line}


def state_dir():
    return Path(os.environ.get("XDG_CACHE_HOME", Path.home() / ".cache")) / "eggclock"


def load_state(d):
    try:
        return json.loads((d / "state.json").read_text())
    except (FileNotFoundError, ValueError):
        return {}


def current_time():
    return datetime.fromisoformat(os.environ["EGGCLOCK_NOW"]) if "EGGCLOCK_NOW" in os.environ else datetime.now()


def tick(now):
    """(state, this hour's animal), saved."""
    d = state_dir()
    d.mkdir(parents=True, exist_ok=True)
    with open(d / "lock", "w") as lock:
        fcntl.flock(lock, fcntl.LOCK_EX)  # two callers in the same second agree
        state = load_state(d)
        animal = catch_up(state, now, load_rarity())
        tmp = d / "state.json.tmp"
        tmp.write_text(json.dumps(state, ensure_ascii=False, indent=1))
        tmp.replace(d / "state.json")
    return state, animal


def main():
    now = current_time()
    state, animal = tick(now)
    print(json.dumps(frame(state, now, animal, load_lore()), ensure_ascii=False), flush=True)
    return 0


if __name__ == "__main__":
    sys.exit(main())
