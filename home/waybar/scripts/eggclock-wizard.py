#!/usr/bin/env python3
"""
eggclock-wizard.py: An interactive wizard to customize the sayings and lore
for each animal in eggclock.
"""

import json
import os
import sys
from pathlib import Path

# Their lines live in eggclock.py; the wizard saves only the ones changed, beside
# their home's other data (the installed scripts are read-only).
BASE_DIR = Path(__file__).resolve().parent
sys.path.insert(0, str(BASE_DIR))
from eggclock import LORE as DEFAULT_LORE
from eggclock import LORE_FILE as LORE_JSON

RARITY_JSON = BASE_DIR / "eggclock-rarity.json"


def load_current_sayings():
    """Loads current sayings from JSON or falls back to defaults."""
    if LORE_JSON.exists():
        try:
            return json.loads(LORE_JSON.read_text(encoding="utf-8"))
        except Exception:
            pass
    return dict(DEFAULT_LORE)


def save_sayings(sayings):
    """Saves the lines that differ from hers; a reset animal drops out of the file."""
    changed = {em: line for em, line in sayings.items() if line and line != DEFAULT_LORE.get(em)}
    LORE_JSON.parent.mkdir(parents=True, exist_ok=True)
    LORE_JSON.write_text(json.dumps(changed, ensure_ascii=False, indent=2), encoding="utf-8")


def load_rarities():
    """Loads tiers/rarities to show context to the user if available."""
    if RARITY_JSON.exists():
        try:
            data = json.loads(RARITY_JSON.read_text(encoding="utf-8"))
            return data.get("animals", {})
        except Exception:
            pass
    return {}


