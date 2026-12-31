"""Every page and row the window shows, as data. No GTK, so it is testable.

Each row says what it does, and `lasts` says how long a change holds: most of
this desktop is declared in a config file, so many changes are temporary.
"""
from __future__ import annotations

import os
from collections.abc import Callable
from dataclasses import dataclass, field, replace

from . import apps, health
from . import backend as b
from . import labwc

LOGOUT = "Until you log out"
KEPT = "Kept"
SWITCH = "Until the monitor layout changes"


@dataclass(frozen=True)
class Row:
    title: str
    help: str
    kind: str  # toggle | slider | choice | action | info | keys
    get: Callable | None = None
    set: Callable | None = None
    options: Callable | None = None
    button: str = "Open"
    confirm: str = ""  # action: label for the second, confirming press
    lasts: str = ""
    words: str = ""  # extra search words
    requires: tuple[str, ...] = ()
    when: Callable | None = None  # hide the row when this returns False
    redraw: str = ""  # saved at once, but shows only after this part of the desktop redraws


@dataclass(frozen=True)
class Group:
    title: str
    rows: list[Row] = field(default_factory=list)


@dataclass(frozen=True)
class Page:
    id: str
    title: str
    glyph: str
    intro: str
    groups: list[Group] = field(default_factory=list)


def keys(title: str, combo: str, help: str, words: str = "") -> Row:
    return Row(title, help, "keys", button=combo, words="shortcut key keyboard " + words)


def pref_row(key: str, title: str, help: str, options: list[tuple[str, str]], words: str = "",
             requires: tuple[str, ...] = (), when: Callable | None = None) -> Row:
    return Row(title, help, "choice", lambda: b.pref(key), lambda v: b.set_pref(key, v),
               lambda: options, lasts=KEPT, words=words, requires=requires, when=when)


def pref_toggle(key: str, title: str, help: str, words: str = "", when: Callable | None = None) -> Row:
    return Row(title, help, "toggle", lambda: b.pref_on(key), lambda on: b.set_pref_on(key, on),
               lasts=KEPT, words=words, when=when)


SPEEDS = [("-80", "Very slow"), ("-40", "Slow"), ("0", "Normal"), ("40", "Fast"), ("80", "Very fast")]


def minutes(*counts: int) -> list[tuple[str, str]]:
    return [(str(n * 60), f"{n} minute{'s' if n > 1 else ''}") for n in counts]


def volume_rows(kind: str, title: str, help: str) -> list[Row]:
    name = "speaker" if kind == "sink" else "microphone"
    return [
        Row(title, help, "slider", lambda: b.volume(kind)[0], lambda v: b.set_volume(kind, v),
            lasts=KEPT, words="loud quiet level sound"),
        Row(f"Mute {name}", f"Silences the {name} without losing the level above.", "toggle",
            lambda: b.volume(kind)[1], lambda on: b.set_mute(kind, on), lasts=KEPT),
    ]


def node_row(kind: str, title: str, help: str) -> Row:
    return Row(title, help, "choice", lambda: b.audio_nodes(kind)[1],
               lambda v: b.handler("audio", "set_default", v), lambda: b.audio_nodes(kind)[0],
               lasts="Until a device is plugged in or the display changes", words="device headphones hdmi")


