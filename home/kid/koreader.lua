-- KOReader for small hands, loaded by KOReader itself from ~/.config/koreader/patches.
-- Any swipe turns the page, however slow or crooked; a tap turns it too (left quarter goes
-- back). The only menu is a tap along the very top, which is also the way back to their books.
-- Runs at every start, so it holds whatever settings.reader.lua or a book's own file says.
local Input = require("device").input
local time = require("ui/time")

G_reader_settings:saveSetting("activate_menu", "tap")
G_reader_settings:saveSetting("show_bottom_menu", false)
-- Corner taps, multiswipes and pinches: page-flipping mode, jumps, font size.
local disabled = G_reader_settings:readSetting("plugins_disabled", {})
disabled.gestures = true
G_reader_settings:saveSetting("plugins_disabled", disabled)

local top = { x = 0, y = 0, w = 1, h = 1/12 }
G_defaults:saveSetting("DTAP_ZONE_MENU", top)
G_defaults:saveSetting("DTAP_ZONE_MENU_EXT", top)

-- Stock KOReader takes a finger resting half a second as a long-press (panel zoom, delete
-- file) and one down for 0.9 s as no swipe at all.
local detector = Input.gesture_detector
detector.ges_hold_interval = time.s(3600)
detector.ges_swipe_interval = time.s(3600)

-- A wobbly swipe is a "multiswipe" and a slanted one "northwest", neither of which turns a page.
local sideways = {
    northwest = "west", southwest = "west",
    northeast = "east", southeast = "east",
}
local feedEvent = detector.feedEvent
detector.feedEvent = function(self, tevs)
    local gestures = feedEvent(self, tevs)
    for _, g in ipairs(gestures) do
        if g.ges == "multiswipe" or g.ges == "two_finger_swipe" then g.ges = "swipe" end
        if g.ges == "swipe" then g.direction = sideways[g.direction] or g.direction end
    end
    return gestures
end

-- Up and down turn pages too.
for _, name in ipairs({ "readerpaging", "readerrolling" }) do
    local Reader = require("apps/reader/modules/" .. name)
    local onSwipe = Reader.onSwipe
    Reader.onSwipe = function(self, arg, ges)
        if ges.direction == "north" then ges.direction = "west"
        elseif ges.direction == "south" then ges.direction = "east" end
        return onSwipe(self, arg, ges)
    end
end

-- No settings panel along the bottom, and a tap on the page numbers is a page turn.
require("apps/reader/modules/readerconfig").initGesListener = function() end
require("apps/reader/modules/readerfooter").TapFooter = function() end

-- Comics one whole page at a time: the default is fit to width, where a "turn" only scrolls.
local ReaderView = require("apps/reader/modules/readerview")
local onReadSettings = ReaderView.onReadSettings
ReaderView.onReadSettings = function(self, config)
    config:delSetting("zoom_mode")
    config:saveSetting("kopt_zoom_mode_genus", 4) -- page
    config:saveSetting("kopt_zoom_mode_type", 2)  -- full
    config:saveSetting("kopt_page_scroll", 0)
    config:saveSetting("kopt_text_wrap", 0)
    self.document.configurable.page_scroll = 0
    self.document.configurable.text_wrap = 0
    return onReadSettings(self, config)
end