# --- GUI IMPLEMENTATION (Tkinter) ---
def run_gui():
    import tkinter as tk
    from tkinter import messagebox, ttk

    sayings = load_current_sayings()
    rarities = load_rarities()

    root = tk.Tk()
    root.title("🥚 EggClock Sayings Wizard")
    root.geometry("760x640")
    root.minsize(680, 500)

    # Styling
    style = ttk.Style()
    style.theme_use("clam")
    # The theme's colours (palette.sh, rewritten on every theme change); Tk's
    # named defaults stand in only when no palette is installed.
    from waybar_palette import Palette
    try:
        pal = Palette().get()
    except OSError:
        pal = {}

    def c(name, fallback):
        return pal.get(name, fallback)

    bg_color = c("PIT", "black")
    fg_color = c("LIGHT", "white")
    accent_color = c("SUN", "gold")
    muted_color = c("HAZE", "gray")
    card_bg = c("PIT_SURFACE", "gray15")
    entry_bg = c("PIT_OVERLAY", "gray25")

    root.configure(bg=bg_color)
    style.configure("TFrame", background=bg_color)
    style.configure("TLabel", background=bg_color, foreground=fg_color, font=("Helvetica", 10))
    style.configure("Header.TLabel", background=bg_color, foreground=accent_color, font=("Helvetica", 16, "bold"))
    style.configure("Sub.TLabel", background=bg_color, foreground=muted_color, font=("Helvetica", 9, "italic"))

    # Top Header Banner
    top_frame = ttk.Frame(root, padding=15)
    top_frame.pack(fill="x")

    lbl_title = ttk.Label(top_frame, text="🥚 EggClock Sayings Wizard", style="Header.TLabel")
    lbl_title.pack(anchor="w")

    lbl_subtitle = ttk.Label(
        top_frame,
        text="Customize the fun sayings that show when each animal hatches! Only changed lines are saved; Reset brings hers back.",
        style="Sub.TLabel",
    )
    lbl_subtitle.pack(anchor="w", pady=(2, 0))

    # Main Scrollable Area
    main_container = ttk.Frame(root, padding=10)
    main_container.pack(fill="both", expand=True)

    canvas = tk.Canvas(main_container, bg=bg_color, highlightthickness=0)
    scrollbar = ttk.Scrollbar(main_container, orient="vertical", command=canvas.yview)
    scrollable_frame = ttk.Frame(canvas)

    scrollable_frame.bind(
        "<Configure>",
        lambda e: canvas.configure(scrollregion=canvas.bbox("all")),
    )

    canvas.create_window((0, 0), window=scrollable_frame, anchor="nw")
    canvas.configure(yscrollcommand=scrollbar.set)

    # Bind mouse wheel
    def _on_mousewheel(event):
        canvas.yview_scroll(int(-1 * (event.delta / 120)), "units")

    canvas.bind_all("<MouseWheel>", _on_mousewheel)

    canvas.pack(side="left", fill="both", expand=True)
    scrollbar.pack(side="right", fill="y")

    # Entries dictionary
    entries = {}

    # Create rows
    for i, (emoji, default_quote) in enumerate(DEFAULT_LORE.items()):
        current_quote = sayings.get(emoji, default_quote)
        rarity_tier = rarities.get(emoji, "common").upper()

        row_frame = tk.Frame(scrollable_frame, bg=card_bg, bd=1, relief="groove", padx=10, pady=8)
        row_frame.pack(fill="x", pady=4, padx=5, expand=True)

        # Emoji badge
        lbl_emoji = tk.Label(row_frame, text=emoji, font=("Helvetica", 20), bg=card_bg, width=3)
        lbl_emoji.pack(side="left", padx=(0, 10))

        # Rarity label
        tier_colors = {"COMMON": muted_color, "UNCOMMON": c("MOON", "skyblue"),
                       "RARE": c("METEOR", "orchid"), "LEGENDARY": c("FLARE", "salmon")}
        lbl_tier = tk.Label(
            row_frame,
            text=f"[{rarity_tier}]",
            font=("Courier", 8, "bold"),
            fg=tier_colors.get(rarity_tier, muted_color),
            bg=card_bg,
            width=10,
            anchor="w",
        )
        lbl_tier.pack(side="left", padx=(0, 10))

        # Input entry
        ent_quote = tk.Entry(
            row_frame,
            bg=entry_bg,
            fg=fg_color,
            insertbackground=fg_color,
            font=("Helvetica", 10),
            bd=1,
            relief="flat",
        )
        ent_quote.insert(0, current_quote)
        ent_quote.pack(side="left", fill="x", expand=True, padx=(0, 10))
        entries[emoji] = ent_quote

        # Revert button for this specific animal
        def make_revert_cmd(em=emoji, entry=ent_quote, orig=default_quote):
            return lambda: (entry.delete(0, tk.END), entry.insert(0, orig))

        btn_revert = tk.Button(
            row_frame,
            text="Reset",
            command=make_revert_cmd(),
            bg=entry_bg,
            fg=fg_color,
            relief="flat",
            font=("Helvetica", 8),
            padx=6,
        )
        btn_revert.pack(side="right")

    # Bottom Actions Bar
    actions_frame = ttk.Frame(root, padding=15)
    actions_frame.pack(fill="x", side="bottom")

    def on_save():
        updated_sayings = {em: ent.get().strip() for em, ent in entries.items()}
        save_sayings(updated_sayings)
        messagebox.showinfo("Saved!", f"Sayings saved to {LORE_JSON}.\nEggclock shows them from the next hatch.")

    def on_reset_all():
        if messagebox.askyesno("Reset All", "Are you sure you want to revert all sayings to default?"):
            for em, orig in DEFAULT_LORE.items():
                entries[em].delete(0, tk.END)
                entries[em].insert(0, orig)

    btn_reset_all = tk.Button(
        actions_frame,
        text="Reset All to Default",
        command=on_reset_all,
        bg=c("FLARE", "firebrick"),
        fg=c("PIT", "white"),
        font=("Helvetica", 10, "bold"),
        padx=12,
        pady=6,
        relief="flat",
    )
    btn_reset_all.pack(side="left")

    btn_save = tk.Button(
        actions_frame,
        text="Save Sayings ✨",
        command=on_save,
        bg=c("AURORA", "seagreen"),
        fg=c("PIT", "white"),
        font=("Helvetica", 10, "bold"),
        padx=18,
        pady=6,
        relief="flat",
    )
    btn_save.pack(side="right")

    root.mainloop()


# --- CLI TERMINAL FALLBACK ---
def run_cli():
    sayings = load_current_sayings()
    rarities = load_rarities()

    print("\n" + "=" * 55)
    print(" 🥚 EGGCLOCK SAYINGS WIZARD (Terminal Mode)")
    print("=" * 55)
    print("Customize the saying for each animal. Press Enter to keep current.")
    print("Type 'RESET' to revert to default.")

    updated = dict(sayings)
    for em, orig in DEFAULT_LORE.items():
        curr = sayings.get(em, orig)
        tier = rarities.get(em, "common").upper()
        print(f"\n[{tier}] {em} Current: \"{curr}\"")
        ans = input("New saying: ").strip()
        if ans == "RESET":
            updated[em] = orig
            print(f"Reverted to default: \"{orig}\"")
        elif ans != "":
            updated[em] = ans
            print(f"Set: \"{ans}\"")

    save_sayings(updated)
    print("\n" + "=" * 55)
    print(f"✨ Sayings saved to {LORE_JSON}!")
    print("=" * 55 + "\n")


def main():
    # If display is available, launch GUI; otherwise CLI
    if "DISPLAY" in os.environ or sys.platform in ("win32", "darwin"):
        try:
            run_gui()
            return
        except Exception:
            pass
    run_cli()


if __name__ == "__main__":
    main()
