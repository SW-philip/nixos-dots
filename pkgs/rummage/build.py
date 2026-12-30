#!/usr/bin/env python3
"""Refresh data/ (what the page lists) from nixpkgs, Flathub and Debian popcon.

    nix shell nixpkgs#brotli -c python3 pkgs/rummage/build.py

nixpkgs says what can be installed; Flathub supplies friendly names, categories,
icons, screenshots and install counts; popcon ranks the command-line tools.
"""
import argparse, collections, gzip, json, lzma, pathlib, re, shutil, subprocess, textwrap, time, urllib.request
import xml.etree.ElementTree as ET

import score

HERE = pathlib.Path(__file__).resolve().parent
CACHE = pathlib.Path.home() / ".cache/rummage"
DATA = HERE / "data"
CHANNEL = "https://channels.nixos.org/{}/packages.json.br"
APPSTREAM = "https://dl.flathub.org/repo/appstream/x86_64/appstream.xml.gz"
POPULAR = "https://flathub.org/api/v2/collection/popular?page={}&per_page=250"
POPCON = "https://popcon.debian.org/by_inst.gz"
# Flathub apps whose homepage leads to a sibling package instead.
FIXED = {"org.openshot.OpenShot": "openshot-qt", "com.github.zadam.trilium": "trilium-desktop",
         "net.epson.epsonscan2": "epsonscan2", "io.github.Qalculate": "qalculate-gtk",
         "org.radare.iaito": "iaito", "de._0x539.gobby": "gobby",
         "io.gitlab.secu_design.usb-imager": ""}  # not nixpkgs' usbimager
# popcon counts above this are what Debian preinstalls, not what anyone chose.
PREINSTALLED = 120_000
STOP = set("a an and the for of to in on with your you is it that from by or as app application "
           "simple tool client based written using manager desktop linux software program gtk qt".split())


def fetch(url, name, max_age):
    path = CACHE / name
    if not path.exists() or time.time() - path.stat().st_mtime > max_age:
        print("fetch", url)
        tmp = path.with_suffix(".part")
        req = urllib.request.Request(url, headers={"User-Agent": "rummage", "Accept": "*/*"})
        with urllib.request.urlopen(req, timeout=120) as r, open(tmp, "wb") as f:
            shutil.copyfileobj(r, f)
        tmp.replace(path)
    return path


def packages(channel, max_age):
    path = fetch(CHANNEL.format(channel), channel + ".json.br", max_age)
    raw = subprocess.run(["brotli", "-dc", str(path)], stdout=subprocess.PIPE, check=True).stdout
    # KDE's apps live one level down; every other nested set is libraries and plugins.
    return {a: p for a, p in json.loads(raw)["packages"].items()
            if "." not in a or re.fullmatch(r"kdePackages\.[^.]+", a)}


def norm(s):
    return re.sub(r"[^a-z0-9]", "", s.lower())


def web(u):
    """A comparable form of a homepage URL."""
    if isinstance(u, list):
        u = u[0] if u else ""
    return re.sub(r"^https?://(www\.)?", "", (u or "").lower()).rstrip("/").removesuffix(".git")


def words(s):
    return {w for w in re.findall(r"[a-z]{3,}", (s or "").lower())} - STOP


def flathub(max_age):
    hits, page, pages = [], 1, 1
    while page <= pages:
        j = json.loads(fetch(POPULAR.format(page), f"popular-{page}.json", max_age).read_bytes())
        hits, pages, page = hits + j["hits"], j["totalPages"], page + 1
    extra = {}
    for c in ET.parse(gzip.open(fetch(APPSTREAM, "appstream.xml.gz", max_age))).getroot():
        shots = []
        for s in c.findall("screenshots/screenshot"):
            sizes = [(int(i.get("width") or 0), i.text) for i in s.findall("image")
                     if i.text and not any("lang" in k for k in i.attrib)]
            fits = [x for x in sizes if 500 <= x[0] <= 1000]
            if sizes:
                shots.append(min(fits)[1] if fits else max(sizes)[1])
        rel = max(((int(r.get("timestamp") or 0), r.get("version") or "") for r in c.findall("releases/release")
                   if r.get("type") != "development"), default=(0, ""))
        extra[(c.findtext("id") or "").removesuffix(".desktop")] = {
            "shots": shots[:4], "rel": rel, "urls": {web(u.text) for u in c.findall("url") if u.text}}
    return hits, extra


def pick(cands, name):
    """The plainest of several attributes for one app: firefox over firefox-esr-140."""
    return min(cands, key=lambda a: (norm(a.split(".")[-1]) != norm(name), "." in a, len(a), a))


