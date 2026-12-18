"""vespr: a page, and a star for every ten minutes of writing on it.

  vespr          carry on with the latest draft in ~/Documents/Writing
  vespr new      start an empty one
  vespr FILE     open that text file, or bring in a copy of that .odt
  vespr export [FILE]   write the latest draft, or FILE, to Writing/odt"""

import argparse
import os
import sys
import zipfile
from datetime import date
from pathlib import Path

from . import draft, odt
from .quiet import quiet

FOLDER = Path(os.environ.get("VESPR_FOLDER", Path.home() / "Documents/Writing"))
STATE = Path(os.environ.get("XDG_STATE_HOME", Path.home() / ".local/state")) / "vespr"


def bring_in(source):
    """A plain-text copy of an .odt among the drafts; the .odt itself is left alone."""
    path = FOLDER / f"{source.stem}.txt"
    if path.exists():
        return path, f"{source.name} was brought in before. This is that copy."
    draft.write_atomic(path, odt.read(source).encode("utf-8"))
    return path, f"A plain-text copy of {source.name}. The original is untouched."


def main():
    ap = argparse.ArgumentParser(prog="vespr", description=__doc__,
                                 formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("what", nargs="?", metavar="new | export | FILE")
    ap.add_argument("file", nargs="?", help=argparse.SUPPRESS)
    args = ap.parse_args()
    what, notice = args.what, ""
    if args.file and what != "export":
        ap.error("one thing at a time")
    try:
        if what == "export":
            path = Path(args.file) if args.file else draft.latest(FOLDER)
            if not path:
                ap.error(f"no drafts in {FOLDER}")
            print(odt.export(FOLDER, path.stem, path.read_text(encoding="utf-8")))
            return 0
        if what and what != "new":
            path = Path(what)
            if path.suffix.lower() == ".odt":
                path, notice = bring_in(path)
            elif path.suffix.lower() in (".docx", ".doc", ".rtf", ".pdf"):
                ap.error(f"{path.name}: save it as .odt in LibreOffice first")
        else:
            path = (None if what else draft.latest(FOLDER)) or draft.fresh(FOLDER, date.today())
        d = draft.Draft(path, STATE / "snapshots")
    except (OSError, ValueError, KeyError, AttributeError, SyntaxError, zipfile.BadZipFile) as e:
        ap.error(f"can't open that: {e}")
    from .app import run
    with quiet():
        return run(d, FOLDER, notice)


if __name__ == "__main__":
    sys.exit(main())
