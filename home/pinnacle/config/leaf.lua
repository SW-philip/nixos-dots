-- The house leaf on every window: corners clipped by the compositor
-- (overlays/pinnacle/window-corners.patch) and a focus border that follows them.
local M = {}

local function r(tl, tr, br, bl) return { top_left = tl, top_right = tr, bottom_right = br, bottom_left = bl } end
-- Look → Corners (look.lua). leaf: niri's rofi layer-rule and the libadwaita dialogs.
M.SHAPES = {
    leaf = r(24, 6, 24, 6),
    flipped = r(6, 24, 6, 24),
    round = r(14, 14, 14, 14),
    square = r(0, 0, 0, 0),
}
M.radius = M.SHAPES.leaf
M.thickness = 4 -- Look → Border; 0 rounds the window and draws no border

local function grow(radius, by)
    return {
        top_left = radius.top_left + by,
        top_right = radius.top_right + by,
        bottom_right = radius.bottom_right + by,
        bottom_left = radius.bottom_left + by,
    }
end

-- Snowcap's focus border with the leaf instead of square corners. It sits
-- outside the window, so its outer edge is the leaf grown by its thickness and
-- its inner edge lands on the window's clipped arc.
local function view(self)
    local Widget = require("snowcap.widget")
    return Widget.container({
        width = Widget.length.Fill,
        height = Widget.length.Fill,
        padding = {
            left = self.thickness,
            right = self.thickness,
            top = self.thickness,
            bottom = self.thickness,
        },
        style = {
            background = { color = { red = 0, green = 0, blue = 0, alpha = 0 } },
            border = {
                color = self.focused and self.focused_color or self.unfocused_color,
                width = self.thickness,
                radius = grow(M.radius, self.thickness),
            },
        },
        child = Widget.input_region({
            width = Widget.length.Fill,
            height = Widget.length.Fill,
            add = false,
            child = Widget.row({ children = {} }),
        }),
    })
end

-- Rounds the window and gives it a leaf focus border in the given colours
-- (Snowcap's defaults for nil). On a server without the patch the window
-- can't be rounded, so the border stays square to match it.
function M.decorate(Snowcap, w, focused, unfocused)
    if M.thickness <= 0 then
        if w.set_corner_radius then w:set_corner_radius(M.radius) end
        return
    end
    local border = Snowcap.integration.focus_border(w)
    border.thickness = M.thickness
    if focused then border.focused_color = focused end
    if unfocused then border.unfocused_color = unfocused end
    if w.set_corner_radius then
        w:set_corner_radius(M.radius)
        border.view = view
    end
    border:decorate()
end

return M
