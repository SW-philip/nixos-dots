"""Filesystem paths for the theme engine."""
from pathlib import Path

# ── Paths ─────────────────────────────────────────────────────────────────────
NIXOS_ROOT = Path(__file__).resolve().parents[2]
THEMES_ROOT = NIXOS_ROOT / "themes"
DARK_DIR  = THEMES_ROOT / "Dark"
# Themes derived from the official Rose Pine palette: derive_full_palette must
# not harmonize their accents, whichever folder they live in.
ROSE_PINE_SLUGS = frozenset({"midnight-rose", "indigo-rose", "cream-terracotta"})
MAKE_WALLPAPER = NIXOS_ROOT / "scripts" / "make-splotch-bg.py"
