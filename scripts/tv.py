#!/usr/bin/env python3
"""tv — get videos onto the ErsatzTV channels.

    tv add                      paste a YouTube link, answer a few questions
    tv gui                      set up time blocks and what plays between shows, in a window
    tv schedule                 change what airs when, by answering questions
    tv list                     what you have, and where it airs
    tv update [NAME...]         fetch what's new in the playlists you've saved

The same things without the questions:

    tv show NAME [URL...]       download a playlist as a show with episodes
    tv clips FOLDER URL...      download short videos that play between shows
    tv ads POOL URL...          download commercials and cut them into spots
    tv where                    the places a show or clip folder can air
    tv air NAME PLACE...        put a show or clip folder somewhere
    tv off NAME [PLACE...]      take it off again (the files stay)
    tv live                     put your changes on air (rebuild, then commit)

    tv help COMMAND             options and examples for one command
"""
import argparse
import copy
import importlib.util
import json
import os
import re
import subprocess
import sys
import unicodedata
from pathlib import Path

HERE = Path(__file__).resolve().parent
DEST_ROOT = Path(os.environ.get("DEST_ROOT", "/srv/Videos"))
TV_ROOT = Path(os.environ.get("TV_ROOT", DEST_ROOT / "kid_and_henry/television"))
GROWN_ROOT = Path(os.environ.get("GROWN_ROOT", "/srv/Videos/mom_and_dad")) / "television"
LIST_DIR = Path(os.environ.get("LIST_DIR", Path.home() / "nixos/assets/yt-curate"))
LINEUP = Path(os.environ.get("LINEUP", Path.home() / "nixos/modules/ersatztv-lineup.json"))
SIDES = ("kids", "adults")
VIDEO = {".mkv", ".mp4", ".webm", ".avi", ".m4v"}

for var, val in (("DEST_ROOT", DEST_ROOT), ("TV_ROOT", TV_ROOT), ("LIST_DIR", LIST_DIR), ("LINEUP", LINEUP)):
    os.environ[var] = str(val)
_spec = importlib.util.spec_from_file_location("tv_show", HERE / "tv-show.py")
tv_show = importlib.util.module_from_spec(_spec)
_spec.loader.exec_module(tv_show)


class Oops(Exception):
    """A problem to tell the user about, without a traceback."""


# ---- what's on disk --------------------------------------------------------

def norm(s: str) -> str:
    s = unicodedata.normalize("NFKD", s).casefold()
    return "".join(c for c in s if c.isalnum())


def videos(folder: Path):
    """Extras don't count: ErsatzTV never airs them."""
    return [p for p in folder.rglob("*") if p.suffix.lower() in VIDEO
            and not re.search(r"\.f\d+$", p.stem)
            and not {"extras", "featurettes"} & {d.lower() for d in p.relative_to(folder).parts[:-1]}]


def show_dirs(root=TV_ROOT):
    return sorted(d for d in root.iterdir() if d.is_dir() and d.name[0] != ".") if root.is_dir() else []


def title_of(show_dir: Path) -> str:
    """The title ErsatzTV knows a show by: Jellyfin's tvshow.nfo, else the folder."""
    nfo = show_dir / "tvshow.nfo"
    if nfo.is_file() and (m := re.search(r"<title>([^<]+)</title>", nfo.read_text(errors="replace"))):
        return m[1].replace("&amp;", "&").replace("&apos;", "'").replace("&quot;", '"').strip()
    return tv_show.bare(show_dir.name)


def find_show(name: str, root=TV_ROOT):
    want = {norm(name), norm(tv_show.bare(name))}
    for d in show_dirs(root):
        if want & {norm(d.name), norm(tv_show.bare(d.name)), norm(title_of(d))}:
            return d
    return None


def clip_folders():
    """{"kids/crafts": path below DEST_ROOT}"""
    found = {}
    for side in SIDES:
        if (DEST_ROOT / "bumpers" / side).is_dir():
            found |= {f"{side}/{d.name}": f"bumpers/{side}/{d.name}"
                      for d in sorted((DEST_ROOT / "bumpers" / side).iterdir()) if d.is_dir() and d.name[0] != "."}
    if (DEST_ROOT / "kid_and_henry/music-videos").is_dir():
        found["music-videos"] = "kid_and_henry/music-videos"
    return found


def clip_key(name, folders):
    """The folder a name means: kids/crafts, bumpers/kids/crafts, or crafts when only one side has it."""
    name = name.strip("/").removeprefix("bumpers/")
    hits = [f for f in folders if name in (f, f.split("/")[-1])]
    if len(hits) > 1 and name not in hits:
        raise Oops(f"{name} could be {' or '.join(hits)}; say which")
    return name if name in hits else hits[0] if hits else None


# ---- what airs where -------------------------------------------------------

def load():
    return json.loads(LINEUP.read_text())


def save(lineup):
    # short lists and records on one line, so a git diff shows what changed
    text = re.sub(r"[\[{]\n[^\[\]{}]*?\n\s*[\]}]",
                  lambda m: one if len(one := re.sub(r"\n\s*", " ", m[0])) < 150 else m[0],
                  json.dumps(lineup, indent=2, ensure_ascii=False))
    tmp = LINEUP.with_suffix(".tmp")
    tmp.write_text(text + "\n")
    tmp.replace(LINEUP)


def slug(name):
    return re.sub(r"[^a-z0-9]+", "-", name.lower()).strip("-")


def show_places(lineup):
    """{place: the block or channel record whose `shows` it edits}. A channel
    with blocks gives one place per block, e.g. cartoons.day."""
    out = {}
    for c in lineup["channels"].values():
        if "blocks" in c:
            out |= {f"{slug(c['name'])}.{b['name']}": b for b in c["blocks"]}
        elif "shows" in c:
            out[slug(c["name"])] = c
    return out


