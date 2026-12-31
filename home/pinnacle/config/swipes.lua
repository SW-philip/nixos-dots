-- The Swipes page's settings: ~/.local/state/pinnacle-swipes.lua, gesture -> action id.
-- Unknown gestures and actions are dropped, so a hand edit can't wedge the config.
local M = {}

M.PATH = (os.getenv("HOME") or "") .. "/.local/state/pinnacle-swipes.lua"
M.GESTURES = {
    { id = "pad_up", label = "Swipe up", group = "pad" },
    { id = "pad_down", label = "Swipe down", group = "pad" },
    { id = "pad_left", label = "Swipe left", group = "pad" },
    { id = "pad_right", label = "Swipe right", group = "pad" },
    { id = "pinch_out", label = "Pinch out", group = "pinch" },
    { id = "pinch_in", label = "Pinch in", group = "pinch" },
    { id = "hold", label = "Four-finger hold", group = "pinch" },
    { id = "edge_top", label = "From the top", group = "edge" },
    { id = "edge_bottom", label = "From the bottom", group = "edge" },
    { id = "edge_left", label = "From the left", group = "edge" },
    { id = "edge_right", label = "From the right", group = "edge" },
}
M.ACTIONS = {
    { id = "launcher", label = "Launcher" },
    { id = "panel", label = "Control panel" },
    { id = "notifications", label = "Notifications" },
    { id = "prev_tag", label = "Previous tag" },
    { id = "next_tag", label = "Next tag" },
    { id = "go_right", label = "Next, or park" },
    { id = "go_left", label = "Previous, or pull out" },
    { id = "recall", label = "Recall a parked window" },
    { id = "lock", label = "Lock" },
    { id = "close", label = "Close window" },
    { id = "fullscreen", label = "Fullscreen" },
    { id = "mute", label = "Mute" },
    { id = "none", label = "Nothing" },
}
M.DEFAULTS = {
    pad_up = "next_tag", pad_down = "prev_tag", pad_left = "notifications", pad_right = "launcher",
    pinch_out = "launcher", pinch_in = "panel", hold = "lock",
    edge_top = "panel", edge_bottom = "launcher", edge_left = "go_left", edge_right = "go_right",
}
-- Files from before go_left and go_right hold every gesture, untouched ones too, so the
-- old edge defaults in one move to the new.
local VERSION = 2
local OLD_EDGES = { edge_left = "recall", edge_right = "notifications" }

local function known_action(id)
    for _, a in ipairs(M.ACTIONS) do if a.id == id then return true end end
    return false
end

function M.label(id)
    for _, a in ipairs(M.ACTIONS) do if a.id == id then return a.label end end
    return "?"
end

-- The action next to cur in ACTIONS, wrapping; an unknown cur counts as the first.
function M.next_action(cur, dir)
    local at = 1
    for i, a in ipairs(M.ACTIONS) do if a.id == cur then at = i end end
    return M.ACTIONS[(at - 1 + dir) % #M.ACTIONS + 1].id
end

function M.clean(t)
    local out = {}
    for _, g in ipairs(M.GESTURES) do
        local v = type(t) == "table" and t[g.id] or nil
        if v and not t.version and v == OLD_EDGES[g.id] then v = nil end
        out[g.id] = known_action(v) and v or M.DEFAULTS[g.id]
    end
    return out
end

function M.serialize(t)
    local lines = { "return {", "    version = " .. VERSION .. "," }
    for _, g in ipairs(M.GESTURES) do
        lines[#lines + 1] = string.format("    %s = %q,", g.id, t[g.id])
    end
    lines[#lines + 1] = "}"
    return table.concat(lines, "\n") .. "\n"
end

local current
function M.reset() current = nil end

function M.all()
    if not current then
        local ok, t = pcall(dofile, M.PATH)
        current = M.clean(ok and t or nil)
    end
    return current
end

function M.get(gesture) return M.all()[gesture] end

-- false for a gesture or action it doesn't know
function M.set(gesture, action)
    if M.DEFAULTS[gesture] == nil or not known_action(action) then return false end
    local t = M.all()
    t[gesture] = action
    local tmp = M.PATH .. ".tmp"
    local f = io.open(tmp, "w")
    if not f then return false end
    f:write(M.serialize(t))
    f:close()
    os.rename(tmp, M.PATH)
    return true
end

return M
