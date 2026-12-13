-- The five tags, niri's five named workspaces (home/niri/config.kdl.nix) in the
-- same order, so Mod+1-5 land on the same job under either compositor. The rail,
-- binds, layouts and window rules all read this list; a tag added here exists
-- everywhere.
--
-- Per tag:
--   name    what the rail chip and Mod+<name> show
--   label   niri's workspace name
--   layout  "scroll" | "dwindle" at login (Mod+R still switches it)
--   follow  opening one of its apps switches you to the tag; false sends it there quietly
--   float   its apps open floating, centred, at `size` (see rules.lua) instead of tiling
--   apps    Lua patterns on the app-id, tried as given and lowercased; first tag wins.
--           Floating utilities, games and emulators are in rules.lua and win over these.
return {
    {
        name = "1", label = "code", layout = "dwindle", follow = true,
        apps = {
            "^com%.mitchellh%.ghostty$",
            "^dev%.zed%.zed$",
        },
    },
    {
        name = "2", label = "browse", layout = "dwindle", follow = true,
        apps = {
            "^firefox$",
            "^floorp", -- and its per-site containers, floorp-<uuid>
            "^zen%-", -- zen-beta, not zenity dialogs
            "^thunderbird$",
            "^tor browser$", "^torbrowser$",
        },
    },
    {
        name = "3", label = "media", layout = "dwindle", follow = true,
        apps = {
            "^vlc$", "^org%.videolan%.vlc$",
            "^mpv$", -- sqlch's own player is sqlch-video, a float in rules.lua
            "^steam$", -- the library; Big Picture and games go fullscreen
            "qbittorrent",
            "digikam", "showfoto",
            "^projectm", "karmaviz",
        },
    },
    {
        name = "4", label = "scratch", layout = "scroll", follow = true,
        apps = {
            "^nwg%-look$",
            "kdenlive", "losslesscut",
            "easyeffects",
            "helio", "hydrogen", "vmpk", "qsynth", "qpwgraph",
            "openrgb", "nvidia%-settings",
            "czkawka", "krokiet",
            "virt%-manager", "remote%-viewer",
        },
    },
    {
        name = "5", label = "office", layout = "dwindle", follow = true,
        apps = {
            "^libreoffice", -- per module: libreoffice-writer, -calc, ...
            "^soffice",
        },
    },
}
