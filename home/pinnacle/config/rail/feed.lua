-- Runs each feeds.lua exec (waybar's own module commands, written by
-- home/pinnacle/default.nix) and keeps its latest JSON frame. Feeds are forked
-- by rail/spawn.lua; on config reload the next generation SIGTERMs the old
-- feeds' process groups, and any survivor dies of EPIPE on its next write.
local Process = require("pinnacle.process")
local cqueues = require("cqueues")
local condition = require("cqueues.condition")
local cjson = require("cjson")
local loop = require("pinnacle.grpc.client").client.loop
local policy = require("rail.policy")
local spawn = require("rail.spawn")

local M = { defs = {}, latest = {} }
local listeners, wakes, poked = {}, {}, {}

local function load_defs()
    local path = os.getenv("HOME") .. "/.local/share/pinnacle/feeds.lua"
    local chunk, err = loadfile(path)
    if not chunk then print("feed: " .. tostring(err)); return {} end
    local ok, t = pcall(chunk)
    if ok and type(t) == "table" then return t end
    print("feed: " .. tostring(t)); return {}
end

local function emit(name, frame)
    M.latest[name] = frame
    for _, f in ipairs(listeners) do
        local ok, err = pcall(f, name, frame)
        if not ok then print("feed listener: " .. tostring(err)) end
    end
end

local function read_frames(name, stdout)
    local got = false
    for line in stdout:lines() do
        local ok, frame = pcall(cjson.decode, line)
        if ok and type(frame) == "table" then got = true; emit(name, frame) end
    end
    return got
end

-- One run of the exec; returns true if any frame arrived.
local function run_once(name, exec)
    local pid, out = spawn.spawn(exec)
    if not pid then error(out, 0) end
    spawn.record(name, pid)
    local ok, got = pcall(read_frames, name, out)
    pcall(out.close, out)
    spawn.reap(pid)
    spawn.forget(name)
    if not ok then error(got, 0) end
    return got
end

local function supervise(name, def)
    local every = policy.interval(def.interval)
    if every ~= nil then wakes[name] = condition.new() end
    loop:wrap(function()
        local delay
        while true do
            local started = cqueues.monotime()
            local ok, got = pcall(run_once, name, def.exec)
            if not ok then
                print("feed " .. name .. ": " .. tostring(got))
                got = false
            end
            local ok2, err = pcall(function()
                if every ~= nil then
                    -- a poke that landed mid-run would otherwise be lost (no waiter to signal)
                    if not poked[name] then
                        if every then wakes[name]:wait(every) else wakes[name]:wait() end
                    end
                    poked[name] = nil
                else
                    delay = policy.next_delay(delay, got, cqueues.monotime() - started)
                    cqueues.sleep(delay or 1)
                end
            end)
            if not ok2 then
                print("feed " .. name .. ": " .. tostring(err))
                cqueues.sleep(30)
            end
        end
    end)
end

function M.on_change(f) listeners[#listeners + 1] = f end

-- Re-run an interval feed now (after one of its popover actions).
function M.poke(name)
    if wakes[name] then
        poked[name] = true
        wakes[name]:signal()
    end
end

-- Actions go through the compositor: they are user-facing (a mixer, a Wi-Fi
-- menu) and must outlive a config reload; without pipes Process.spawn leaks no
-- fd. after(): called once cmd exits (or at once if it didn't spawn), so a re-run
-- sees what the action changed.
function M.run(cmd, after)
    local child = Process.spawn({ "sh", "-c", cmd })
    if not after then return end
    if not child then return after() end
    loop:wrap(function()
        local ok, err = pcall(function()
            child:wait()
            after()
        end)
        if not ok then print("feed run: " .. tostring(err)) end
    end)
end

function M.setup()
    local ok, err = pcall(spawn.kill_previous)
    if not ok then print("feed: " .. tostring(err)) end
    M.defs = load_defs()
    for name, def in pairs(M.defs) do
        if type(def) == "table" and type(def.exec) == "string" then supervise(name, def) end
    end
end

return M