START = Page("start", "Start here", "󰋗",
    "This desktop has no taskbar and no desktop icons. You open things with the keyboard or the "
    "launcher, and windows line up side by side in a strip that scrolls left and right. The Mod key "
    "is the Windows or Command key, beside Alt.", [
    Group("New here?", [
        Row("Welcome", "Meet this computer, choose how it looks and, if you like, try the basics.",
            "action", set=lambda: b.start("horizn-welcome"), button="Open", words="tour tutorial learn help",
            when=lambda: os.environ.get("XDG_CURRENT_DESKTOP") == "pinnacle"),
    ]),
    Group("The five things to know", [
        keys("Open an app", "Mod + Space", "Opens the launcher. Type part of a name and press Enter.", "launcher start program"),
        keys("Close a window", "Mod + Q", "Closes the window you're in. Most windows have no close button.", "quit exit"),
        keys("Move between windows", "Mod + ← →", "Windows sit in one long row. This scrolls along it.", "focus switch"),
        keys("See everything", "Mod + O", "Zooms out to show all open windows. Press it again to go back.", "overview lost find"),
        keys("Show every shortcut", "Mod + /", "A cheat sheet over the screen. Press Escape to close it.", "help hotkey"),
    ]),
    Group("Arranging windows", [
        keys("Resize", "Mod + R", "Steps the window through a few set widths."),
        keys("Fill the width", "Mod + M", "Stretches the window across the screen. Again to undo.", "maximize"),
        keys("Full screen", "Mod + F", "Hides everything else. Again to undo.", "fullscreen"),
        keys("Float", "Mod + Shift + F", "Lifts the window out of the row so you can drag it with Mod and the mouse."),
        keys("Change workspace", "Mod + 1 … 5", "Workspaces are separate rows of windows. Add Shift to bring the window along.", "desktop"),
    ]),
    Group("Handy", [
        keys("Files", "Mod + E", "Browse folders and drives.", "folder"),
        keys("Copied items", "Mod + V", "Pick something you copied earlier.", "clipboard paste"),
        keys("Notifications and quick controls", "Mod + B", "Opens the panel at the side.", "sidebar"),
        keys("Screenshot", "Print", "Drag to choose an area. It's copied and saved.", "capture"),
        keys("Lock the screen", "Mod + Escape", "Asks for the password to come back.", "lock"),
        Row("Show the cheat sheet now", "The same list Mod + / shows.", "action",
            set=lambda: b.run("niri", "msg", "action", "show-hotkey-overlay"), button="Show"),
    ]),
])

NETWORK = Page("network", "Network", "󰖩",
    "How this computer reaches the internet. If a cable is plugged in, it's used first and Wi-Fi "
    "switches itself off until you unplug it.", [
    Group("Connection", [
        Row("Status", "What this computer is connected to right now.", "info", b.network_summary),
        Row("Wi-Fi", "Turns the wireless radio on or off. Off also saves battery.", "toggle", b.wifi_on,
            lambda on: b.handler("network", "wifi_set", "on" if on else "off"), lasts=KEPT, words="wireless internet"),
        Row("Choose a network", "Lists networks in range. Pick one and enter its password; it's remembered next time, and can be forgotten here.",
            "action", set=lambda: b.start("quantum-wifimenu"), button="Choose…", words="wireless join connect forget remove saved"),
    ]),
    Group("Private connection", [
        Row("VPN", "Sends your traffic through another server, so sites and the local network can't see where you "
            "are or what you visit. It can slow things down.", "action",
            set=lambda: b.start("bash", os.path.expanduser("~/.config/waybar/scripts/vpn-toggle.sh")),
            button="Choose…", words="proton privacy tunnel", when=b.vpn_available),
    ]),
])

BLUETOOTH = Page("bluetooth", "Bluetooth", "󰂯",
    "Wireless headphones, keyboards, controllers and phones. A new device has to be paired once; "
    "after that it usually reconnects by itself.", [
    Group("Bluetooth", [
        Row("Bluetooth", "Turning it off disconnects everything, including a wireless keyboard or mouse.", "toggle",
            b.bluetooth_on, lambda on: b.handler("bluetooth", "bt_set", "on" if on else "off"),
            lasts="Until restart", words="wireless"),
        Row("Your devices", "Connect or disconnect something you've already paired.", "action",
            set=lambda: b.start("quantum-btmenu"), button="Open…", words="headphones"),
        Row("Pair a new device", "Put the device in pairing mode first (often a button held until a light blinks). "
            "The search lasts a minute.", "action",
            set=lambda: b.start("settings-bluetooth", "--do", "bt_pair"), button="Search…", words="add headphones controller"),
    ]),
])