def places_of(lineup, kind):
    """{place: the list of show titles or clip folders that air there}"""
    if kind == "shows":
        return {p: r["shows"] for p, r in show_places(lineup).items()}
    return {p: v["folders"] for p, v in lineup["clips"].items()}


def airing(lineup, kind, name):
    return [p for p, members in places_of(lineup, kind).items() if norm(name) in map(norm, members)]


def brief(lineup, places):
    """cartoons.morning, cartoons.day, … → cartoons when it's every block."""
    everywhere = places_of(lineup, "shows")
    out = []
    for p in places:
        chan = p.split(".")[0]
        if all(q in places for q in everywhere if q.split(".")[0] == chan):
            p = chan
        if p not in out:
            out.append(p)
    return out


def pick_places(lineup, kind, place):
    """A place, or every block of a channel given by name or number."""
    options = places_of(lineup, kind)
    want = place.casefold()
    if kind == "shows":
        number, _, block = want.partition(".")
        if number in lineup["channels"]:
            want = slug(lineup["channels"][number]["name"]) + (f".{block}" if block else "")
    hits = [p for p in options if p.casefold() == want or p.casefold().startswith(want + ".")]
    if not hits:
        names = brief(lineup, options) if kind == "shows" else options
        raise Oops(f"no place called {place!r} for {kind}; choose from: {', '.join(names)}")
    return hits


def all_places(lineup, kind, places):
    return list(dict.fromkeys(q for p in places for q in pick_places(lineup, kind, p)))


def grownup_places(lineup):
    return {p for c in lineup["channels"].values() if c.get("grownups")
            for p in [slug(c["name"]), *(f"{slug(c['name'])}.{b['name']}" for b in c.get("blocks", []))]}


def what_is(name, lineup):
    """(kind, the name ErsatzTV queries, folder or None)"""
    if key := clip_key(name, clip_folders()):
        return "clips", key, DEST_ROOT / clip_folders()[key]
    known = {norm(t): t for t in [*lineup["runtime"], *(t for m in places_of(lineup, "shows").values() for t in m)]}
    if d := find_show(name) or find_show(name, GROWN_ROOT):
        title = title_of(d)
        return "shows", known.get(norm(title), title), d
    # still takeable off air after its files are gone
    if t := known.get(norm(tv_show.bare(name))):
        return "shows", t, None
    if key := clip_key(name, sorted({f for v in lineup["clips"].values() for f in v["folders"]})):
        return "clips", key, None
    raise Oops(f"nothing here called {name!r}; `tv list` shows what there is")


def measure(folder: Path):
    files = videos(folder)
    mins = [m for m in map(tv_show.minutes, files) if m]
    if not mins:
        raise Oops(f"no playable episodes in {folder}")
    return {"eps": len(files), "mins": round(sum(mins) / len(mins), 1)}


def put_on(name, places):
    lineup = load()
    kind, name, folder = what_is(name, lineup)
    places = all_places(lineup, kind, places)
    if folder is None:
        raise Oops(f"{name} has no files on disk")
    if name == "music-videos":
        raise Oops("music-videos isn't used between shows, and its channel is gone")
    if not videos(folder):
        raise Oops(f"no videos in {folder} yet")
    if '"' in name:
        raise Oops(f"{name}: ErsatzTV can't search for a title with a double quote in it")
    if kind == "shows" and folder.parent == GROWN_ROOT and (kids := set(places) - grownup_places(lineup)):
        raise Oops(f"{name} is a grown-up show and {', '.join(sorted(kids))} is for kids")
    if kind == "clips" and name.startswith("adults/") and \
            (kids := {n for p in places for n in used_on(lineup, p, kids_only=True)}):
        raise Oops(f"{name} is for grown-ups and would play on {', '.join(sorted(kids))}")
    new = [p for p in places if p not in airing(lineup, kind, name)]
    if not new:
        print(f"{name} already airs there")
        return False
    if kind == "shows":
        need_runtime(lineup, name, folder)
    for p in new:
        places_of(lineup, kind)[p].append(name)
    save(lineup)
    print(f"{name} now airs on {', '.join(brief(lineup, new) if kind == 'shows' else new)}")
    return True


def need_runtime(lineup, title, folder):
    """A block is sized from its shows' episode counts and lengths."""
    if title not in lineup["runtime"]:
        print(f"measuring {title}…", flush=True)
        lineup["runtime"][title] = measure(folder)


def take_off(name, places):
    lineup = load()
    kind, name, _ = what_is(name, lineup)
    on = airing(lineup, kind, name)
    if not on:
        raise Oops(f"{name} isn't airing anywhere")
    places = [p for p in all_places(lineup, kind, places) if p in on] if places else on
    if not places:
        raise Oops(f"{name} doesn't air there; it's on {', '.join(on)}")
    for p in places:
        members = places_of(lineup, kind)[p]
        # an empty search would match the whole library
        if len(members) == 1:
            raise Oops(f"{name} is the only thing on {p}; add something else there first, or use `tv schedule`")
        members[:] = [m for m in members if norm(m) != norm(name)]
    save(lineup)
    print(f"{name} is off {', '.join(brief(load(), places) if kind == 'shows' else places)}")


def refresh_runtime(folder: Path):
    """New episodes change how many rounds fit a block. True if it changed."""
    lineup = load()
    title = next((t for t in lineup["runtime"] if norm(t) == norm(title_of(folder))), None)
    if title is None or lineup["runtime"][title]["eps"] == len(videos(folder)):
        return False
    lineup["runtime"][title] = measure(folder)
    save(lineup)
    return True


