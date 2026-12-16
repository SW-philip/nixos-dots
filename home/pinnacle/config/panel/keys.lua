-- Cheat sheet from Input.bind_infos(): grouped, deduplicated, key chips.
local M = {}

M.ORDER = { "Apps", "Window", "Focus", "Layout", "Tag", "Monitor", "Screenshot", "Theme", "Session", "Mouse", "Touch" }
local MOD_ORDER = { "super", "ctrl", "alt", "shift" }
local MOD_NAME = { super = "Mod", ctrl = "Ctrl", alt = "Alt", shift = "Shift" }
local KEY_NAME = {
    Return = "Enter", space = "Space", Escape = "Esc", minus = "-", equal = "=", slash = "/",
    comma = ",", period = ".", Left = "←", Right = "→", Up = "↑", Down = "↓",
    XF86Tools = "Custom key", XF86HomePage = "Browser key",
}
local SWIPE = { left = "←", right = "→", up = "↑", down = "↓" }
local BUTTON = { btn_left = "Left drag", btn_right = "Right drag", btn_middle = "Middle click" }

function M.mods(mods)
    local set, out = {}, {}
    for _, m in ipairs(mods or {}) do set[m] = true end
    for _, m in ipairs(MOD_ORDER) do if set[m] then out[#out + 1] = MOD_NAME[m] end end
    return out
end

function M.key(name)
    if not name or name == "" then return "?" end
    if KEY_NAME[name] then return KEY_NAME[name] end
    if #name == 1 then return name:upper() end
    return name
end

function M.chip(info)
    local parts, kind = M.mods(info.mods), info.kind or {}
    if kind.key then
        parts[#parts + 1] = M.key(kind.key.xkb_name)
    elseif kind.mouse then
        parts[#parts + 1] = BUTTON[kind.mouse.button] or tostring(kind.mouse.button)
    elseif kind.swipe then
        parts[#parts + 1] = kind.swipe.fingers .. " fingers " .. (SWIPE[kind.swipe.direction] or "?")
    elseif kind.pinch then
        parts[#parts + 1] = kind.pinch.fingers .. " fingers pinch " .. kind.pinch.direction
    elseif kind.hold then
        parts[#parts + 1] = kind.hold.fingers .. " fingers hold"
    elseif kind.edge then
        parts[#parts + 1] = "From " .. kind.edge.edge .. " edge"
    else
        return nil
    end
    return table.concat(parts, " + ")
end

local function rank(name)
    for i, n in ipairs(M.ORDER) do if n == name then return i end end
    return #M.ORDER + 1
end

-- { { name, entries = { { desc, chips = { "Mod + H", ... } } } } }
function M.groups(infos)
    local groups, by = {}, {}
    for _, info in ipairs(infos or {}) do
        local desc, chip = info.description or "", M.chip(info)
        if desc ~= "" and chip then
            local gname = (info.group and info.group ~= "") and info.group or "Other"
            local g = by[gname]
            if not g then
                g = { name = gname, entries = {}, by = {} }
                by[gname] = g
                groups[#groups + 1] = g
            end
            -- "View tag 3" with key 3: one "View tag 1–9" row instead of nine
            local stem, n = desc:match("^(.-) (%d)$")
            local key = info.kind and info.kind.key and info.kind.key.xkb_name
            if key ~= n then stem = nil end
            local id = stem and (stem .. " #") or desc
            local e = g.by[id]
            if not e then
                e = { desc = desc, chips = {} }
                g.by[id] = e
                g.entries[#g.entries + 1] = e
            end
            if stem then
                e.stem, e.mods = stem, M.mods(info.mods)
                e.nums = e.nums or {}
                e.nums[#e.nums + 1] = tonumber(n)
            else
                local dup = false
                for _, c in ipairs(e.chips) do if c == chip then dup = true end end
                if not dup then e.chips[#e.chips + 1] = chip end
            end
        end
    end
    for _, g in ipairs(groups) do
        for _, e in ipairs(g.entries) do
            if e.nums then
                table.sort(e.nums)
                local lo, hi = e.nums[1], e.nums[#e.nums]
                local span = lo == hi and tostring(lo) or (lo .. "…" .. hi)
                e.desc = lo == hi and (e.stem .. " " .. lo) or (e.stem .. " " .. lo .. "–" .. hi)
                local m = e.mods
                m[#m + 1] = span
                e.chips = { table.concat(m, " + ") }
                e.nums, e.stem, e.mods = nil, nil, nil
            end
        end
        g.by = nil
    end
    table.sort(groups, function(a, b)
        local ra, rb = rank(a.name), rank(b.name)
        if ra ~= rb then return ra < rb end
        return a.name < b.name
    end)
    return groups
end

return M