SOUND = Page("sound", "Sound", "󰕾",
    "Where sound comes out, and which microphone is used.", [
    Group("Output", [
        node_row("sink", "Play sound through", "Pick the speakers, headphones or screen you want to hear."),
        *volume_rows("sink", "Volume", "How loud everything is."),
        Row("Stay on this output", "Normally sound follows the screen: the TV when it's on, speakers otherwise. "
            "Turn this on to stop that.", "toggle", b.output_pinned,
            lambda on: b.handler("audio", "pin" if on else "unpin"), lasts=LOGOUT, words="pin routing", requires=("desktop",)),
    ]),
    Group("Microphone", [
        node_row("source", "Record from", "The microphone calls and recordings use."),
        *volume_rows("source", "Microphone level", "How strongly your voice is picked up."),
    ]),
    Group("More", [
        Row("Mixer", "Set the volume of each app separately, or send one app to different speakers.", "action",
            set=lambda: b.start("pwvucontrol"), button="Open", words="pavucontrol pwvucontrol per app"),
        Row("Equalizer", "Changes the sound of everything you hear. Presets you save in the "
            "equalizer window show up here.", "choice", b.eq_preset, b.set_eq_preset, b.eq_presets,
            lasts=KEPT, words="eq easyeffects bass treble preset", requires=("desktop",), when=b.eq_running),
        Row("Equalizer window", "Make and edit presets: equalizer bands, bass boost, compressor and more.",
            "action", set=lambda: b.start("easyeffects"), button="Open", words="eq easyeffects",
            requires=("desktop",)),
    ]),
])


def _not_streaming() -> bool:
    return not b.streaming()


DISPLAY = Page("display", "Display", "󰍹",
    "Monitors, brightness and the size of things on screen.", [
    Group("Monitors", [
        Row("Someone is streaming this computer", "Monitor changes are off until the stream ends, because switching "
            "one off would freeze the picture on the other end.", "info", lambda: "Paused",
            when=b.streaming, requires=("desktop",)),
        Row("The stream is over, but this is still paused", "Use only if nobody is streaming. It clears a marker left "
            "behind when a stream ends badly.", "action", set=lambda: b.handler("display", "clear_stream_flag"),
            button="Clear", confirm="Really clear?", when=b.streaming, requires=("desktop",)),
        Row("Which monitors", "Use both screens, or only the right-hand one.", "choice", b.layout,
            lambda v: b.handler("display", "profile", v),
            lambda: [("desktop-dual", "Both monitors"), ("desktop-single-dp2", "Right monitor only")],
            lasts="Until monitors are plugged or unplugged", words="dual screen", when=_not_streaming, requires=("desktop",)),
        Row("Couch mode", "Uses the right monitor alone with everything enlarged, for playing on the TV over Moonlight.",
            "toggle", b.moonlight_on, lambda on: b.handler("display", "moonlight"),
            lasts=SWITCH, words="moonlight stream tv", requires=("desktop",)),
    ]),
    Group("Comfort", [
        Row("Size of everything", "Makes text and buttons bigger or smaller on the screen this window is on.", "choice",
            b.scale, b.set_scale, lambda: [(s, f"{float(s):.0%}") for s in b.SCALES],
            lasts=SWITCH, words="scale zoom text bigger", when=_not_streaming),
        Row("Brightness", "How bright the screen is. Lower saves battery.", "slider", b.brightness, b.set_brightness,
            lasts=KEPT, words="dim light", requires=("backlight",)),
        Row("Turn with the tablet", "Rotates the picture when you turn the device. Off keeps it as it is now.", "toggle",
            lambda: b.unit_active("niri-rotation.service"), lambda on: b.handler("display", "rotation"),
            lasts=LOGOUT, words="rotate orientation", requires=("touch",)),
        Row("Warm reading light", "Makes the screen warmer and slightly dimmer while the book reader is in front.", "toggle",
            lambda: b.unit_active("reader-warmth.service"), lambda on: b.handler("display", "warmth"),
            lasts=LOGOUT, words="night blue light koreader", requires=("touch",)),
    ]),
])

