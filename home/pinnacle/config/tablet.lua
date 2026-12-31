-- Tablet mode: on while the Surface's Type Cover is off. A window takes the
-- screen to itself, or shares it with one other if both apps are in SHARE; the
-- rest wait on a "parked" tag until swiped back or the cover returns. On a scroll
-- tag the edge swipes step through its windows in the order they were opened; on a
-- dwindle tag they park the one in use and pull one back out, cover on or off.
-- Desk posture (panel → Display, the card over vespr, or Mod+Shift+grave): cover off but used as a monitor at a desk, so
-- none of that applies: normal tiling, laptop scale, no rotation. The cover
-- returning ends it. It also starts by itself when the desktop's pointer crosses
-- over on niri-bridge, and that kind ends when the bridge has been gone a while.
-- It also keeps the tablet scale: the bridge hands the pointer straight back when
-- the screen's logical size changes under it.
--
-- Windows move with move_to_tag: set_tags changes the tags without a re-layout.

local M = {}

local OUTPUT = "eDP-1"
local SCALE = { tablet = 2.4, desk = 2 }
local PARKED = "parked"
-- app-id patterns that are useful at half a screen
local SHARE = { "^com%.mitchellh%.ghostty$", "^nemo$" }

function M.shares(app_id)
    for _, p in ipairs(SHARE) do
        if (app_id or ""):find(p) then return true end
    end
    return false
end