def finish(lineup_changed, downloaded=True):
    print()
    if downloaded:
        print("ErsatzTV finds new files at its next library scan; to scan now: http://localhost:8409 → Libraries")
    if lineup_changed:
        print("Run `tv live` to put the schedule change on air.")


def go_live():
    """The `nrs` command, run directly: the alias hides a failed build."""
    repo = LINEUP.resolve().parent.parent
    print("Rebuilding; it may ask for your password.\n", flush=True)
    if subprocess.run(["nh", "os", "switch", "-e", "/run/wrappers/bin/sudo", "--hostname", "desktop", str(repo)],
                      check=False).returncode:
        raise Oops("the rebuild failed, so the old schedule is still on air. Your changes are saved; "
                   "`tv live` tries again")
    git = ["git", "-C", str(repo)]
    paths = [str(LINEUP.resolve()), str(LIST_DIR.resolve())]
    if not subprocess.run([*git, "status", "--porcelain", "--", *paths],
                          check=False, capture_output=True, text=True).stdout:
        return
    branch = subprocess.run([*git, "branch", "--show-current"], check=False, capture_output=True, text=True).stdout.strip()
    if branch != "wip":
        print(f"On air. Not committed, because this is {branch or 'a detached checkout'} and not wip.")
        return
    ok = not subprocess.run([*git, "add", "--", *paths], check=False).returncode \
        and not subprocess.run([*git, "commit", "-qm", "tv: schedule and playlists", "--", *paths], check=False).returncode
    print("On air, and committed." if ok else "On air, but the commit failed (see above).")


# ---- downloading -----------------------------------------------------------

def is_url(s):
    return re.match(r"https?://", s) is not None


def show_folder_name(name):
    if d := find_show(name):
        return d.name
    if not re.search(r"\(\d{4}\)$", name) or re.search(r"[/\\:]", name):
        raise Oops(f'{name!r} is a new show: give its name and year without / or :, e.g. "Finding Stuff Out (2014)"')
    return name


def get_show(folder_name, urls, season=None, dry=False, places=()):
    lineup = load()
    places = all_places(lineup, "shows", places)
    if not re.search(r"\(\d{4}\)$", folder_name):
        raise Oops(f"{TV_ROOT / folder_name} has no year in its name; rename it to \"{folder_name} (YEAR)\" first")
    args = [folder_name, *urls]
    if season:
        args += ["--season", str(season)]
    rc = tv_show.main(args + (["--dry-run"] if dry else []))
    folder = TV_ROOT / folder_name
    if dry or not (folder.is_dir() and videos(folder)):
        return rc
    changed = refresh_runtime(folder)
    if places:
        changed = put_on(folder_name, places) or changed
    elif not airing(load(), "shows", title_of(folder)):
        print(f'not on a channel yet: tv air "{tv_show.bare(folder_name)}" PLACE   (places: tv where)')
    finish(changed)
    return rc


def clip_folder(name):
    """A folder's path below DEST_ROOT; a new kids/name or adults/name goes under bumpers/."""
    name = name.strip("/")
    if key := clip_key(name, folders := clip_folders()):
        return folders[key]
    # the folder name becomes an unquoted ErsatzTV search term
    if not re.fullmatch(r"(bumpers/)?((kids|adults)/)?[a-z0-9]+(-[a-z0-9]+)*", name):
        raise Oops(f"{name!r}: a clip folder is lowercase words joined by dashes, e.g. kids/kid-shorts")
    if not re.search(r"(^|/)(kids|adults)/", name):
        raise Oops(f"{name} is new; say who it's for: kids/{name.split('/')[-1]} or adults/{name.split('/')[-1]}")
    return name if name.startswith("bumpers/") else f"bumpers/{name}"


def get_clips(folder, sources, places=()):
    lineup = load()
    places = all_places(lineup, "clips", places)
    dest = clip_folder(folder)
    sys.stdout.flush()
    # NOTE_TAG empty: tv says where it airs itself
    rc = subprocess.run([HERE / "tv-add.sh", dest, *sources], check=False,
                        env={**os.environ, "NOTE_TAG": ""}).returncode
    name = dest.split("/", 1)[1]
    if not ((DEST_ROOT / dest).is_dir() and videos(DEST_ROOT / dest)):
        return rc or 1
    changed = put_on(name, places) if places else False
    if not places and name != "music-videos" and not airing(load(), "clips", name):
        print(f"not on a channel yet: tv air {name} PLACE   (places: tv where)")
    finish(changed)
    return rc


# ---- saved playlists -------------------------------------------------------

def saved_lists():
    """[{stem, kind, name, folder, urls, playlists}], URLs spelled as in the file."""
    out = []
    for path in sorted(LIST_DIR.glob("*.txt")):
        text = path.read_text()
        urls = [line.split("#", 1)[0].split()[0] for line in text.splitlines()
                if line.split("#", 1)[0].strip()]
        show = re.search(r"^#\s*show:\s*(.+?)\s*$", text, re.MULTILINE)
        dest = re.search(r"^#\s*dest:\s*(\S+)", text, re.MULTILINE)
        name = show[1] if show else dest[1] if dest else path.stem
        out.append({
            "stem": path.stem, "kind": "shows" if show else "clips", "name": name,
            "folder": (TV_ROOT if show else DEST_ROOT) / name, "urls": urls,
            # /@name and /channel/ pages list videos too
            "playlists": [u for u in urls if re.search(r"[?&]list=|/playlist\b|/@|/channel/", u)]})
    return out