INPUT = Page("input", "Keyboard and pointer", "󰌌",
    "How typing, the mouse and the touchpad feel. Changes happen right away.", [
    Group("Typing", [
        pref_row("key-delay", "Wait before a held key repeats", "How long to hold a key before it starts repeating. "
                 "Choose longer if letters double by accident.",
                 [("200", "Very short"), ("250", "Short"), ("400", "Medium"), ("600", "Long"), ("1000", "Very long")],
                 "repeat delay hold accessibility"),
        pref_row("key-rate", "Repeat speed", "How fast a held key repeats, such as when holding Backspace.",
                 [("10", "Very slow"), ("20", "Slow"), ("30", "Medium"), ("40", "Fast"), ("60", "Very fast")],
                 "repeat rate keys"),
    ]),
    Group("Pointer", [
        pref_row("pointer-speed", "Pointer speed", "How far the pointer travels when you move a mouse or slide a finger "
                 "on a touchpad, including one borrowed through NiriBridge.", SPEEDS,
                 "sensitivity acceleration cursor mouse touchpad niribridge"),
    ]),
    Group("Mouse", [
        pref_toggle("mouse-natural", "Reverse the wheel", "Rolling the wheel down moves the page down instead of up, "
                    "like dragging the page itself on a phone.", "natural scroll direction invert"),
        pref_toggle("mouse-left", "Left-handed", "Swaps the left and right mouse buttons. To undo it, click this "
                    "switch with the other button.", "swap buttons"),
    ]),
    Group("Touchpad", [
        pref_toggle("pad-tap", "Tap to click", "A light tap counts as a click. Off means pressing the pad down.",
                    "click", b.touchpad_connected),
        pref_toggle("pad-natural", "Scroll like a phone", "The page follows your fingers. Off scrolls the other way.",
                    "natural scroll direction invert", b.touchpad_connected),
        pref_toggle("pad-typing", "Ignore it while typing", "Stops a resting palm from moving the pointer as you type.",
                    "palm rejection", b.touchpad_connected),
        Row("No touchpad connected", "Its options appear here when there is one.", "info", lambda: "",
            when=lambda: not b.touchpad_connected()),
    ]),
    Group("Start over", [
        Row("Put it all back", "Returns everything on this page to how it came.", "action",
            set=b.reset_input, button="Reset", confirm="Really reset?", words="default undo"),
    ]),
])

LOOK = Page("look", "Appearance", "󰏘",
    "A theme recolors everything at once: windows, bars, terminal, browser and wallpaper.", [
    Group("Theme", [
        Row("Theme", "Changing it takes a few seconds and the bars blink while they reload.", "choice",
            b.theme, lambda v: b.run("drmis", "set", v, timeout=90), b.themes, lasts=KEPT, words="color colour wallpaper"),
        Row("Light or dark", "Switches to this theme's partner, if it has one.", "action",
            set=lambda: b.run("drmis", "mode", "toggle", timeout=90), button="Switch", lasts=KEPT, words="night day mode",
            requires=("fullthemes",)),
    ]),
    Group("Personality", [
        Row("Sarcastic comments", "The one-liners in tooltips, the side panel and the lock screen. Off leaves only the facts.",
            "toggle", b.snark_on, lambda on: b.run("snark", "on" if on else "off"), lasts=KEPT, words="snark jokes",
            redraw="bar"),
    ]),
])

