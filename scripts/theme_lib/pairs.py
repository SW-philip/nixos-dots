"""PAIR links between themes: "the next theme in my group"."""
import re
from pathlib import Path

_PAIR_RE = re.compile(r'^  PAIR\s*=\s*"[^"]*";\n', re.MULTILINE)
_TEMPO_RE = re.compile(r'^(  ARC\s*=\s*"[^"]*";\n)', re.MULTILINE)


def set_pair(theme_dir: Path, other_slug: str) -> bool:
    """Write PAIR = "<other>" into the theme's palette .nix (after ARC).
    Returns True if the file changed."""
    nix = Path(theme_dir) / f"palette-{Path(theme_dir).name}.nix"
    text = nix.read_text()
    line = f'  PAIR    = "{other_slug}";\n'
    if _PAIR_RE.search(text):
        new = _PAIR_RE.sub(line, text, count=1)
    else:
        new, n = _TEMPO_RE.subn(lambda m: m.group(1) + line, text, count=1)
        if n != 1:
            raise ValueError(f"{nix}: no ARC line to anchor PAIR after")
    if new == text:
        return False
    nix.write_text(new)
    return True


def find_pairs(themes_root: Path) -> list[tuple[Path, Path]]:
    """(dark_dir, light_dir) for every slug / slug-light and slug-dark / slug pair."""
    dark, light = Path(themes_root) / "Dark", Path(themes_root) / "Light"
    pairs = []
    for d in sorted(dark.iterdir()) if dark.is_dir() else []:
        twin = light / f"{d.name}-light"
        if twin.is_dir():
            pairs.append((d, twin))
    for l in sorted(light.iterdir()) if light.is_dir() else []:
        twin = dark / f"{l.name}-dark"
        if twin.is_dir():
            pairs.append((twin, l))
    return pairs


def get_pair(theme_dir: Path) -> str | None:
    m = _PAIR_RE.search((Path(theme_dir) / f"palette-{Path(theme_dir).name}.nix").read_text())
    return m.group(0).split('"')[1] if m else None


def drop_pair(theme_dir: Path) -> None:
    nix = Path(theme_dir) / f"palette-{Path(theme_dir).name}.nix"
    nix.write_text(_PAIR_RE.sub("", nix.read_text()))


def find_theme(themes_root: Path, slug: str) -> Path | None:
    return next((d for d in sorted(Path(themes_root).glob(f"*/{slug}"))
                 if (d / f"palette-{slug}.nix").exists()), None)


def join_group(new_dir: Path, source_dir: Path, themes_root: Path) -> list[str]:
    """Put `new_dir` in `source_dir`'s group, taking the place of any member filed in
    the same family. Returns the slugs it displaced, which end up unpaired."""
    group, cur = [Path(source_dir)], get_pair(source_dir)
    while cur and cur not in [d.name for d in group]:
        d = find_theme(themes_root, cur)
        if d is None:
            break
        group.append(d)
        cur = get_pair(d)
    out = [d for d in group[1:] if d.parent.name == new_dir.parent.name and d.name != new_dir.name]
    ring = [d for d in group if d not in out and d.name != new_dir.name] + [new_dir]
    for d in out:
        drop_pair(d)
    for i, d in enumerate(ring):
        set_pair(d, ring[(i + 1) % len(ring)].name)
    return [d.name for d in out]
