-- An app's own logo for Horizon's bubbles: its desktop entry's Icon, looked up in
-- the GTK icon theme the way a panel would, made into a PNG once (Snowcap draws no
-- SVG). Only an apps/ icon counts: a generic one (folder-download, input-gaming)
-- says nothing about the app, so it keeps its glyph instead.

local M = {}

local THEMES = { "Papirus-Dark", "Papirus", "hicolor" }
local SIZES = { "scalable", "512x512", "256x256", "128x128", "96x96", "64x64", "48x48" }
local PX = 128 -- big enough for the tablet's 2.4 scale at the largest bubble
local MUTED = 35 -- % of its colour a section's icon keeps, so the apps' logos stand out

local function exists(path)
    local f = io.open(path)
    if f then f:close() end
    return f ~= nil
end

-- Pure: the Icon value of a desktop entry's main group.
function M.icon_name(text)
    local group
    for line in (text .. "\n"):gmatch("([^\n]*)\n") do
        local g = line:match("^%[(.+)%]%s*$")
        if g then group = g
        elseif group == "Desktop Entry" then
            local v = line:match("^Icon%s*=%s*(.-)%s*$")
            if v and v ~= "" then return v end
        end
    end
end

local function entry_icon(id)
    for _, d in ipairs(require("apps").dirs()) do
        local f = io.open(d .. "/applications/" .. id .. ".desktop")
        if f then
            local text = f:read("a")
            f:close()
            return M.icon_name(text)
        end
    end
end

local function lookup(name)
    if name:sub(1, 1) == "/" then return exists(name) and name or nil end
    local dirs = require("apps").dirs()
    for _, theme in ipairs(THEMES) do
        for _, d in ipairs(dirs) do
            for _, size in ipairs(SIZES) do
                for _, ext in ipairs({ "svg", "png" }) do
                    local p = string.format("%s/icons/%s/%s/apps/%s.%s", d, theme, size, name, ext)
                    if exists(p) then return p end
                end
            end
        end
    end
    for _, d in ipairs(dirs) do
        for _, ext in ipairs({ "svg", "png" }) do
            local p = string.format("%s/pixmaps/%s.%s", d, name, ext)
            if exists(p) then return p end
        end
    end
end

-- An app by its desktop id, or an icon by its own name ("icon:applications-games").
local sources = {} -- id -> file, or false
function M.source(id)
    if sources[id] == nil then
        local name = id:match("^icon:(.+)") or entry_icon(id)
        sources[id] = name and lookup(name) or false
    end
    return sources[id] or nil
end

-- Pure: a stable short name for a source path.
function M.key(s)
    local h = 5381
    for i = 1, #s do h = (h * 33 + s:byte(i)) & 0xffffffff end
    return string.format("%08x", h)
end

local function cache_dir()
    return (os.getenv("XDG_CACHE_HOME") or os.getenv("HOME") .. "/.cache") .. "/pinnacle-horizon/logos"
end

-- The PNG for an app's logo and, while it doesn't exist, the command that makes it.
-- nil when the app has no logo of its own.
function M.png(id)
    local src = M.source(id)
    if not src then return nil end
    local dir = cache_dir()
    local muted = id:find("^icon:") ~= nil
    local path = string.format("%s/%s-%d%s.png", dir, M.key(src), PX, muted and "-s" .. MUTED or "")
    if exists(path) then return path end
    local q = function(s) return "'" .. s:gsub("'", "'\\''") .. "'" end
    return path, string.format("mkdir -p %s && magick -background none -density 384 %s%s -resize %dx%d"
        .. " -gravity center -extent %dx%d -depth 8 png:%s.$$ && mv %s.$$ %s",
        q(dir), q(src), muted and " -modulate 100," .. MUTED or "", PX, PX, PX, PX, q(path), q(path), q(path))
end

local queued = {}
-- The logo if it's ready. Otherwise its render joins `pending` (once) and the
-- caller shows the glyph for now.
function M.get(id, pending)
    if not id then return nil end
    local path, render = M.png(id)
    if not render then return path end
    if pending and not queued[path] then
        queued[path] = true
        pending[#pending + 1] = render
    end
end

return M
