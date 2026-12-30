-- Window rules, ported from niri's (home/niri/config.kdl.nix). Floating is an
-- allow-list: anything not named here tiles. A floating window opens centred
-- on the focused output, never at a cascaded offset.
local M = {}

-- { pattern on app-id, size {w, h} or false, tag? }; first match wins. Lua
-- patterns, anchored where niri's regex was. A size of 1 or less is a fraction
-- of the output's usable area (beside the rail, inside the gaps).
M.float = {
    { "^xdg%-desktop%-portal%-gtk$", false },
    { "^xdg%-desktop%-portal%-gnome$", false },
    { "^weather%-radar$", { 512, 512 } },
    { "^dev%.prepko%.drmis%-pick$", { 720, 560 } },
    { "^sqlch%-video$", { 960, 540 } },
    { "^com%.prepko%.uniremote$", { 368, 680 } }, -- GTK won't go narrower
    { "^dev%.prepko%.quivr$", { 1100, 620 } },
    { "^dev%.prepko%.auth%-agent$", false },
    { "^dev%.prepko%.keyring%-prompter$", false },
    { "^dev%.prepko%.settings$", { 960, 680 } },
    { "^dev%.prepko%.lix%-logout$", false },
    { "^dev%.prepko%.whats%-new$", false },
    { "^nemo$", { 1100, 700 } },
    -- quick controls: over whatever you were doing, not on a tag of their own
    { "^com%.saivert%.pwvucontrol$", { 820, 560 } },
    { "^blueman%-", { 720, 520 } },
}

-- App ids this account opens maximized (pinnacle.maximized in its home config).
M.maximized = {}
do
    local ok, account = pcall(require, "account")
    if ok and type(account.data.maximized) == "table" then M.maximized = account.data.maximized end
end

-- Games and emulators fill the output, no rail or gaps.
M.fullscreen = {
    "^Stardew Valley$",
    "^steam_app_%d+$",
    "^chrome%-play%.geforcenow%.com__mall_",
    "pegasus", -- matched lowercased
    "^com%.libretro%.RetroArch$",
    "^dolphin%-emu$",
    "^cemu$",
    "^app%.xemu%.xemu$",
    "^org%.azahar_emu%.Azahar$",
    "^dev%.eden_emu%.eden$",
    "^ppsspp$",
    "^ares$", -- matched lowercased
    "supertux", -- the kart's id is .supertuxkart-wrapped
}
M.fullscreen_titles = { "^Steam Big Picture Mode$" }

M.tags = require("tags")

-- sqlch-gui windows share one app-id, so the title is the only handle on a pane.
M.SNAP_GROUP = "sqlch"
function M.snap_group(title)
    if type(title) == "string" and title:find("^sqlch%-gui .") then return M.SNAP_GROUP end
end

-- Pure: the tag whose apps match, or nil.
function M.tag_for(app_id)
    local lower = app_id:lower()
    for _, t in ipairs(M.tags) do
        for _, p in ipairs(t.apps or {}) do
            if app_id:find(p) or lower:find(p) then return t end
        end
    end
end

-- Pure: what to do with a new window. Returns
-- { float = true, size = {w,h}? } | { fullscreen = true } | { maximized = true }
-- | { tag = "n", follow, float?, size? } | {}.
function M.match(app_id, title)
    app_id, title = app_id or "", title or ""
    local lower = app_id:lower()
    local group = M.snap_group(title)
    if group then return { float = true, snap = group } end
    for _, t in ipairs(M.fullscreen_titles) do
        if title:find(t) then return { fullscreen = true } end
    end
    for _, p in ipairs(M.fullscreen) do
        if app_id:find(p) or lower:find(p) then return { fullscreen = true } end
    end
    for _, id in ipairs(M.maximized) do
        if app_id == id then return { maximized = true } end
    end
    for _, f in ipairs(M.float) do
        if app_id:find(f[1]) then return { float = true, size = f[2] or nil, tag = f[3], follow = f[3] ~= nil } end
    end
    local t = M.tag_for(app_id)
    if t then
        return { tag = t.name, follow = t.follow ~= false, float = t.float or nil, size = t.float and t.size or nil }
    end
    return {}
end

-- Pure: the part of an output windows may use, beside a rail of width `rail`
-- on `side` ("left" | "right" | nil for none) and `gap` in from every edge.
function M.usable(loc, size, side, rail, gap)
    local x, w = loc.x, size.width
    if side == "left" then x = x + rail end
    if side then w = w - rail end
    return { x = x + gap, y = loc.y + gap, width = w - 2 * gap, height = size.height - 2 * gap }
end

-- Pure: a rule's size in pixels; 1 or less is a fraction of `area`.
function M.resolve(size, area)
    local function px(v, of) return v <= 1 and math.floor(v * of) or v end
    return px(size[1], area.width), px(size[2], area.height)
end

-- Pure: top-left that centres a w×h window in an output at loc with size.
function M.centre(loc, size, w, h)
    return math.floor(loc.x + (size.width - w) / 2), math.floor(loc.y + (size.height - h) / 2)
end

function M.apply(w)
    local Output = require("pinnacle.output")
    local Tag = require("pinnacle.tag")
    local r = M.match(w:app_id(), w:title())
    if r.fullscreen then
        w:set_fullscreen(true)
    elseif r.maximized then
        w:set_maximized(true)
    elseif r.float and not (require("tablet").on() and require("tablet").shares(w:app_id())) then
        w:set_floating(true)
        if r.snap then
            if w.set_snap_group then w:set_snap_group(r.snap) end
        else
            -- unsized: Pinnacle centres it on its parent, or on the output
            local out = r.size and Output.get_focused()
            local loc, size = out and out:loc(), out and out:logical_size()
            if loc and size then
                local area = M.usable(loc, size, require("monitors").side(out),
                    require("rail.theme").sizes.width, require("layouts").gaps)
                local ww, wh = M.resolve(r.size, area)
                local x, y = M.centre(area, area, ww, wh)
                w:set_geometry({ x = x, y = y, width = ww, height = wh })
            end
        end
    end
    -- tablet mode: an app opens where you are
    if r.tag and not r.fullscreen and not require("tablet").on() then
        local tag = Tag.get(r.tag)
        if tag then
            w:move_to_tag(tag)
            if r.follow then tag:switch_to() end
        end
    end
end

return M
