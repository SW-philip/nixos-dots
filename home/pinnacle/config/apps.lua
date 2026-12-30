-- Horizon's apps. The dial's tiles and what each app is live in apps.yaml; this resolves them
-- against what is installed: an app this machine doesn't have just isn't shown, and it launches
-- the way its desktop entry says (app-launch, a terminal, flags).
-- Pegasus stands in for every emulator; app parts and helpers stay out.

local M = {}

-- The dial's tiles come from apps.yaml (categories.lua): the four on the half
-- sun, and per section the pinned apps. The file's order only breaks ties: resolve
-- puts the most launched first (launches.lua).
local categories = require("categories")

local function lists()
    local cats = categories.load()
    local half, sections = {}, {}
    for _, h in ipairs(cats.half) do half[#half + 1] = { id = h.id, label = h.label, icon = h.icon or "?" } end
    for _, sec in ipairs(cats.sections) do
        local apps = {}
        for _, kind in ipairs(sec.kinds) do
            for _, role in ipairs(kind.roles) do
                for _, id in ipairs(role.ids) do
                    local pin = cats.pins[id]
                    if pin then apps[#apps + 1] = { id = id, label = pin.label, icon = pin.icon or "?" } end
                end
            end
        end
        if #apps > 0 then sections[#sections + 1] = { name = sec.name, icon = sec.icon or "?", logo = sec.logo, apps = apps } end
    end
    return half, sections
end

M.half, M.sections = lists()
M.HALF = 4

-- Pure: the launch command from a desktop entry's text, or nil. Only the
-- [Desktop Entry] group counts: actions have their own Exec lines.
function M.parse(text, terminal)
    local group, exec, term
    for line in (text .. "\n"):gmatch("([^\n]*)\n") do
        local g = line:match("^%[(.+)%]%s*$")
        if g then group = g
        elseif group == "Desktop Entry" then
            exec = exec or line:match("^Exec%s*=%s*(.-)%s*$")
            term = term or line:match("^Terminal%s*=%s*(%a+)")
        end
    end
    if not exec then return nil end
    -- field codes (files, URLs, icon, name) are for file managers; %% is a percent
    exec = exec:gsub("%%(.)", function(c) return c == "%" and "%" or "" end):gsub("%s+$", "")
    if term == "true" then
        if not require("account").can("terminal") then return nil end
        exec = (terminal or "ghostty") .. " -e " .. exec
    end
    return exec
end

function M.dirs()
    local home = os.getenv("HOME") or ""
    local list = { (os.getenv("XDG_DATA_HOME") or home .. "/.local/share") }
    for d in (os.getenv("XDG_DATA_DIRS") or ""):gmatch("[^:]+") do list[#list + 1] = d end
    -- in case the config process was started without the session's data dirs
    for _, d in ipairs({ "/etc/profiles/per-user/" .. (os.getenv("USER") or "") .. "/share",
        home .. "/.nix-profile/share", "/run/current-system/sw/share" }) do list[#list + 1] = d end
    return list
end

-- A desktop id's entry text on this machine, or nil.
local function entry(id)
    for _, d in ipairs(M.dirs()) do
        local f = io.open(d .. "/applications/" .. id .. ".desktop")
        if f then
            local text = f:read("a")
            f:close()
            return text
        end
    end
end

-- The command that opens a desktop id here, or nil.
function M.command(id)
    if not require("account").allows(id) then return nil end
    local text = entry(id)
    return text and M.parse(text)
end

-- Pure: the app id of an open window this entry loads into instead of opening its own
-- (Kid's sites share one Firefox), or nil.
function M.shares_window(text)
    return ("\n" .. text):match("\nX%-Pinnacle%-Raise%s*=%s*([^\n]-)%s*\n")
end

-- That window's app id for a desktop id here, or nil.
function M.raises(id)
    local text = entry(id)
    return text and M.shares_window(text .. "\n")
end

-- Pure: the list most launched first; a tie keeps the file's order.
function M.by_use(list, counts)
    local at, out = {}, {}
    for i, a in ipairs(list) do at[a], out[i] = i, a end
    table.sort(out, function(a, b)
        local x, y = counts[a.id] or 0, counts[b.id] or 0
        if x ~= y then return x > y end
        return at[a] < at[b]
    end)
    return out
end

-- Pure: the half sun's tiles, the most launched of its own and every section's.
-- Its own fill in until enough others have been opened.
function M.half_by_use(half, sections, counts)
    local pool, taken = {}, {}
    for _, a in ipairs(half) do pool[#pool + 1], taken[a.id] = a, true end
    for _, s in ipairs(sections) do
        for _, a in ipairs(s.apps) do
            if not taken[a.id] and (counts[a.id] or 0) > 0 then pool[#pool + 1], taken[a.id] = a, true end
        end
    end
    return { table.unpack(M.by_use(pool, counts), 1, M.HALF) }
end

-- The lists with what this machine has, most used first: each app gains its
-- command, and a section with nothing in it drops out. The arguments are for tests.
function M.resolve(command, counts)
    command = command or M.command
    counts = counts or require("launches").load()
    local seen = {}
    local function have(list)
        local out = {}
        for _, a in ipairs(list) do
            if seen[a.id] == nil then seen[a.id] = command(a.id) or false end
            if seen[a.id] then
                out[#out + 1] = { id = a.id, label = a.label, icon = a.icon, command = seen[a.id] }
            end
        end
        return out
    end
    local sections = {}
    for _, s in ipairs(M.sections) do
        local apps = have(s.apps)
        if #apps > 0 then
            sections[#sections + 1] = { name = s.name, icon = s.icon, logo = s.logo, apps = M.by_use(apps, counts) }
        end
    end
    return M.half_by_use(have(M.half), sections, counts), sections
end

-- Each launch gets its own scope under app.slice, named the way desktops name
-- them (app-<launcher>-<id>-<n>): out of Pinnacle's own cgroup, so oomd can take
-- one app without the compositor, and so force_quit can find it.
function M.scope_unit(id, n)
    return "app-pinnacle-" .. id:lower():gsub("[^%w:_.]", "_") .. "-" .. n
end

function M.launch_argv(id, command, n)
    return { "systemd-run", "--user", "--scope", "--quiet", "--collect", "--slice=app.slice",
        "--unit=" .. M.scope_unit(id, n), "sh", "-c", command }
end

-- Pure: the shell that hard-kills the app a window belongs to, for one that
-- ignores a close (hung, or a modal hidden away). Matches its launch scope by
-- the last dotted part of the app id ("krita" in org.kde.krita); an app Horizon
-- didn't start has no scope, so that falls back to the process name.
function M.force_quit_cmd(app_id)
    local short = (app_id:match("([^%.]+)$") or app_id):lower():gsub("[^%w_-]", "")
    if short == "" then return nil end
    local glob = "app-pinnacle-*" .. short .. "*.scope"
    return string.format("if [ -n \"$(systemctl --user list-units --plain --no-legend '%s')\" ]; "
        .. "then systemctl --user kill --signal=SIGKILL '%s'; else pkill -KILL -u \"$USER\" -i -x '%s'; fi",
        glob, glob, short)
end

return M