def update(names, dry):
    lists = saved_lists()
    if names:
        chosen = []
        for n in names:
            hit = [x for x in lists if norm(n) in
                   {norm(x["stem"]), norm(x["name"]), norm(tv_show.bare(x["name"])), norm(x["name"].split("/")[-1]),
                    norm(x["name"].split("/", 1)[-1])}]
            if not hit:
                raise Oops(f"no saved playlist for {n!r}; saved: {', '.join(x['stem'] for x in lists)}")
            chosen += [x for x in hit if x not in chosen]
    else:
        # Single videos never gain anything new, and a list whose folder was
        # deleted would download all of it again.
        chosen = [x for x in lists if x["playlists"] and x["folder"].is_dir()]
        for x in lists:
            if x["playlists"] and not x["folder"].is_dir():
                print(f"skipped {x['stem']}: its folder is gone (`tv update {x['stem']}` downloads it again)")
    rc = 0
    changed = False
    for x in chosen:
        print(f"\n== {x['name']}", flush=True)
        if x["kind"] == "shows":
            rc |= tv_show.main([x["name"]] + (["--dry-run"] if dry else []))
            if not dry and x["folder"].is_dir() and videos(x["folder"]):
                changed |= refresh_runtime(x["folder"])
        else:
            urls = [] if names else x["playlists"]
            rc |= subprocess.run([HERE / "yt-curate.sh", x["stem"], *(["--dry-run"] if dry else []), *urls],
                                 check=False).returncode
    if not dry:
        finish(changed)
    return 1 if rc else 0


# ---- looking ---------------------------------------------------------------

def table(rows):
    widths = [max(len(r[i]) for r in rows) for i in range(len(rows[0]) - 1)]
    for r in rows:
        print("  " + "  ".join(c.ljust(w) for c, w in zip(r, widths, strict=False)) + "  " + r[-1])


def missing_shows(lineup):
    """Scheduled titles with no folder. Empty when a library isn't mounted."""
    if not show_dirs() or not show_dirs(GROWN_ROOT):
        return []
    have = {norm(title_of(d)) for d in show_dirs() + show_dirs(GROWN_ROOT)}
    return sorted({t for m in places_of(lineup, "shows").values() for t in m if norm(t) not in have})


def show_list():
    lineup = load()
    saved = {x["folder"] for x in saved_lists() if x["playlists"]}

    def show_row(d):
        on = ", ".join(brief(lineup, airing(lineup, "shows", title_of(d)))) or "not airing"
        return title_of(d), str(len(videos(d))), "playlist" if d in saved else "", on

    def clip_row(name, folder):
        on = ", ".join(airing(lineup, "clips", name)) or "not airing"
        return name, str(len(videos(folder))), "playlist" if folder in saved else "", on

    print("Shows")
    table([("NAME", "EPISODES", "SAVED", "AIRS ON"), *map(show_row, show_dirs())])
    if show_dirs(GROWN_ROOT):
        print("\nGrown-up shows")
        table([("NAME", "EPISODES", "SAVED", "AIRS ON"), *map(show_row, show_dirs(GROWN_ROOT))])
    print("\nClips")
    table([("FOLDER", "VIDEOS", "SAVED", "AIRS ON"),
           *(clip_row(n, DEST_ROOT / p) for n, p in clip_folders().items())])

    if missing := missing_shows(lineup):
        print("\nScheduled, but not on disk, so never airs (`tv schedule` can clear these out):")
        for t in missing:
            print(f"  {t}")


def used_on(lineup, pool, kids_only=False):
    """Channel names whose breaks draw on this clip pool."""
    return [c["name"] for c in lineup["channels"].values()
            if not (kids_only and c.get("grownups"))
            and pool in [*c.get("pattern", []), c.get("padTo", {}).get("content"), *c.get("christmas", {}).values(),
                        *(x for b in c.get("blocks", []) for x in [*b["pattern"], b["pad"]])]]


def show_where():
    lineup = load()
    print("For shows (a channel name alone means all day)")
    rows = []
    for n, c in lineup["channels"].items():
        if "blocks" in c:
            rows.append((n, slug(c["name"]), "or " + ", ".join(
                f".{b['name']} ({span(b)})" for b in c["blocks"])))
        elif "shows" in c:
            rows.append((n, slug(c["name"]), "all day"))
    table(rows)
    print("\nFor clip folders")
    table([(p, "between shows on " + (", ".join(used_on(lineup, p)) or "nothing yet")) for p in lineup["clips"]])
    print('\ne.g. tv air "Finding Stuff Out" science\n     tv air "KaBlam!" cartoons.day')


# ---- the schedule wizard ---------------------------------------------------

def clock(hour):
    h = hour % 24
    return f"{h % 12 or 12} {'AM' if h < 12 else 'PM'}"


def span(block):
    return f"{clock(block['from'])} to {clock(block['until'])}"


def parse_hour(text):
    """'5pm', '17', 'noon' → 7..29, counting on past midnight; None if unreadable."""
    text = text.lower().replace(" ", "").replace(":00", "")
    text = {"noon": "12pm", "midnight": "12am"}.get(text, text)
    if not (m := re.fullmatch(r"(\d{1,2})(am|pm|a|p)?", text)):
        return None
    h = int(m[1])
    if m[2]:
        if not 1 <= h <= 12:
            return None
        h = h % 12 + (12 if m[2][0] == "p" else 0)
    if h > 23:
        return None
    return h if h >= 6 else h + 24


def describe_pattern(pattern):
    """[main, main, a, a] → '2 episodes, then 2 clips: a'"""
    clips = [s for s in pattern if s != "main"]
    if not clips:
        return "nothing, episodes back to back"
    runs = re.findall(r"(m+)(c+)", "".join("m" if s == "main" else "c" for s in pattern))
    if len(set(runs)) == 1:
        m, c = map(len, runs[0])
        return (f"after {f'{m} episodes' if m > 1 else 'each episode'}, {c} clip{'s' * (c > 1)} from: "
                + ", ".join(clips[::c] if all(len(set(clips[i:i + c])) == 1 for i in range(0, len(clips), c)) else clips))
    return " → ".join("episode" if s == "main" else s for s in pattern)


