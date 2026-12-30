"""Scores for one app, each 0-100 within its category, plus the reasons behind them.

popular  how many people install it
healthy  still released, current in nixpkgs, looked after
loved    favorited more than apps of its size and age usually are
gem      healthy and loved, but not already famous
A signal that is missing is left out of the average, never counted as zero.
"""
import bisect, collections, math, re

DAY = 86400
# Days for a release's freshness to halve. A finished game is still a good game.
HALF_LIFE = {"game": 1500}
HALF_LIFE_DEFAULT = 500
# Favorites everyone is assumed to have as expected: holds small counts near average.
PRIOR = 12
MIN_INSTALLS = 100


def mean(pairs):
    """Weighted mean of (value, weight), skipping unknown values."""
    known = [(v, w) for v, w in pairs if v is not None]
    return sum(v * w for v, w in known) / sum(w for _, w in known) if known else None


def fit(xs, ys):
    """Least squares line, as a function."""
    mx, my = sum(xs) / len(xs), sum(ys) / len(ys)
    var = sum((x - mx) ** 2 for x in xs)
    slope = sum((x - mx) * (y - my) for x, y in zip(xs, ys)) / var if var else 0
    return lambda x: my + slope * (x - mx)


def affection(apps, now):
    """app id -> favorites against what its installs and time on Flathub predict (1 = typical)."""
    rows = [(a["app_id"], a.get("favorites_count") or 0, math.log(a["installs_last_month"]),
             math.log(max((now - int(a["added_at"])) / DAY, 30)))
            for a in apps if (a.get("installs_last_month") or 0) >= MIN_INSTALLS and a.get("added_at")]
    if len(rows) < 2:
        return {}
    logs = [math.log(f + 1) for _, f, _, _ in rows]
    size = fit([r[2] for r in rows], logs)
    age = fit([r[3] for r in rows], [y - size(r[2]) for y, r in zip(logs, rows)])
    return {i: (f + PRIOR) / (math.exp(size(s) + age(t)) + PRIOR) for i, f, s, t in rows}


def numbers(version):
    """The leading release number; None for snapshots, betas and commit hashes."""
    if re.search(r"unstable|alpha|beta|rc|~", version or ""):
        return None
    m = re.match(r"v?(\d+(?:\.\d+)*)(?!\w)", version or "")
    return [int(n) for n in m[1].split(".")][:3] if m else None


def currency(ours, theirs):
    """1 when nixpkgs has the latest release, less the further behind it is."""
    a, b = numbers(ours), numbers(theirs)
    if not a or not b or abs(a[0] - b[0]) > 50:  # 2024.1 against 3.2: different schemes
        return None
    if a >= b:
        return 1.0
    return 0.3 if a[0] < b[0] else 0.7


def usage(popcon):
    """Share of Debian installs in regular use, when popcon could tell for most of them."""
    if not popcon or popcon["inst"] < 300 or popcon["unknown"] > popcon["inst"] / 2:
        return None
    return popcon["vote"] / (popcon["inst"] - popcon["unknown"])


def percentiles(rows, key):
    """Turn row[key] into 0-1 ranks within each category."""
    groups = collections.defaultdict(list)
    for r in rows:
        if r[key] is not None:
            groups[r["cat"]].append(r[key])
    for g in groups.values():
        g.sort()
    for r in rows:
        if r[key] is not None:
            g = groups[r["cat"]]
            r[key] = (bisect.bisect_left(g, r[key]) + bisect.bisect_right(g, r[key])) / 2 / len(g)


def score(rows, now):
    """rows: dicts of id, cat, installs, love, popcon, added, released, version, latest, maintainers.

    Returns id -> {"g", "p", "h", "l", "why"}; g is None when too few people have it to say.
    """
    work = []
    for r in rows:
        ours, theirs = numbers(r["version"]), numbers(r["latest"])
        if ours and theirs and ours > theirs:  # its release notes stopped being kept
            r = r | {"released": 0, "latest": ""}
        # A date from well before the app joined Flathub is usually a placeholder: KiCad's
        # current version is dated 2011.
        if r["released"] < r["added"] - 365 * DAY:
            r = r | {"released": 0}
        days = (now - r["released"]) / DAY if r["released"] else None
        fresh = 0.5 ** (max(days, 0) / HALF_LIFE.get(r["cat"], HALF_LIFE_DEFAULT)) if days is not None else None
        work.append({"id": r["id"], "cat": r["cat"], "row": r, "days": days,
                     "popular": r["installs"], "love": r["love"], "usage": usage(r["popcon"]),
                     "current": currency(r["version"], r["latest"]),
                     "healthy": mean([(fresh, 5), (currency(r["version"], r["latest"]), 3),
                                      (1.0 if r["maintainers"] else 0.0, 2)])})
    for key in ("popular", "love", "usage", "healthy"):
        percentiles(work, key)
    out = {}
    for w in work:
        loved = mean([(w["love"], 4), (w["usage"], 1)]) if w["love"] is not None else None
        gem = None
        if loved is not None:
            gem = 0.5 * loved + 0.3 * w["healthy"] + 0.2 * (1 - w["popular"])
        out[w["id"]] = {k: None if v is None else round(100 * v) for k, v in
                        (("g", gem), ("p", w["popular"]), ("h", w["healthy"]), ("l", loved))}
        out[w["id"]]["why"] = reasons(w)
    return out


def reasons(w):
    r, why = w["row"], []
    if r["love"] is not None and r["love"] >= 1.5:
        why.append(f"Favorited {r['love']:.1f}× as often as apps its size")
    use = usage(r["popcon"])
    if use is not None and use >= 0.3 and w["usage"] >= 0.75:
        why.append(f"{round(100 * use)}% of Debian users who have it use it regularly, high for its kind")
    if w["days"] is not None:
        if w["days"] < 45:
            why.append("New release in the last few weeks")
        elif w["days"] > 1095 and r["cat"] != "game":
            why.append(f"No release in {int(w['days'] // 365)} years")
    if w["current"] is not None and w["current"] < 0.5:
        why.append(f"NixOS has {r['version']}; the latest is {r['latest']}")
    if not r["maintainers"]:
        why.append("Nobody is looking after the NixOS package")
    return why
