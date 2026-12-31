#!/usr/bin/env python3
"""auto-theme.py — regenerate every theme's derived files (`drmis regen`).

Palettes are kept as they are; --force re-derives them from their recorded SEED_*
colours, except where a LOCKED marker says the file is the only source. New themes
come from theme-new.py (`drmis new`).
"""

import argparse
import sys

from theme_lib.locking import is_locked
from theme_lib.palette import derive_full_palette
from theme_lib.paths import ROSE_PINE_SLUGS, THEMES_ROOT
from theme_lib.registry import _read_sh_palette, register_theme


def main():
    parser = argparse.ArgumentParser(description="Regenerate the derived files of every theme.")
    parser.add_argument("--family", metavar="NAME", help="limit to one family (Dark, Light)")
    parser.add_argument("--force", action="store_true", help="re-derive unlocked palettes from their seed colours")
    args = parser.parse_args()

    if args.family:
        family_dirs = [THEMES_ROOT / args.family]
        if not family_dirs[0].is_dir():
            print(f"Family '{args.family}' not found in {THEMES_ROOT}", file=sys.stderr)
            sys.exit(1)
    else:
        family_dirs = [d for d in sorted(THEMES_ROOT.iterdir()) if d.is_dir()]
    seeds_keys = ("NIGHT", "MARS", "VENUS", "NEPTUNE", "URANUS")
    ok = fail = skip = 0
    for fam_dir in family_dirs:
        print(f"\n── {fam_dir.name} ──")
        for theme_dir in sorted(fam_dir.iterdir()):
            if not theme_dir.is_dir():
                continue
            slug = theme_dir.name
            sh_path = theme_dir / f"palette-{slug}.sh"
            if not sh_path.exists():
                print(f"  {slug}: no palette-{slug}.sh, skipping")
                skip += 1
                continue
            if is_locked(theme_dir):
                print(f"  {slug}: locked, skipping")
                skip += 1
                continue
            try:
                if args.force:
                    # --force: re-derive the palette from seed colors (requires seeds).
                    # A generated .sh stores them as SEED_*; legacy files used bare names.
                    raw = _read_sh_palette(sh_path)
                    initial = {k: raw[f"SEED_{k}"] if f"SEED_{k}" in raw else raw.get(k)
                               for k in seeds_keys}
                    missing = [k for k in seeds_keys if not initial.get(k)]
                    if missing:
                        print(f"  {slug}: no seeds to re-derive {missing}, skipping")
                        skip += 1
                        continue
                    fam = "Rose-Pine" if slug in ROSE_PINE_SLUGS else fam_dir.name
                    p = derive_full_palette(initial, family=fam)
                    register_theme(slug, p, "batch", force=True, output_dir=theme_dir, raw_seeds=initial)
                else:
                    # Default: regenerate derived files (wallpaper) from the existing
                    # palette — preserves palette-*.sh, needs no seeds. This is what makes
                    # `drmis regen` work on themes stored in the horizn palette, which carry no BASE/LOVE seeds.
                    register_theme(slug, {}, "batch", force=False, output_dir=theme_dir)
                print(f"  {slug}: ok")
                ok += 1
            except Exception as e:
                print(f"  {slug}: failed: {e}")
                fail += 1
    print(f"\nBatch complete: {ok} updated, {skip} skipped, {fail} failed")


if __name__ == "__main__":
    main()