def make_pattern(episodes, clips_each, pools):
    return [s for pool in pools for s in ["main"] * episodes + [pool] * clips_each] or ["main"]


def ask_number(prompt, default, low=1, high=6):
    while True:
        answer = ask(prompt, str(default))
        if answer.isdigit() and low <= int(answer) <= high:
            return int(answer)
        print(f"Give a number from {low} to {high}.")


def pick_shows(lineup, record, grownups):
    """Toggle shows in record['shows'] until the user is happy."""
    dirs = {title_of(d): d for d in show_dirs() + (show_dirs(GROWN_ROOT) if grownups else [])}
    by_norm = {norm(t): t for t in dirs}
    # spell a show the way the schedule already does
    for t in record["shows"]:
        if norm(t) in by_norm:
            dirs[t] = dirs.pop(by_norm[norm(t)])
        else:
            dirs[t] = None
    titles = sorted(dirs, key=str.casefold)
    on = set(record["shows"])
    while True:
        print()
        for i, t in enumerate(titles, 1):
            print(f"  {i:2}  [{'x' if t in on else ' '}] {t}{'' if dirs[t] else '   (not on disk)'}")
        answer = ask("Numbers to switch on or off, e.g. 3 7 12 (Enter when done)")
        if not answer:
            if on:
                break
            print("Pick at least one show.")
            continue
        picked = re.split(r"[\s,]+", answer)
        if not all(n.isdigit() and 1 <= int(n) <= len(titles) for n in picked):
            print("Use the numbers from the list.")
            continue
        for n in picked:
            t = titles[int(n) - 1]
            if t not in on and dirs[t] and not videos(dirs[t]):
                print(f"{t} has no videos yet")
            elif '"' in t:
                print(f"{t}: ErsatzTV can't search for a title with a double quote in it")
            else:
                on ^= {t}
    for t in on - set(record["shows"]):
        if dirs[t]:
            need_runtime(lineup, t, dirs[t])
    record["shows"] = [t for t in record["shows"] if t in on] + [t for t in titles if t in on - set(record["shows"])]


def pool_options(lineup, grownups):
    """Pools with no length are grown-up trailers, which can't be timed into a block."""
    return [(p, f"{p:12} {', '.join(v['folders'])}") for p, v in lineup["clips"].items()
            if grownups or "mins" in v]


def pick_between(lineup, record, grownups):
    options = pool_options(lineup, grownups)
    print(f"\nNow: {describe_pattern(record.get('pattern', ['main']))}\n")
    for i, (_, text) in enumerate(options, 1):
        print(f"  {i:2}  {text}")
    print("   0  nothing, just episodes")
    while True:
        answer = ask("Which clips, in the order they should take turns, e.g. 3 1 3 (Enter keeps it as is)")
        if not answer:
            return
        picked = re.split(r"[\s,]+", answer)
        if picked == ["0"]:
            record["pattern"] = ["main"]
            return
        if all(n.isdigit() and 1 <= int(n) <= len(options) for n in picked):
            break
        print("Use the numbers from the list.")
    episodes = ask_number("How many episodes before each break", 1)
    clips = ask_number("How many clips in each break", 1)
    record["pattern"] = make_pattern(episodes, clips, [options[int(n) - 1][0] for n in picked])


def pick_pad(lineup, block):
    print("\nWhen a block ends before the next one starts, these fill the gap:")
    options = pool_options(lineup, False)
    pad = choose("Number (Enter keeps it as is)", options)
    if pad in dict(options):
        block["pad"] = pad
    elif pad:
        print("Not on the list, so nothing changed.")


def change_end(blocks, i):
    block = blocks[i]
    if i == len(blocks) - 1:
        print("The last block always runs to 6 AM. Change when the one before it ends, or split this one.")
        return
    nxt = blocks[i + 1]
    low, high = block["from"] + 1, nxt["until"] - 1
    h = parse_hour(ask(f"End at what time, {clock(low)} to {clock(high)} (on the hour)"))
    if h is None or not low <= h <= high:
        print("That doesn't fit, so nothing changed.")
        return
    block["until"] = nxt["from"] = h


def split_block(lineup, blocks, i):
    block = blocks[i]
    low, high = block["from"] + 1, block["until"] - 1
    if low > high:
        print("It's only an hour long.")
        return
    h = parse_hour(ask(f"Split at what time, {clock(low)} to {clock(high)} (on the hour)"))
    if h is None or not low <= h <= high:
        print("That doesn't fit, so nothing changed.")
        return
    # block names share ErsatzTV's content keys with the clip pools
    taken = {b["name"] for b in blocks} | set(lineup["clips"])
    while True:
        name = slug(ask(f"Name for the part from {clock(h)} on", f"from-{slug(clock(h))}"))
        if name and name not in taken:
            break
        print("That name is taken.")
    new = copy.deepcopy(block) | {"name": name, "from": h}
    block["until"] = h
    blocks.insert(i + 1, new)
    print("Both parts play the same shows for now; change either one.")


def remove_block(blocks, i):
    if len(blocks) == 1:
        print("It's the only block.")
        return
    gone = blocks.pop(i)
    if i:
        blocks[i - 1]["until"] = gone["until"]
        print(f"{blocks[i - 1]['name']} now runs {span(blocks[i - 1])}.")
    else:
        blocks[0]["from"] = gone["from"]
        print(f"{blocks[0]['name']} now runs {span(blocks[0])}.")


def print_block(block, n=""):
    print(f"  {n:>2}  {block['name']}, {span(block)}")
    print(f"        shows:    {'a movie first, then ' if 'movie' in block else ''}{', '.join(block['shows'])}")
    print(f"        between:  {describe_pattern(block['pattern'])}")
    print(f"        gaps:     {block['pad']}")