-- Pure: focus recency and who is parked where.
function M.core()
    local recent = {} -- window ids, most recently used first
    local parked = {} -- { id, home, away }, oldest first; away: put there by hand

    local function drop(list, id, key)
        for i = #list, 1, -1 do
            if (key and list[i][key] or list[i]) == id then table.remove(list, i) end
        end
    end
    local c = {}
    function c.seen(id) drop(recent, id); table.insert(recent, 1, id) end
    function c.unpark(id) drop(parked, id, "id") end
    function c.gone(id) drop(recent, id); c.unpark(id) end
    function c.park(id, home, away)
        c.unpark(id)
        parked[#parked + 1] = { id = id, home = home, away = away or nil }
    end

    -- the most recently used of these ids
    function c.front(ids)
        for _, id in ipairs(recent) do
            for _, x in ipairs(ids) do if x == id then return id end end
        end
        return ids[1]
    end

    -- the window `by` steps from `from` among a tag's `visible` and parked ones, oldest
    -- first; nil past either end
    function c.step(tag, visible, from, by)
        local ids = { table.unpack(visible) }
        for _, p in ipairs(parked) do if p.home == tag then ids[#ids + 1] = p.id end end
        table.sort(ids)
        for i, id in ipairs(ids) do if id == from then return ids[i + by] end end
    end

    -- the ids among `visible` that don't fit; shares(id) says who can pair up
    function c.overflow(visible, shares)
        local rank = {}
        for i, id in ipairs(recent) do rank[id] = i end
        local ids = { table.unpack(visible) }
        table.sort(ids, function(a, b) return (rank[a] or math.huge) < (rank[b] or math.huge) end)
        local fits = 1
        if ids[2] and shares(ids[1]) and shares(ids[2]) then fits = 2 end
        return { table.unpack(ids, fits + 1) }
    end

    function c.parked() return { table.unpack(parked) } end

    -- for a swipe: the last one put away by hand, then the one waiting longest, so
    -- repeated swipes reach them all
    function c.recall(tag)
        for i = #parked, 1, -1 do
            if parked[i].away and parked[i].home == tag then return parked[i].id end
        end
        for _, p in ipairs(parked) do
            if p.home == tag then return p.id end
        end
        return parked[1] and parked[1].id
    end

    -- for an emptied screen: the one this tag lost last, not one put away by hand
    function c.latest(tag)
        for i = #parked, 1, -1 do
            if parked[i].home == tag and not parked[i].away then return parked[i].id end
        end
    end

    function c.dump()
        local out = {}
        for _, p in ipairs(parked) do out[#out + 1] = p.id .. " " .. p.home .. (p.away and " away" or "") .. "\n" end
        return table.concat(out)
    end
    function c.load(s)
        for id, home, away in s:gmatch("(%d+) (%S+)([^\n]*)") do c.park(tonumber(id), home, away == " away") end
    end
    return c
end

-- Pure: desk posture, by hand or by the bridge. Turning it off by hand is a no to the
-- bridge as well, until the cover has been back or it is turned on again.
function M.posture(desk, auto)
    local s = { desk = desk == true, auto = desk == true and auto == true }
    local refused = false
    function s.covered() s.desk, s.auto, refused = false, false, false end
    function s.toggle()
        s.desk, s.auto = not s.desk, false
        refused = not s.desk
    end
    -- these two return whether anything changed
    function s.arrived()
        if s.desk or refused then return false end
        s.desk, s.auto = true, true
        return true
    end
    function s.lost()
        if not s.auto then return false end
        s.desk, s.auto = false, false
        return true
    end
    return s
end

-- niri-bridge's own words for what just happened (its journal)
function M.bridge_event(line)
    if line:find("paired computer is controlling this desktop", 1, true) then return "arrived" end
    if line:find("Sharing paused", 1, true) then return "lost" end
    if line:find("connection authenticated", 1, true) then return "back" end
end

-- Pure: the layout tree for n windows.
function M.tree(n, portrait, gaps)
    local root = { gaps = gaps, layout_dir = portrait and "column" or "row", label = "tablet", children = {} }
    for i = 1, n do
        root.children[i] = { traversal_index = i - 1, gaps = gaps, size_proportion = 1, children = {} }
    end
    return root
end

local on -- cover off; nil until first read, so a fresh config unparks leftovers
local pose = M.posture()
local BRIDGE_GONE = 30 -- seconds without the bridge; it drops and returns on a Wi-Fi blip
local listeners = {}
local core = M.core()
local recall, park, step, toggle_desk

-- handheld tablet: cover off and not at a desk
function M.on() return on == true and not pose.desk end
function M.desk() return pose.desk end
-- cover off, whichever posture: when there is a posture to choose
function M.uncovered() return on == true end
function M.applies(output) return M.on() and output ~= nil and output.name == OUTPUT end
-- how much bigger the tablet scale makes everything than the desk scale; Horizon sizes
-- itself by it, so its circles and type stay in proportion
function M.zoom(output)
    local big = M.applies(output) or (on == true and pose.auto and output ~= nil and output.name == OUTPUT)
    return big and SCALE.tablet / SCALE.desk or 1
end
-- every { k, zoom } this output can be at, for pictures drawn ahead of time: the
-- cover isn't read yet at login, and the scale changes under it
function M.looks(output)
    if output.name ~= OUTPUT then return { { k = output:scale() or 1, zoom = 1 } } end
    return { { k = SCALE.desk, zoom = 1 }, { k = SCALE.tablet, zoom = SCALE.tablet / SCALE.desk } }
end
-- f(handheld) now, if the cover has been read, and on every change
function M.on_change(f) listeners[#listeners + 1] = f end
function M.recall() if recall then recall() end end
function M.park() if park then park() end end
function M.step(by) if step then step(by) end end
function M.toggle_desk() if toggle_desk then toggle_desk() end end
local list, show
-- { { id, app_id }, ... }, most recently parked first
function M.parked() return list and list() or {} end
function M.show(id) if show then show(id) end end

function M.setup(requester)
    local Output = require("pinnacle.output")
    local f = io.open("/sys/class/dmi/id/product_name")
    local product = f and f:read("l") or ""
    if f then f:close() end
    if not product:find("^Surface") or not Output.get_by_name(OUTPUT) then return end

    local Window = require("pinnacle.window")
    local Tag = require("pinnacle.tag")
    local cqueues = require("cqueues")
    local loop = require("pinnacle.grpc.client").client.loop
    local spawn = require("rail.spawn")

    local runtime = os.getenv("XDG_RUNTIME_DIR")
    local state = runtime and runtime .. "/pinnacle-parked"
    local saved = state and io.open(state)
    if saved then core.load(saved:read("a")); saved:close() end
    local function save()
        local out = state and io.open(state, "w")
        if out then out:write(core.dump()); out:close() end
    end
    local deskfile = runtime and runtime .. "/pinnacle-desk"
    local function save_desk()
        if not deskfile then return end
        if pose.desk then
            local out = io.open(deskfile, "w")
            if out then out:write(pose.auto and "auto" or "hand"); out:close() end
        else
            os.remove(deskfile)
        end
    end
    -- Read by lock-sync's holds (hypridle on the Surface): the desktop's pointer has been
    -- here, so the Surface sleeps only after the desktop does. Handheld keeps its own timers.
    local followfile = runtime and runtime .. "/bridge-follow"
    local function follow(yes)
        if not followfile then return end
        if yes then
            local out = io.open(followfile, "w")
            if out then out:close() end
        else
            os.remove(followfile)
        end
    end
    local kept = deskfile and io.open(deskfile)
    if kept then pose = M.posture(true, kept:read("a") == "auto"); kept:close() end

    -- added after init.lua's five: a reload replaces old tags in order, keeping their windows
    local output = Output.get_by_name(OUTPUT)
    if not Tag.get(PARKED, output) then Tag.add(output, PARKED) end

    local function by_id()
        local all = {}
        for _, w in ipairs(Window.get_all()) do all[w.id] = w end
        return all
    end
    local function tagged(w, tag)
        for _, t in ipairs(w:tags()) do
            if t.id == tag.id then return true end
        end
        return false
    end

    local unfloated = {} -- sharing apps tiled for the duration (nemo floats at a desk)

    local function here()
        return Output.get_by_name(OUTPUT):active_tags()[1]
    end
    local function parking() return Tag.get(PARKED, Output.get_by_name(OUTPUT)) end

    local function bring(w, tag)
        core.unpark(w.id)
        core.seen(w.id)
        w:move_to_tag(tag)
        w:set_focused(true)
    end

    local function settle()
        if not M.on() then return end
        local tag = here()
        local name = tag and tag:name()
        if not name or name == PARKED then return end
        local all, visible, shares = by_id(), {}, {}
        for id, w in pairs(all) do
            if tagged(w, tag) then
                local app = w:app_id()
                if w:floating() and M.shares(app) then
                    w:set_floating(false)
                    unfloated[id] = true
                end
                -- maximized and fullscreen windows hold the screen too
                if not w:floating() then visible[#visible + 1] = id; shares[id] = M.shares(app) end
            end
        end
        if #visible == 0 then
            local w = all[core.latest(name) or false]
            if w then bring(w, tag); save() end
            return
        end
        local over = core.overflow(visible, function(id) return shares[id] end)
        local to = parking()
        for _, id in ipairs(over) do
            core.park(id, name)
            all[id]:move_to_tag(to)
        end
        if #over > 0 then save() end
    end

    -- gRPC calls yield, and our own moves fire signals: one settle at a time
    local busy, again = false, false
    local function later(delay)
        if busy then again = true; return end
        busy = true
        loop:wrap(function()
            repeat
                again = false
                cqueues.sleep(delay or 0.05)
                local ok, err = pcall(settle)
                if not ok then print("tablet: " .. tostring(err)) end
            until not again
            busy = false
        end)
    end

    recall = function()
        local tag = here()
        if not tag or tag:name() == PARKED then return end
        local id = core.recall(tag:name())
        if not id then return end
        local w = by_id()[id]
        if w then bring(w, tag) else core.unpark(id) end
        save()
        later()
    end

    local function on_tag(all, tag)
        local ids = {}
        for id, w in pairs(all) do if tagged(w, tag) then ids[#ids + 1] = id end end
        table.sort(ids)
        return ids
    end
    local function current(ids)
        local w = Window.get_focused()
        for _, id in ipairs(ids) do if w and w.id == id then return id end end
        return core.front(ids)
    end

    park = function()
        local tag, to = here(), parking()
        if not tag or not to or tag:name() == PARKED then return end
        local all = by_id()
        local ids = on_tag(all, tag)
        local id = current(ids)
        if not id then return end
        core.park(id, tag:name(), true)
        save()
        all[id]:move_to_tag(to)
        for i, x in ipairs(ids) do if x == id then table.remove(ids, i); break end end
        local next_id = core.front(ids)
        if next_id then all[next_id]:set_focused(true) end
        later()
    end

    step = function(by)
        local tag = here()
        if not tag or tag:name() == PARKED then return end
        local all = by_id()
        local ids = on_tag(all, tag)
        local id = core.step(tag:name(), ids, current(ids), by)
        local w = id and all[id]
        if not w then return end
        if tagged(w, tag) then
            w:set_focused(true)
            w:raise()
        else
            bring(w, tag)
            save()
        end
        later()
    end

    list = function()
        local all, out, waiting = by_id(), {}, core.parked()
        for i = #waiting, 1, -1 do
            local w = all[waiting[i].id]
            if w then out[#out + 1] = { id = w.id, app_id = w:app_id() } end
        end
        return out
    end

    show = function(id)
        local w, tag = by_id()[id], here()
        if not w or not tag then return end
        bring(w, tag)
        save()
        later()
    end

    local was -- handheld as last applied; nil until the cover is first read
    local function refresh()
        local now = M.on()
        if now == was then return end
        was = now
        local o = Output.get_by_name(OUTPUT)
        if o then o:set_scale((now or pose.auto) and SCALE.tablet or SCALE.desk) end
        if now then
            follow(false)
            local focused = Window.get_focused()
            if focused then core.seen(focused.id) end
            later()
        else
            local all = by_id()
            for _, p in ipairs(core.parked()) do
                local home = Tag.get(p.home, Output.get_by_name(OUTPUT))
                if all[p.id] and home then all[p.id]:move_to_tag(home) end
                core.unpark(p.id)
            end
            for id in pairs(unfloated) do
                if all[id] then all[id]:set_floating(true) end
                unfloated[id] = nil
            end
            save()
        end
        if o then requester:request_layout(o) end
        for _, f2 in ipairs(listeners) do f2(now) end
    end

    local function read_cover()
        local covered = os.execute("grep -qsF 'Type Cover Keyboard' /sys/class/input/*/name") == true
        on = not covered
        if covered then
            local was_desk = pose.desk
            pose.covered()
            if was_desk then save_desk() end
        end
        refresh()
    end

    toggle_desk = function()
        if on ~= true then return end -- nothing to switch with the cover on
        pose.toggle()
        save_desk()
        refresh()
    end

    local gone = 0 -- counts drops, so only the latest one's wait can act
    local function bridge(event)
        if event == "lost" then
            gone = gone + 1
            local this = gone
            loop:wrap(function()
                cqueues.sleep(BRIDGE_GONE)
                if this ~= gone then return end
                follow(false)
                if not pose.lost() then return end
                local ok, err = pcall(function() save_desk(); refresh() end)
                if not ok then print("tablet: " .. tostring(err)) end
            end)
        elseif event then
            gone = gone + 1
            if event == "arrived" and on == true and pose.arrived() then
                save_desk()
                refresh()
            end
            if event == "arrived" and not M.on() then follow(true) end
        end
    end

    Window.connect_signal({
        focused = function(w) core.seen(w.id); later() end,
        created = function(w) core.seen(w.id); later(0.2) end,
        destroyed = function(w) core.gone(w.id); save(); later(0.2) end,
    })
    Tag.connect_signal({ active = function() later() end })

    spawn.follow("tablet-cover", "exec stdbuf -oL udevadm monitor --udev --subsystem-match=input", function(line)
        if not line:match("^UDEV ") then return end
        cqueues.sleep(0.3) -- the names under /sys lag the event
        read_cover()
    end)
    spawn.follow("tablet-bridge", "exec journalctl --user -u niri-bridge -n 0 -f -o cat", function(line)
        bridge(M.bridge_event(line))
    end)
    read_cover()
end

return M