NOTIFY = Page("notify", "Notifications", "󰂚",
    "Messages that pop up in the corner. Mod + B shows the ones you missed.", [
    Group("Interruptions", [
        Row("Do not disturb", "Nothing pops up, but everything is still collected for later. Urgent warnings, such as a "
            "nearly empty battery, still appear.", "toggle", b.dnd_on, b.set_dnd, lasts=LOGOUT, words="quiet silence dnd"),
        Row("Notification panel", "Everything received, newest first.", "action",
            set=lambda: b.run("swaync-client", "-op"), button="Open"),
    ]),
    Group("Pop-ups", [
        pref_row("popup", "How long they stay", "Minor ones leave a little sooner. Urgent ones stay until you close them.",
                 [(str(n), f"{n} seconds") for n in (3, 5, 8, 12, 20)], "timeout duration time seconds"),
        Row("Sound", "Plays a short chime when something arrives. Battery, USB and monitor alerts have their own "
            "sounds and aren't affected.", "toggle", b.sound_on, b.set_sound, lasts=KEPT, words="chime noise silent quiet"),
        pref_row("history", "How many to remember", "The panel drops the oldest ones past this number. "
                 "Logging out empties it.", [(str(n), str(n)) for n in (50, 100, 200, 500)], "history list keep"),
    ]),
    Group("Quiet certain apps", [
        Row("Quiet an app", "Its messages stop popping up and chiming, but still collect in the panel. Urgent ones "
            "still appear. Lists apps that have sent something recently.", "choice", lambda: "",
            lambda v: b.run("desktop-prefs", "mute", v), b.seen_apps, lasts=KEPT, words="mute block silence hide app"),
        Row("Hear from an app again", "Lets a quieted app pop up and chime as before.", "choice", lambda: "",
            lambda v: b.run("desktop-prefs", "unmute", v), b.muted_apps, lasts=KEPT, words="unmute allow app",
            when=lambda: bool(b.muted_apps())),
    ]),
])

PRIVACY = Page("privacy", "Privacy", "󰌾",
    "For when other people are about to use this computer.", [
    Group("Clean up", [
        Row("Forget copied items", "Empties the Mod + V list and the clipboard. This can't be undone.", "action",
            set=b.clear_clipboard, button="Forget", confirm="Really forget?", words="clipboard clear history"),
        Row("Lock the screen", "Keeps everything running and asks for the password.", "action",
            set=lambda: b.start(os.environ.get("SETTINGS_LOCK", "hyprlock")), button="Lock"),
    ]),
])

POWER = Page("power", "Power", "󰐥",
    "Speed, battery life, and turning things off. The screen locks by itself when you walk away.", [
    Group("Speed", [
        Row("Power mode", "Power saver is cooler and quieter. Performance is faster, hotter and louder. "
            "Balanced suits nearly everything.", "choice", b.profile, b.set_profile, b.profiles,
            lasts="Until restart, or until plugged in or unplugged", words="battery fast fan"),
    ]),
    Group("When you walk away", [
        Row("Automatic dimming and locking is off", "Something switched it off, so the screen won't lock by itself, "
            "even when the computer sleeps. Turn it back on here.", "action",
            set=lambda: b.run("systemctl", "--user", "start", "hypridle.service"), button="Turn on",
            words="lock idle", when=lambda: not b.idle_running()),
        Row("Stay awake", "Stops the screen dimming, locking or turning off while you read or present. Anyone nearby can "
            "use the computer while this is on. It still locks if the computer sleeps.", "toggle",
            b.stay_awake_on, b.set_stay_awake, lasts=LOGOUT, words="caffeine idle inhibit presentation dim",
            requires=("idlelock",)),
        Row("Stay awake", "Stops the screen dimming or turning off while you read or present.", "toggle",
            b.stay_awake_on, b.set_stay_awake, lasts=LOGOUT, words="caffeine idle inhibit presentation dim",
            requires=("noidlelock",)),
        pref_row("dim", "Dim the screen after", "A warning that the screen is about to lock. It always dims a little "
                 "before locking, even if this is set longer. Skipped while sqlch plays audio.", minutes(1, 2, 4, 8, 15), "idle brightness"),
        pref_row("lock", "Lock after", "Asks for the password once nobody has touched anything for this long. Waits while a sqlch video plays. "
                 "Shorter is safer.", minutes(1, 2, 5, 8, 10, 15, 30), "idle password security", ("idlelock",)),
        pref_row("off", "Turn the screen off after", "Saves battery. Any key or touch wakes it. Skipped while sqlch plays audio.",
                 minutes(5, 10, 15, 30, 60), "idle blank sleep monitor", ("idleoff",)),
    ]),
    Group("Leave", [
        Row("Lock, log out, restart or shut down", "Opens a small menu. Restart and shut down ask twice.", "action",
            set=lambda: b.start("lix-logout-toggle"), button="Open", words="reboot poweroff turn off session"),
    ]),
])