def edit_block(lineup, channel, i):
    blocks = channel["blocks"]
    while i < len(blocks):
        block = blocks[i]
        print(f"\n{channel['name']}")
        print_block(block)
        print()
        what = choose("Change what? (Enter to go back)", [
            ("shows", "the shows"), ("between", "what plays between them"), ("pad", "what fills the gap at the end"),
            ("end", "when it ends"), ("split", "split it in two"), ("remove", "remove it")])
        if what == "shows":
            pick_shows(lineup, block, channel.get("grownups"))
        elif what == "between":
            pick_between(lineup, block, False)
        elif what == "pad":
            pick_pad(lineup, block)
        elif what == "end":
            change_end(blocks, i)
        elif what == "split":
            split_block(lineup, blocks, i)
            return
        elif what == "remove":
            remove_block(blocks, i)
            return
        elif not what:
            return
        else:
            print("Pick a number from the list.")


def remove_channel(lineup, number):
    name = lineup["channels"][number]["name"]
    if ask(f"Remove channel {number}, {name}? The files stay. (y/n)", "n").lower() not in {"y", "yes"}:
        return False
    del lineup["channels"][number]
    print(f"Once it's live, also delete channel {number} and its playout at http://localhost:8409.")
    return True


def edit_channel(lineup, number):
    channel = lineup["channels"][number]
    while True:
        print(f"\nChannel {number}, {channel['name']}")
        if "blocks" in channel:
            for i, b in enumerate(channel["blocks"], 1):
                print_block(b, str(i))
            answer = ask("\nBlock to change, x to remove the channel (Enter to go back)")
            if answer.isdigit() and 1 <= int(answer) <= len(channel["blocks"]):
                edit_block(lineup, channel, int(answer) - 1)
                continue
        else:
            options = []
            if "shows" in channel:
                print(f"  shows:    {', '.join(channel['shows'])}")
                print(f"  order:    {channel.get('order', 'shuffle')}")
                options = [("shows", "the shows"), ("order", "shuffled or in order")]
            else:
                print("  plays a whole library, not single shows")
            print(f"  between:  {describe_pattern(channel.get('pattern', ['main']))}\n")
            options.append(("between", "what plays between"))
            answer = choose("Change what? x to remove the channel (Enter to go back)", options)
            if answer == "shows":
                pick_shows(lineup, channel, channel.get("grownups"))
                continue
            if answer == "order":
                channel["order"] = "shuffle" if channel.get("order") == "chronological" else "chronological"
                continue
            if answer == "between":
                pick_between(lineup, channel, channel.get("grownups"))
                continue
        if not answer:
            return
        if answer.lower() == "x":
            if remove_channel(lineup, number):
                return
        else:
            print("Pick from the list.")


def new_channel(lineup):
    name = ask("\nChannel name")
    if not name or slug(name) in {slug(c["name"]) for c in lineup["channels"].values()} or not slug(name):
        print("It needs a name no other channel has.")
        return
    grownups = ask("Is it for grown-ups? (y/n)", "n").lower() in {"y", "yes"}
    free = next(n for n in range(21 if grownups else 1, 1000) if str(n) not in lineup["channels"])
    number = ask("Channel number", str(free))
    if not re.fullmatch(r"[1-9]\d{0,2}", number) or number in lineup["channels"]:
        print("That number is taken or isn't a number.")
        return
    channel = {"name": name, **({"grownups": True} if grownups else {}), "shows": []}
    pick_shows(lineup, channel, grownups)
    if not grownups and ask("Should it change through the day, morning to night? (y/n)", "n").lower() in {"y", "yes"}:
        channel["blocks"] = [{"name": "all-day", "from": 6, "until": 30, "shows": channel.pop("shows"),
                              "pattern": ["main"], "pad": next(iter(lineup["clips"]))}]
        pick_between(lineup, channel["blocks"][0], False)
        pick_pad(lineup, channel["blocks"][0])
        print("It's one long block for now; open it and split it.")
    else:
        pick_between(lineup, channel, grownups)
    lineup["channels"][number] = channel
    lineup["channels"] = dict(sorted(lineup["channels"].items(), key=lambda kv: int(kv[0])))
    group = "Give it a group blocked for every kid user." if grownups else \
        "Give it the group Big if Kid shouldn't see it."
    print(f"""
Once it's live, set it up one time at http://localhost:8409:
  1. Channels → Add: number {number}, name {name}, the nvenc profile. {group}
  2. Playouts → Add → Sequential → /schedules/{number}.yaml""")


def clear_missing(lineup, missing):
    gone = set(missing)
    for place, record in show_places(lineup).items():
        left = [t for t in record["shows"] if t not in gone]
        if left:
            record["shows"] = left
        elif gone & set(record["shows"]):
            print(f"  {place} would have nothing left, so it's unchanged; give it a show or remove it")
    still = set(missing_shows(lineup))
    print(f"  cleared: {', '.join(t for t in missing if t not in still) or 'none'}")


