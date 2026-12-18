"""The live theme's colours, from the palette.sh that drmis rewrites."""

import re
from pathlib import Path

PATH = Path.home() / ".config/waybar/palette.sh"


def load(path=PATH):
    try:
        return dict(re.findall(r'^export (\w+)="([^"]*)"', Path(path).read_text(), re.MULTILINE))
    except OSError:
        return {}


def css(p):
    """Colours only; without a palette GTK's own theme stands."""
    if not {"NIGHT", "LIGHT", "SUN", "HAZE", "DUSK"} <= p.keys():
        return ""
    return f"""
window.vespr {{ background: {p['NIGHT']}; color: {p['LIGHT']}; }}
window.vespr textview {{ color: {p['LIGHT']}; caret-color: {p['SUN']}; }}
window.vespr textview.draft {{ color: alpha({p['LIGHT']}, 0.34); }}
window.vespr textview text selection {{ background: alpha({p['SUN']}, 0.3); }}
window.vespr .foot {{ color: {p['HAZE']}; }}
window.vespr entry {{ background: {p['DUSK']}; color: {p['LIGHT']}; caret-color: {p['SUN']}; }}
window.vespr entry:focus-within {{ outline-color: {p['SUN']}; }}
window.vespr button {{ background: {p['DUSK']}; color: {p['LIGHT']}; }}
window.vespr button:hover, window.vespr button:focus {{ background: {p['SUN']}; color: {p['NIGHT']}; }}
window.vespr progressbar trough {{ background: {p['DUSK']}; }}
window.vespr progressbar progress {{ background: {p['SUN']}; }}
"""
