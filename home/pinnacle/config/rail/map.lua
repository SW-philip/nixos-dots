-- The weather map's layers: which are on, and how they stack. Pure, like rail/theme.lua.
-- The pictures are radar_layers.py's, by the same ids; "rain" is the radar's own frames.
local ui = require("ui")
local M = {}

M.BASES = { { "terrain", "Terrain" }, { "lights", "City lights" }, { "infrared", "Cloud tops" }, { "vapor", "Water vapor" } }
M.OVERLAYS = { { "rain", "Rain radar" }, { "alerts", "Weather alerts" }, { "sea", "Sea temperature" },
    { "planes", "Planes overhead" }, { "quakes", "Earthquakes" }, { "aurora", "Aurora" },
    { "iss", "Space station" }, { "bigfoot", "Bigfoot sightings" },
    { "silly", "Silly town names" } }
M.LIVE = { planes = true, iss = true } -- these move while you watch
-- what the popover's still map shows, whatever the big one is set to
M.STILL = { base = "terrain", on = { rain = true, alerts = true } }
-- bottom to top, over the base; place names are always on ("silly" swaps in for the real ones)
local STACK = { "sea", "alerts", "aurora", "rain", "labels", "bigfoot", "quakes", "planes", "iss" }

local function known(list, id)
    for _, e in ipairs(list) do if e[1] == id then return e end end
end

-- "lights rain planes" ↔ { base = "lights", on = { rain = true, planes = true } }
function M.parse(s)
    if type(s) ~= "string" then return { base = "terrain", on = { rain = true } } end
    local state = { base = "terrain", on = {} }
    for id in s:gmatch("%a+") do
        if known(M.BASES, id) then state.base = id
        elseif known(M.OVERLAYS, id) then state.on[id] = true end
    end
    return state
end

function M.serialize(state)
    local out = { state.base }
    for _, e in ipairs(M.OVERLAYS) do if state.on[e[1]] then out[#out + 1] = e[1] end end
    return table.concat(out, " ")
end

-- A pressed line: the state after it, or nil for an id it doesn't know.
function M.pick(state, id)
    local on = {}
    for k in pairs(state.on) do on[k] = true end
    if known(M.BASES, id) then return { base = id, on = on } end
    if not known(M.OVERLAYS, id) then return nil end
    on[id] = not on[id] or nil
    return { base = state.base, on = on }
end

-- The layers radar_layers.py has to keep up to date.
function M.needs(state)
    local out = { state.base, state.on.silly and "silly" or "labels" }
    for _, e in ipairs(M.OVERLAYS) do
        if e[1] ~= "rain" and e[1] ~= "silly" and state.on[e[1]] then out[#out + 1] = e[1] end
    end
    return out
end

function M.live(state)
    for id in pairs(state.on) do if M.LIVE[id] then return true end end
    return false
end

-- The frame to show (past the last: the latest) and its caption.
function M.at(frames, n)
    local i = math.max(1, math.min(tonumber(n) or #frames, #frames))
    local at = type(frames[i]) == "table" and frames[i].at
    return i, tostring(at or "") .. (i == #frames and "  ·  latest" or "")
end

-- A layer as last drawn: o.pics (this session's) before the feed's.
local function layer(b, o, id)
    local l = (o.pics or {})[id] or (type(b.layers) == "table" and b.layers[id])
    return type(l) == "table" and l or {}
end

-- The pictures to stack, bottom first. size: "small" (the popover's) or "big".
function M.paths(b, o, size)
    local out = { layer(b, o, o.state.base)[size] }
    for _, id in ipairs(STACK) do
        local path
        if id == "rain" then
            local f = o.state.on.rain and b.frames[M.at(b.frames, o.frame)] or {}
            path = size == "small" and f.path or f.big
        elseif id == "labels" then
            path = layer(b, o, o.state.on.silly and "silly" or "labels")[size]
        elseif o.state.on[id] then
            path = layer(b, o, id)[size]
        end
        out[#out + 1] = path
    end
    return out
end

-- Every frame's path at this size.
function M.frames(b, size)
    local out = {}
    for _, f in ipairs(b.frames) do out[#out + 1] = size == "small" and f.path or f.big end
    return out
end

-- Pictures over each other at native size, cropped about the centre to w × h.
-- The first child is blank: only a stack's upper layers are clipped (ui.veil).
-- under: drawn beneath the opaque base, never seen. The renderer loads a picture off-thread
-- and drops any it isn't drawing, so a frame swapped in cold shows up blank.
function M.stack(W, paths, w, h, under)
    local kids = { W.column({ width = W.length.Fixed(w), height = W.length.Fixed(h), children = {} }) }
    local function add(path)
        if ui.image_ok(path) then
            kids[#kids + 1] = W.Image({ handle = { path = path }, width = W.length.Fixed(w), height = W.length.Fixed(h),
                content_fit = W.image.content_fit.NONE })
        end
    end
    for _, path in ipairs(under or {}) do add(path) end
    for _, path in ipairs(paths) do add(path) end
    return W.stack({ children = kids })
end

-- The picker's lines (ui.options): one base, then any overlays, each with what it found.
function M.items(W, C, b, o)
    local function line(e, on)
        local note = on and e[1] ~= "rain" and layer(b, o, e[1]).note or nil
        if on and (o.failed or {})[e[1]] then note = "Couldn't fetch this just now" end
        if on and not note and (o.busy or {})[e[1]] then note = "Fetching…" end
        local kids = { ui.run(W, e[2], on and C.light or C.text, 13, on and W.font.weight.SEMIBOLD or W.font.weight.NORMAL) }
        if note and note ~= "" then kids[2] = ui.run(W, note, C.dim, 10, W.font.weight.NORMAL) end
        return { child = W.column({ spacing = 1, children = kids }), on = on, tall = kids[2] and 40 or nil,
            msg = { map = "pick", id = e[1] } }
    end
    local out = { { heading = "Map", tall = 24 } }
    for _, e in ipairs(M.BASES) do out[#out + 1] = line(e, o.state.base == e[1]) end
    out[#out + 1] = { heading = "On top", tall = 24 }
    for _, e in ipairs(M.OVERLAYS) do out[#out + 1] = line(e, o.state.on[e[1]] == true) end
    return out
end

return M