def schedule(number=None):
    lineup = load()
    before = copy.deepcopy(lineup)
    if number is not None:
        number = next((n for n, c in lineup["channels"].items() if number in (n, slug(c["name"])) or
                       slug(number) == slug(c["name"])), None)
        if number is None:
            raise Oops("no such channel; `tv where` lists them")
        edit_channel(lineup, number)
    while True:
        print("\nChannels")
        for n, c in lineup["channels"].items():
            about = f"{len(c['blocks'])} time blocks" if "blocks" in c else \
                ", ".join(c["shows"]) if "shows" in c else "a whole library"
            print(f"  {n:>3}  {c['name']:22} {about}")
        missing = missing_shows(lineup)
        print("\n    n  new channel")
        if missing:
            print(f"    c  clear out {len(missing)} deleted show{'s' * (len(missing) != 1)}: {', '.join(missing)}")
        answer = ask("\nChannel number to change (Enter when done)").lower()
        if not answer:
            break
        if answer in lineup["channels"]:
            edit_channel(lineup, answer)
        elif answer == "n":
            new_channel(lineup)
        elif answer == "c" and missing:
            clear_missing(lineup, missing)
        else:
            print("Pick from the list.")
    if lineup == before:
        print("Nothing changed.")
        return 0
    if ask("Save these changes? (y/n)", "y").lower() not in {"y", "yes"}:
        print("Thrown away; the schedule is as it was.")
        return 0
    if load() != before:
        raise Oops("the schedule changed on disk while this was open, so nothing was saved; run it again")
    save(lineup)
    if ask("Put it on air now? Takes a rebuild. (y/n)", "y").lower() in {"y", "yes"}:
        go_live()
    else:
        print("Saved. Run `tv live` when you're ready.")
    return 0


# ---- the guided way --------------------------------------------------------

def ask(prompt, default=""):
    try:
        return input(f"{prompt}{f' [{default}]' if default else ''}: ").strip() or default
    except EOFError:
        raise Oops("this asks questions, so it needs a terminal; `tv help` lists the direct commands") from None


def choose(prompt, options, default=""):
    """options: [(value, text)]; returns a value, or what was typed instead."""
    for i, (_, text) in enumerate(options, 1):
        print(f"  {i:2}  {text}")
    answer = ask(prompt, default)
    if answer.isdigit() and 1 <= int(answer) <= len(options):
        return options[int(answer) - 1][0]
    return answer


def choose_place(kind):
    lineup = load()
    print("\nWhere should it air?")
    if kind == "clips":
        options = [(p, f"{p:12} between shows on {', '.join(used_on(lineup, p)) or 'nothing yet'}") for p in lineup["clips"]]
    else:
        options = [(slug(c["name"]), c["name"]) for c in lineup["channels"].values()
                   if not c.get("grownups") and ("blocks" in c or "shows" in c)]
    while True:
        place = choose("Number, or Enter to decide later", options)
        if not place:
            return []
        if place in dict(options):
            break
        print("Pick a number from the list.")
    blocks = pick_places(lineup, kind, place)
    if len(blocks) > 1:
        print("\nWhen?")
        records = show_places(lineup)
        part = choose("Number", [(place, "all day"), *((p, f"{p.split('.')[1]}, {span(records[p])}") for p in blocks)], "1")
        place = part if part in blocks else place
    return [place]


def guided(sources):
    if not sources:
        sources = ask("Paste a YouTube link (no quotes needed)").split()
    if not sources:
        raise Oops("nothing to add")
    if not all(map(is_url, sources)):
        bad = [s for s in sources if not is_url(s) and not Path(s).expanduser().exists()]
        if bad:
            raise Oops(f"not a link or a file: {bad[0]}")
        sources = [s if is_url(s) else str(Path(s).expanduser()) for s in sources]
        default = "2"
    else:
        print("Looking it up…", flush=True)
        try:
            rows = [r for u in sources for r in tv_show.listing(tv_show.clean_url(u))]
        except RuntimeError as err:
            raise Oops(str(err)) from None
        if not rows:
            raise Oops("YouTube lists no videos there")
        print(f"\n{len(rows)} video{'s' * (len(rows) != 1)}:")
        for _, _, title, secs in rows[:5]:
            print(f"  {title}" + (f"  ({secs / 60:.0f} min)" if secs else ""))
        if len(rows) > 5:
            print(f"  … and {len(rows) - 5} more")
        lengths = [s for *_, s in rows if s]
        long = lengths and sum(lengths) / len(lengths) > 10 * 60
        default = "1" if long or any(tv_show.episode_number(t) for _, _, t, _ in rows) else "2"

    print("\nWhat is it?")
    kind = choose("Number", [("show", "a show, with episodes"),
                             ("clips", "clips to play between shows")], default)
    if kind == "show":
        return guided_show(sources, rows if all(map(is_url, sources)) else None)
    if kind == "clips":
        return guided_clips(sources)
    raise Oops("answer 1 or 2")


def guided_show(urls, rows):
    if rows is None:
        raise Oops(f"files for a show go in {TV_ROOT}/<Name (Year)>/Season 01/ by hand, then `tv air`")
    while True:
        try:
            name = show_folder_name(ask('\nShow name and year, e.g. "Finding Stuff Out (2014)"').strip("\"'"))
            break
        except Oops as err:
            print(err)
    season = None
    if not any(tv_show.episode_number(t) for _, _, t, _ in rows):
        print("The titles have no episode numbers, so they'll be numbered in playlist order.")
        while not (answer := ask("Which season", "1")).isdigit() or not int(answer):
            print("Give a number.")
        season = int(answer)
    print("\nThis is what would download:", flush=True)
    get_show(name, urls, season, dry=True)
    if ask("\nDownload these? (y/n)", "y").lower() not in {"y", "yes"}:
        print("Nothing downloaded.")
        return 0
    on = find_show(name) and airing(load(), "shows", title_of(find_show(name)))
    return get_show(name, urls, season, places=[] if on else choose_place("shows"))


def guided_clips(sources):
    print("\nWhich folder?")
    options = [(n, n) for n in clip_folders()]
    while True:
        folder = choose("Number, or type a new name: kids/NAME or adults/NAME", options)
        try:
            dest = clip_folder(folder)
            break
        except Oops as err:
            print(err)
    name = dest.split("/", 1)[1]
    airs = name == "music-videos" or airing(load(), "clips", name)
    return get_clips(dest, sources, [] if airs else choose_place("clips"))