def app_row(kind: str, title: str, help: str, words: str = "") -> Row:
    return Row(title, help, "choice", lambda: apps.current(kind), lambda v: apps.choose(kind, v),
               lambda: apps.options(kind), lasts=KEPT, words="default app program open with " + words)


APPS = Page("apps", "Default apps", "󰀻",
    "Which app opens when you open a link or a file. Only installed apps that can open it are listed.", [
    Group("Opens with", [
        app_row("web", "Web links", "Opens links from mail, chat and other apps. A browser may ask to be the default "
                "again by itself.", "browser internet firefox"),
        app_row("files", "Folders", "Opens folders from other apps. Mod + E always opens Nemo.", "file manager"),
        app_row("video", "Videos", "Opens video files you double-click.", "movie player"),
        app_row("music", "Music", "Opens music files you double-click.", "audio song player"),
        app_row("photos", "Pictures", "Opens photos and screenshots.", "image photo viewer"),
        app_row("pdf", "PDF documents", "Opens PDFs, such as forms and manuals.", "document reader"),
        app_row("text", "Text files", "Opens plain notes and text files.", "editor"),
    ]),
])

CLOCK = Page("clock", "Date and region", "󰥔",
    "How times are shown, and where this computer thinks it is.", [
    Group("Clock", [
        Row("24-hour clock", "Shows 18:30 instead of 6:30 PM on the bar, lock and sign-in screens, side panel and "
            "notifications. Weather times don't change.", "toggle", b.clock_24h, b.set_clock_24h, lasts=KEPT,
            words="time format military am pm"),
        Row("Clock face", "How the clock on the bar looks.",
            "choice", b.clock_face, b.set_clock_face,
            lambda: [("glance", "Digits"), ("hands", "Hands"), ("rings", "Rings"), ("binary", "Binary")],
            lasts=KEPT, words="analog tooltip binary rings hands always on display glance aod"),
        Row("Clock accuracy", "The time is corrected over the internet by itself.", "info", b.clock_synced),
    ]),
    Group("Place", [
        Row("Time zone", "Written into this computer's configuration, so it can't be changed here. When you travel, "
            "times stay on this zone.", "info", b.time_zone, words="travel timezone"),
        Row("Language", "Also set in the configuration.", "info", b.language, words="locale region"),
    ]),
])

HEALTH = Page("health", "Storage and health", "󰋊",
    "Is this computer okay? Nothing on this page changes anything.", [
    Group("Storage", [
        Row("This computer's drive", "Holds the system, apps and your files. Trouble starts when it's nearly full.",
            "info", lambda: health.space(health.Path.home()), words="disk space full"),
        Row("Media drive", "Holds videos, music and other shared files.", "info",
            lambda: health.space(health.MEDIA), words="disk space full srv", when=health.has_media),
    ]),
    Group("Condition", [
        Row("Background services", "Parts of the system that run out of sight. One with an error may explain "
            "something not working.", "info", health.failed_services, words="errors failed systemd"),
        Row("Restart needed", "An update is waiting. Restart when it suits you to finish it.", "info", lambda: "Yes",
            words="reboot kernel", when=health.restart_needed),
        Row("Last updated", "When the system was last rebuilt or changed.", "info", health.updated, words="version upgrade"),
        Row("On for", "Time since the last restart.", "info", health.running_since, words="uptime"),
        Row("Battery wear", "How much charge it can still hold. All batteries shrink with age.", "info",
            health.battery_health, words="capacity", when=lambda: health.battery_dir() is not None),
    ]),
    Group("Overnight", [
        Row("Last overnight check", "Each night this computer updates, checks and backs up the house's computers. "
            "Late means it missed a night.", "info", health.overnight, words="goodnight", when=health.has_report),
        Row("Backups", "Whether copies of your files were fresh at that check.", "info", health.backups,
            words="backup snapshot", when=health.has_report),
        Row("Overnight checks", "These run on the desktop computer. Look there for backup results.", "info",
            lambda: "", words="backup goodnight", when=lambda: not health.has_report()),
    ]),
])

