-- Horizon's type-to-find: every installed desktop entry, ranked by what has been
-- typed so far. There is no field; the disc just shows the matches, best first.

local apps = require("apps")
local account = require("account")

local M = {}

M.LIMIT = 12

-- Pure: a desktop entry's { name, generic, command } from its text, or nil for one
-- that isn't an app people launch (hidden, not an Application, no Exec).
function M.entry(text)
    local group, name, generic, keywords, kind, hidden
    for line in (text .. "\n"):gmatch("([^\n]*)\n") do
        local g = line:match("^%[(.+)%]%s*$")
        if g then group = g
        elseif group == "Desktop Entry" then
            name = name or line:match("^Name%s*=%s*(.-)%s*$")
            generic = generic or line:match("^GenericName%s*=%s*(.-)%s*$")
            keywords = keywords or line:match("^Keywords%s*=%s*(.-)%s*$")
            kind = kind or line:match("^Type%s*=%s*(%a+)")
            if line:match("^NoDisplay%s*=%s*true") or line:match("^Hidden%s*=%s*true") then hidden = true end
        end
    end
    local command = apps.parse(text)
    if hidden or (kind and kind ~= "Application") or not name or name == "" or not command then return nil end
    -- keywords ("browser;web;internet;") are more words to find it by
    local words = ((generic or "") .. " " .. (keywords or ""):gsub(";", " ")):gsub("^%s+", ""):gsub("%s+$", "")
    return { name = name, generic = words, command = command }
end

-- Pure: does `query` start a word of `text`? Mid-word only from four letters, so
-- "tor" is Tor Browser and not Rofi Theme Selector.
local function found(text, query)
    if text:find("%f[%w]" .. query:gsub("%p", "%%%0")) then return true end
    return #query >= 4 and text:find(query, 1, true) ~= nil
end

-- Pure: how well `query` (already lower case) fits an app; 0 is no match.
function M.score(query, app)
    local label, id, generic = app.label:lower(), app.id:lower(), (app.generic or ""):lower()
    local s = 0
    if label:sub(1, #query) == query then s = 100
    elseif label:find("%f[%w]" .. query:gsub("%p", "%%%0")) then s = 80
    elseif found(label, query) then s = 60
    elseif found(id, query) then s = 40
    elseif found(generic, query) then s = 20
    end
    if s > 0 and app.fav then s = s + 5 end
    return s
end

-- Pure: up to 25 points for how often an app is launched (log scale: 1 launch is
-- 3, 10 is 10, 100 is 20), enough to lift it past a weaker kind of match.
function M.habit(count)
    return math.min(25, math.floor(math.log(1 + (count or 0), 2) * 3))
end

-- Pure: the best LIMIT apps for `query`, best first. `counts` is launches by id.
-- Shorter names win a tie.
function M.rank(query, list, counts)
    query = query:lower()
    counts = counts or {}
    local out = {}
    if query == "" then return out end
    for _, a in ipairs(list) do
        local s = a.hidden and 0 or M.score(query, a)
        if s > 0 then out[#out + 1] = { app = a, score = s + M.habit(counts[a.id]) } end
    end
    table.sort(out, function(x, y)
        if x.score ~= y.score then return x.score > y.score end
        if #x.app.label ~= #y.app.label then return #x.app.label < #y.app.label end
        return x.app.label < y.app.label
    end)
    local top = {}
    for i = 1, math.min(#out, M.LIMIT) do top[i] = out[i].app end
    return top
end

-- Every launchable entry on this machine; Horizon's own apps first, so their
-- names, icons and favourite bonus win over the desktop file's.
function M.scan(favourites, variants)
    local entries, order = {}, {}
    for _, d in ipairs(apps.dirs()) do
        local ls = io.popen("ls -1 '" .. d:gsub("'", "'\\''") .. "'/applications/*.desktop 2>/dev/null")
        if ls then
            for path in ls:lines() do
                local id = path:match("([^/]+)%.desktop$")
                if id and entries[id] == nil and not account.allows(id) then entries[id] = false end
                if id and entries[id] == nil then
                    local f = io.open(path)
                    entries[id] = (f and M.entry(f:read("a"))) or false
                    if f then f:close() end
                    order[#order + 1] = id
                end
            end
            ls:close()
        end
    end
    local list, byid = {}, {}
    for _, a in ipairs(favourites) do
        local have = byid[a.id]
        local e = entries[a.id]
        local function words(extra)
            return table.concat({ e and e.generic or "", extra or "" }, " "):gsub("^%s+", ""):gsub("%s+$", "")
        end
        if not have then
            have = { id = a.id, label = a.label, icon = a.icon, command = a.command, fav = true, generic = words() }
            byid[a.id] = have
            list[#list + 1] = have
        elseif a.label ~= have.label then
            -- the half sun's "Games" for Pegasus: findable by it, never shown as it
            have.generic = (have.generic .. " " .. a.label):gsub("^%s+", "")
        end
    end
    for _, id in ipairs(order) do
        local e = entries[id]
        if e and not byid[id] then
            list[#list + 1] = { id = id, label = e.name, generic = e.generic, command = e.command,
                icon = e.name:sub(1, 1):upper() }
        end
    end
    -- a variant is reached through its parent: hidden from the results, its name a
    -- search word for the parent
    for parent, ids in pairs(variants or {}) do
        local owner
        for _, a in ipairs(list) do if a.id == parent then owner = a end end
        for _, vid in ipairs(ids) do
            for _, a in ipairs(list) do
                if a.id == vid then
                    a.hidden = true
                    if owner then owner.generic = ((owner.generic or "") .. " " .. a.label):gsub("^%s+", "") end
                end
            end
        end
    end
    return list
end

local cache, built
-- cached; rebuilt after five minutes so a fresh install turns up without a reload
function M.index(favourites, variants)
    if not cache or os.time() - built > 300 then
        cache, built = M.scan(favourites, variants), os.time()
    end
    return cache
end

return M