# ---- command line ----------------------------------------------------------

def parser():
    ap = argparse.ArgumentParser(prog="tv", add_help=False)
    ap.add_argument("-h", "--help", action="store_true")
    sub = ap.add_subparsers(dest="cmd")

    def cmd(name, about, examples=""):
        return sub.add_parser(name, description=about, epilog=examples and "examples:\n" + examples,
                              formatter_class=argparse.RawDescriptionHelpFormatter)

    p = cmd("add", "Add videos by answering questions: show or clips, name, where it airs.",
            "  tv add\n  tv add 'https://youtube.com/playlist?list=…'")
    p.add_argument("source", nargs="*", help="links or files; none = it asks")

    p = cmd("show", "Download a playlist as a show with episodes.\n\n"
            'Episode numbers come from the titles ("S2E5", "Season 2 Episode 5"), or from\n'
            "playlist order when no title has one. With no URL, rechecks the saved ones.",
            "  tv show \"Finding Stuff Out (2014)\" 'https://youtube.com/playlist?list=…' --on science\n"
            "  tv show \"Finding Stuff Out\" URL --season 2 --dry-run")
    p.add_argument("name", help='"Name (Year)"; the year is optional once the show exists')
    p.add_argument("url", nargs="*")
    p.add_argument("--season", type=int, help="season, when the titles have no numbers")
    p.add_argument("--on", action="append", default=[], metavar="PLACE", help="also air it there (see `tv where`)")
    p.add_argument("--dry-run", action="store_true", help="only show what would download")

    p = cmd("clips", "Download videos that play between shows, or copy in your own files.",
            "  tv clips crafts 'https://youtube.com/playlist?list=…'\n"
            "  tv clips kid-shorts ~/Videos/edits/\n"
            "  tv clips kids/space-songs URL --on science")
    p.add_argument("folder", help="an existing folder (see `tv list`) or a new kids/NAME or adults/NAME")
    p.add_argument("source", nargs="+", help="links, files, or a folder of files")
    p.add_argument("--on", action="append", default=[], metavar="PLACE", help="also air it there (see `tv where`)")

    p = cmd("update", "Fetch what's new in saved playlists: all of them, or the ones named.",
            '  tv update\n  tv update "Finding Stuff Out" science --dry-run')
    p.add_argument("name", nargs="*")
    p.add_argument("--dry-run", action="store_true", help="only show what would download")

    p = cmd("schedule", "Change what airs when: shows, time blocks, what plays between, new channels.\n"
            "Nothing is saved until the end, when it asks.",
            "  tv schedule\n  tv schedule cartoons")
    p.add_argument("channel", nargs="?", help="name or number; none = it asks")
    cmd("gui", "Open a window for the channels' time blocks, shows, clips and commercials.")
    cmd("live", "Put schedule changes on air: rebuild like `nrs`, then commit the schedule and playlists.")

    cmd("list", "Every show and clip folder, how many videos, and where it airs.")
    cmd("where", "The places a show or clip folder can air.")

    p = cmd("air", "Put a show or clip folder on a channel. Takes effect after `tv live`.",
            '  tv air "KaBlam!" cartoons\n  tv air "KaBlam!" cartoons.day\n  tv air halloween brainBreaks')
    p.add_argument("name")
    p.add_argument("place", nargs="+")

    p = cmd("off", "Take a show or clip folder off the air. The files stay. Takes effect after `tv live`.",
            "  tv off halloween")
    p.add_argument("name")
    p.add_argument("place", nargs="*", help="none = everywhere it airs")

    p = cmd("ads", "Download commercial compilations and cut them into spots.\n"
            "No channel airs commercials right now.", "  tv ads kids/halloween URL")
    p.add_argument("pool", help="kids/NAME or adults/NAME")
    p.add_argument("source", nargs="+")

    p = cmd("help", "Help for one command.")
    p.add_argument("command", nargs="?")
    return ap, sub.choices


def run(argv):
    ap, commands = parser()
    if argv and is_url(argv[0]):
        argv = ["add", *argv]
    a = ap.parse_args(argv)
    if a.cmd == "help" and a.command:
        if a.command not in commands:
            raise Oops(f"no command {a.command!r}; `tv help` lists them")
        commands[a.command].print_help()
    elif a.help or a.cmd in (None, "help"):
        print(__doc__.strip())
    elif a.cmd == "add":
        return guided(a.source)
    elif a.cmd == "show":
        return get_show(show_folder_name(a.name), a.url, a.season, a.dry_run, a.on)
    elif a.cmd == "clips":
        return get_clips(a.folder, a.source, a.on)
    elif a.cmd == "update":
        return update(a.name, a.dry_run)
    elif a.cmd == "schedule":
        return schedule(a.channel)
    elif a.cmd == "gui":
        try:
            os.execvp("tv-gui", ["tv-gui"])
        except FileNotFoundError:
            raise Oops("the window isn't installed yet; rebuild with nrs first") from None
    elif a.cmd == "live":
        go_live()
    elif a.cmd == "list":
        show_list()
    elif a.cmd == "where":
        show_where()
    elif a.cmd == "air":
        if put_on(a.name, a.place):
            finish(True, downloaded=False)
    elif a.cmd == "off":
        take_off(a.name, a.place)
        finish(True, downloaded=False)
    elif a.cmd == "ads":
        return subprocess.run([HERE / "tv-ads.sh", a.pool, *a.source], check=False).returncode
    return 0


def main():
    try:
        return run(sys.argv[1:])
    except Oops as err:
        print(f"tv: {err}", file=sys.stderr)
        return 1
    except KeyboardInterrupt:
        print("\nstopped; run it again to pick up where it left off", file=sys.stderr)
        return 130


if __name__ == "__main__":
    sys.exit(main())