ABOUT = Page("about", "About", "󰋼",
    "This is NixOS: the whole system is described in one set of files and rebuilt from them. That's why "
    "some changes here don't last, and why software is added by editing those files rather than "
    "through an app store. If an update breaks something, pick an older entry in the startup menu and "
    "the previous system comes back.", [
    Group("How long changes last", [
        Row("Kept", "Remembered after a restart.", "info", lambda: ""),
        Row("Until you log out", "Goes back to the built-in setting next time you sign in.", "info", lambda: ""),
    ]),
])

PAGES = [START, NETWORK, BLUETOOTH, SOUND, DISPLAY, INPUT, LOOK, NOTIFY, APPS, CLOCK, PRIVACY, POWER, HEALTH, ABOUT]


# labwc: a short set of pages for someone who only wants the basics (home/labwc)

def easy_row(key: str, title: str, help: str, names: tuple[str, ...], words: str = "",
             when: Callable | None = None) -> Row:
    return Row(title, help, "choice", lambda: labwc.get(key), lambda v: b.run("labwc-prefs", "set", key, v),
               lambda: list(zip(labwc.KEYS[key][1], names, strict=True)), lasts=KEPT, words=words, when=when)


def easy_toggle(key: str, title: str, help: str, words: str = "", when: Callable | None = None) -> Row:
    return Row(title, help, "toggle", lambda: labwc.get(key) == "1",
               lambda on: b.run("labwc-prefs", "set", key, "1" if on else "0"), lasts=KEPT, words=words, when=when)


def picked(page: Page, *titles: str) -> list[Row]:
    return [r for g in page.groups for r in g.rows if r.title in titles]


EASY = Page("easy", "Accessibility", "󰖤",
    "Make the screen easier to see and follow. Changes happen right away, and stay after a restart.", [
    Group("Bigger", [
        easy_row("scale", "Size of everything", "Makes text, buttons and pictures all bigger. Less fits on the screen at once.",
                 ("Normal", "Large", "Largest"), "scale zoom bigger display screen resolution accessibility"),
        easy_row("text", "Text size", "Makes only the words bigger. An app that's already open may need closing and opening again.",
                 ("Normal", "Large", "Larger", "Largest"), "font letters read bigger accessibility"),
        easy_row("cursor", "Pointer size", "Makes the mouse arrow bigger. An app that's already open may need closing and opening again.",
                 ("Normal", "Large", "Larger", "Largest"), "cursor mouse arrow accessibility"),
        keys("Magnifying glass", "Windows + =", "Enlarges the part of the screen around the pointer. Press it again for more, "
             "and Windows + - for less, until it goes away.", "magnifier zoom lens accessibility"),
    ]),
    Group("Easier on the eyes", [
        Row("Brightness", "How bright the screen is. Lower saves battery.", "slider", b.brightness, b.set_brightness,
            lasts=KEPT, words="dim light", requires=("backlight",)),
        easy_row("depth", "Color depth", "Makes colors stronger and darks darker. Choose less if dark pictures are hard to make out.",
                 ("Normal", "Deep", "Deeper", "Deepest"), "contrast washed out pale saturation gamma vivid screen"),
        easy_toggle("motion", "Moving effects", "Lets menus and pages slide and fade. Turn it off if movement bothers you.",
                    "animation reduce motion accessibility"),
    ]),
    Group("Start over", [
        Row("Put it all back", "Returns this page, the keyboard and pointer page and the bar to how they came. Brightness stays.",
            "action", set=lambda: b.run("labwc-prefs", "reset"), button="Reset", confirm="Really reset?", words="default undo"),
    ]),
])

EASY_BAR = Group("Bar", [
    easy_row("bar", "Where the bar goes", "Moves the bar with the apps button, clock and open windows to another edge of the screen.",
             ("Left", "Right", "Top", "Bottom"), "taskbar panel dock start menu position edge side move"),
])

