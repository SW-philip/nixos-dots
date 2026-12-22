-- Squeekboard shows itself on text-field focus only while its
-- screen-keyboard-enabled setting is true. Keep that to browsers, as
-- scripts/osk-focus-policy.py does under niri; elsewhere the three-finger tap
-- is the switch.

local M = {}

M.BROWSERS = {
    firefox = true, ["firefox-esr"] = true, librewolf = true, zen = true,
    floorp = true, ["chromium-browser"] = true, ["google-chrome"] = true,
    ["brave-browser"] = true,
    ["org.eggclock.MyEggs"] = true, -- Kid's egg editor: all it does is take typing
}

local DIR = (os.getenv("HOME") or "") .. "/.config/squeekboard-gtk/glib-2.0/settings"

function M.keyfile(browser)
    return "[org/gnome/desktop/a11y/applications]\nscreen-keyboard-enabled="
        .. tostring(browser) .. "\n"
end

-- `write(contents)` and `hide()` are called only when the answer changes.
function M.follower(write, hide)
    local was
    return function(app_id)
        local now = M.BROWSERS[app_id] == true
        if now == was then return end
        write(M.keyfile(now))
        if was and not now then hide() end
        was = now
    end
end

function M.setup()
    local dir = io.open(DIR)
    if not dir then return end -- no on-screen keyboard on this host
    dir:close()

    local Window = require("pinnacle.window")
    local Process = require("pinnacle.process")
    local follow = M.follower(function(contents)
        -- In place: squeekboard's keyfile monitor reacts to the close.
        local f = io.open(DIR .. "/keyfile", "w")
        if f then f:write(contents); f:close() end
    end, function() Process.spawn("toggle-osk", "hide") end)

    local focused = Window.get_focused()
    follow(focused and focused:app_id())
    Window.connect_signal({ focused = function(w) follow(w:app_id()) end })
end

return M
