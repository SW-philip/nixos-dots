-- What apps are, from apps.yaml: section > kind > role. Horizon's search uses it
-- to say "you typed mpv, here are the other video players" even with no mpv here.

local yaml = require("yaml")

local M = {}

local HERE = (debug.getinfo(1, "S").source:match("^@(.*)/[^/]+$")) or "."
M.PATH = HERE .. "/apps.yaml"

-- Pure: "󰖟 Floorp" as { icon = "󰖟", label = "Floorp" }; a bare name gets no icon.
function M.tile(text)
    local icon, rest = text:match("^([%z\1-\127\194-\244][\128-\191]*)%s+(.+)$")
    if not icon or #icon == 1 then return { label = text } end
    return { icon = icon, label = rest }
end

-- Pure: { sections = { { name, icon, logo, kinds = { { name, roles = { { name, ids } } } } } },
-- where = { id = { section, kind, role } },
-- half = { { id, icon, label }... }, pins = { id = { icon, label } },
-- variants = { parent = { ids } }, variant_of = { id = parent } } from the text.
-- _half and _apps are the dial's tiles, _variants the menus behind one; every
-- other top-level key is a section.
function M.build(text)
    local tree = yaml.parse(text)
    local out = { sections = {}, where = {}, half = {}, pins = {}, variants = {}, variant_of = {} }
    for _, parent in ipairs((tree._variants or {})._keys or {}) do
        out.variants[parent] = tree._variants[parent]
        for _, id in ipairs(tree._variants[parent]) do out.variant_of[id] = parent end
    end
    for _, id in ipairs((tree._half or {})._keys or {}) do
        local t = M.tile(tree._half[id])
        out.half[#out.half + 1] = { id = id, icon = t.icon, label = t.label }
    end
    for _, id in ipairs((tree._apps or {})._keys or {}) do out.pins[id] = M.tile(tree._apps[id]) end
    for _, sname in ipairs(tree._keys) do
      if sname:sub(1, 1) ~= "_" then
        local s = tree[sname]
        local section = { name = sname, icon = type(s.icon) == "string" and s.icon or nil,
            logo = type(s.logo) == "string" and s.logo or nil, kinds = {} }
        for _, kname in ipairs(s._keys) do
            local k = s[kname]
            if type(k) == "table" then
                local kind = { name = kname, roles = {} }
                for _, rname in ipairs(k._keys) do
                    local ids = k[rname]
                    if type(ids) == "table" then
                        kind.roles[#kind.roles + 1] = { name = rname, ids = ids }
                        for _, id in ipairs(ids) do
                            out.where[id] = out.where[id] or { section = sname, kind = kname, role = rname }
                        end
                    end
                end
                section.kinds[#section.kinds + 1] = kind
            end
        end
        out.sections[#out.sections + 1] = section
      end
    end
    return out
end

local cache
function M.load()
    if not cache then
        local f = io.open(M.PATH)
        if not f then return { sections = {}, where = {}, half = {}, pins = {}, variants = {}, variant_of = {} } end
        local text = f:read("a")
        f:close()
        cache = M.build(text)
    end
    return cache
end

-- Pure: which app in the file a typed name means, installed or not. An app goes by
-- its id, its last dotted part ("krita" for org.kde.krita) and each word of that
-- ("chrome" for google-chrome, "edge" for microsoft-edge). Equal first, then a prefix.
function M.known(cats, query)
    query = query:lower()
    if query == "" then return nil end
    local prefix
    for _, section in ipairs(cats.sections) do
        for _, kind in ipairs(section.kinds) do
            for _, role in ipairs(kind.roles) do
                for _, id in ipairs(role.ids) do
                    local short = (id:match("([^%.]+)$") or id):lower()
                    if id:lower() == query or short == query then return id end
                    for word in short:gmatch("[%w]+") do
                        if word == query then return id end
                        if not prefix and word:sub(1, #query) == query then prefix = id end
                    end
                end
            end
        end
    end
    return prefix
end

-- Pure: for an app id, the other installed apps near it, nearest first and no app
-- twice: { role = { ids }, kind = { ids }, section = { ids } }. `have` is a set of
-- installed ids; `habit` (optional) is launches by id, so the used ones come first.
function M.tiers(cats, id, have, habit)
    local at = cats.where[id]
    local tiers = { role = {}, kind = {}, section = {} }
    if not at then return tiers end
    habit = habit or {}
    local taken = { [id] = true }
    local function gather(into, match)
        local found = {}
        for _, section in ipairs(cats.sections) do
            for _, kind in ipairs(section.kinds) do
                for _, role in ipairs(kind.roles) do
                    if match(section.name, kind.name, role.name) then
                        for _, other in ipairs(role.ids) do
                            if have[other] and not taken[other] then
                                taken[other] = true
                                found[#found + 1] = other
                            end
                        end
                    end
                end
            end
        end
        table.sort(found, function(a, b) return (habit[a] or 0) > (habit[b] or 0) end)
        for _, other in ipairs(found) do into[#into + 1] = other end
    end
    gather(tiers.role, function(s, k, r) return s == at.section and k == at.kind and r == at.role end)
    gather(tiers.kind, function(s, k) return s == at.section and k == at.kind end)
    gather(tiers.section, function(s) return s == at.section end)
    return tiers
end

return M