def match(app, urls, pkgs, by_name, by_web):
    if app["app_id"] in FIXED:
        return FIXED[app["app_id"]] if FIXED[app["app_id"]] in pkgs else None
    name, tail = app["name"], app["app_id"].split(".")[-1]
    named = by_name[norm(name)] | by_name[norm(tail)] if norm(name) else by_name[norm(tail)]
    homed = set().union(*(by_web.get(u, set()) for u in urls)) if urls else set()
    if named & homed:
        return pick(named & homed, name)
    # A shared homepage is usually one project, though not always the app itself, and
    # many packages means a landing page.
    homed = {a for a in homed if pkgs[a]["meta"].get("mainProgram")
             and not re.search(r"^lib|-(server|cli|unwrapped)$|^trezord$|^fcast-client$|^systemdgenie$|^radare2$|^epson-escpr$", a)}
    if homed and len(homed) <= 3:
        return pick(homed, name)
    # A name alone can be a coincidence, so the descriptions have to agree too.
    about = words(app.get("summary")) | words(app.get("description"))
    agree = {a for a in named if len(words(pkgs[a]["meta"].get("description")) & about) >= 2}
    return pick(agree, name) if agree else None


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--max-age", type=float, default=20, help="hours before a source is refetched")
    args = ap.parse_args()
    CACHE.mkdir(parents=True, exist_ok=True)
    age = args.max_age * 3600

    pkgs = {a: p for a, p in packages("nixos-unstable", age).items()
            if p["meta"].get("available", True) and not p["meta"].get("broken")
            and not p["meta"].get("insecure")}
    old = packages("nixos-26.05", age * 30)
    stable = set(old) | {p.get("pname") for p in old.values()}  # a renamed attribute isn't new
    popcon = {}
    for line in gzip.open(fetch(POPCON, "popcon.gz", age), "rt", errors="replace"):
        f = line.split()
        if len(f) > 6 and f[0].isdigit():
            popcon[f[1]] = {"inst": int(f[2]), "vote": int(f[3]), "unknown": int(f[6])}

    by_name, by_web = collections.defaultdict(set), collections.defaultdict(set)
    for a, p in pkgs.items():
        by_name[norm(a.split(".")[-1])].add(a)
        by_name[norm(p.get("pname") or a)].add(a)
        if w := web(p["meta"].get("homepage")):
            by_web[w].add(a)

    def row(a):
        p, m = pkgs[a], pkgs[a]["meta"]
        home = m.get("homepage")
        r = {"a": a, "v": p.get("version") or "", "h": home[0] if isinstance(home, list) and home else home or "",
             "m": m.get("mainProgram") or ""}
        if m.get("unfree"):
            r["u"] = 1
        if a not in stable and p.get("pname") not in stable:
            r["n"] = 1
        if p.get("pname") not in (None, a):
            r["b"] = p["pname"]  # have.js lists pnames
        return r

    hits, extra = flathub(age)
    now = time.time()
    love = score.affection([h for h in hits if h.get("type") in ("desktop-application", "desktop")], now)
    apps, used, rows = [], set(), []
    for app in hits:  # most installed first, so the popular app wins a contested package
        if app.get("type") not in ("desktop-application", "desktop"):
            continue
        x = extra.get(app["app_id"], {"shots": [], "rel": (0, ""), "urls": set()})
        a = match(app, x["urls"], pkgs, by_name, by_web)
        if not a or a in used:
            continue
        used.add(a)
        cat = app.get("main_categories") or ""
        text = re.sub(r"<[^>]+>", " ", app.get("description") or "")
        cat = (cat[0] if isinstance(cat, list) and cat else cat) or "utility"
        p = pkgs[a]
        rows.append({"id": a, "cat": cat, "installs": app.get("installs_last_month") or 0,
                     "love": love.get(app["app_id"]), "popcon": popcon.get(a) or popcon.get(p.get("pname")),
                     "added": int(app.get("added_at") or 0), "released": x["rel"][0], "latest": x["rel"][1], "version": p.get("version") or "",
                     "maintainers": len(p["meta"].get("maintainers") or [])})
        apps.append(row(a) | {
            "t": app["name"], "d": app.get("summary") or "", "l": textwrap.shorten(text, 700, placeholder="…"),
            "i": app.get("icon") or "", "s": x["shots"], "p": app.get("installs_last_month") or 0,
            "c": cat, "k": app.get("sub_categories") or [],
            "w": " ".join(app.get("keywords") or [])[:200]})

    scores = score.score(rows, now)
    for app in apps:
        app["z"] = scores[app["a"]]

    tools = []
    for a, p in pkgs.items():
        if a in used or not p["meta"].get("mainProgram") or not p["meta"].get("description"):
            continue
        n = (popcon.get(a) or popcon.get(p.get("pname")) or {"inst": 0})["inst"]
        tools.append(row(a) | {"t": a.split(".")[-1], "d": p["meta"]["description"], "c": "tools",
                               "p": 0 if n > PREINSTALLED else n})

    DATA.mkdir(exist_ok=True)
    built = time.strftime("%Y-%m-%d")
    for name, var, rows in (("apps.js", "APPS", apps), ("tools.js", "TOOLS", tools)):
        body = json.dumps(rows, ensure_ascii=False, separators=(",", ":"))
        js = f'window.BUILT="{built}";window.{var}={body};\n'
        (DATA / f"{name}.xz").write_bytes(lzma.compress(js.encode(), preset=9))
    print(f"{len(apps)} apps, {sum('n' in a for a in apps)} new since 26.05, {len(tools)} tools")
    print(collections.Counter(a["c"] for a in apps).most_common())


if __name__ == "__main__":
    main()