EASY_INPUT = Page("input", "Keyboard and pointer", "󰌌",
    "How typing, the mouse and the touchpad feel. Changes happen right away, and stay after a restart.", [
    Group("Typing", [
        easy_row("key-delay", "Wait before a held key repeats", "Choose longer if letters double by accident.",
                 ("Short", "Normal", "Long", "Very long"), "repeat delay hold accessibility"),
        easy_row("key-rate", "Repeat speed", "How fast a held key repeats, such as when holding Backspace.",
                 ("Slow", "Normal", "Fast"), "repeat rate keys"),
    ]),
    Group("Pointer", [
        easy_row("pointer-speed", "Pointer speed", "How far the arrow travels when you move your hand.",
                 tuple(name for _, name in SPEEDS), "sensitivity cursor mouse touchpad"),
        easy_row("double-click", "Time for a double-click", "Choose longer if double-clicks often count as two single ones.",
                 ("Short", "Normal", "Long", "Very long"), "double click speed accessibility"),
        easy_toggle("left-handed", "Left-handed", "Swaps the left and right buttons. To undo it, click this switch with "
                    "the other button.", "swap buttons mouse"),
    ]),
    Group("Touchpad", [
        easy_toggle("pad-tap", "Tap to click", "A light tap counts as a click. Off means pressing the button.",
                    "click", b.touchpad_connected),
        easy_toggle("pad-natural", "Scroll like a phone", "The page follows your fingers. Off scrolls the other way.",
                    "natural scroll direction", b.touchpad_connected),
    ]),
])

# Its idle steps don't look at sqlch, so the notes about that are left off.
EASY_POWER = Page("power", "Power", "󰐥",
    "Battery life, and what happens when you walk away.", [
    Group("Speed", picked(POWER, "Power mode")),
    Group("When you walk away", [replace(r, help=r.help.split(" Skipped while")[0].split(" Waits while")[0])
                                 for r in picked(POWER, "Stay awake", "Dim the screen after", "Lock after",
                                                 "Turn the screen off after")]),
    Group("Leave", picked(POWER, "Lock, log out, restart or shut down")),
])

FINGERPRINT = Page("fingerprint", "Fingerprint", "󰈷",
    "Use a finger in place of your password when you sign in or unlock the screen.", [
    Group("Your fingers", [
        Row("Set up a finger", "Add, try or remove a finger. It asks for your password first, and takes about a minute.",
            "action", set=lambda: b.start("fingerprint-setup"), button="Open", requires=("fingerprint",),
            words="finger print swipe reader scanner password login sign in unlock"),
    ]),
])


def unmarked(page: Page) -> Page:
    """Kept is the rule here, so only the exceptions say how long they last."""
    return replace(page, groups=[Group(g.title, [replace(r, lasts="" if r.lasts == KEPT else r.lasts) for r in g.rows])
                                 for g in page.groups])


# boone has no VPN (roles/common.nix, not base.nix)
EASY_NETWORK = replace(NETWORK, groups=[g for g in NETWORK.groups if g.title != "Private connection"])

LABWC_PAGES = [unmarked(p) for p in (EASY, EASY_INPUT, SOUND, EASY_NETWORK, BLUETOOTH,
               replace(LOOK, groups=[Group("Theme", picked(LOOK, "Theme")), EASY_BAR]), FINGERPRINT, EASY_POWER)]


def capabilities() -> set[str]:
    return set(os.environ.get("SETTINGS_CAPS", "").split())


def visible_pages(caps: set[str]) -> list[Page]:
    """Pages and groups with the rows this computer lacks removed."""
    out = []
    for p in LABWC_PAGES if "labwc" in caps else PAGES:
        groups = [Group(g.title, rows) for g in p.groups
                  if (rows := [r for r in g.rows if set(r.requires) <= caps])]
        if groups:
            out.append(Page(p.id, p.title, p.glyph, p.intro, groups))
    return out


def matches(page: Page, row: Row, query: str) -> bool:
    hay = f"{page.title} {row.title} {row.help} {row.words}".lower()
    return all(w in hay for w in query.lower().split())
