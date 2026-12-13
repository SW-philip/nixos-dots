-- Feed processes are forked from the config itself, not through Pinnacle's
-- Process API: with pipe_stdout the compositor keeps its own copy of the pipe's
-- fd (src/process.rs), so a feed never sees EPIPE when the config dies and the
-- compositor leaks one fd per spawn.
--
-- Each feed runs in its own session, so sh and everything it starts share one
-- process group. Its pgid is kept in $XDG_RUNTIME_DIR/pinnacle-rail/<name>.pgid
-- and the next config generation SIGTERMs those groups before starting its own.
local unistd = require("posix.unistd")
local fcntl = require("posix.fcntl")
local wait = require("posix.sys.wait")
local signal = require("posix.signal")
local dirent = require("posix.dirent")
local stat = require("posix.sys.stat")
local socket = require("cqueues.socket")
local cqueues = require("cqueues")
local policy = require("rail.policy")

local M = {}

-- cqueues splits longer lines (default 4096), which breaks JSON frames with
-- big tooltips.
local MAXLINE = 1 << 20

local runtime = os.getenv("XDG_RUNTIME_DIR")
local dir = runtime and runtime .. "/pinnacle-rail" or nil

local function child(exec, wfd)
    unistd.setpid("s")
    local null = fcntl.open("/dev/null", fcntl.O_RDWR)
    if null then unistd.dup2(null, 0) end
    unistd.dup2(wfd or null, 1)
    -- A sibling feed's read end inherited here would keep that feed from ever
    -- seeing EPIPE once the config is gone; the gRPC socket must not leak either.
    local names = dirent.dir("/proc/self/fd") or {}
    for _, n in ipairs(names) do
        local fd = tonumber(n)
        if fd and fd > 2 then unistd.close(fd) end
    end
    signal.signal(signal.SIGPIPE, signal.SIG_DFL)
    unistd.execp("sh", { "-c", exec })
end

-- Returns pid and a cqueues socket on the child's stdout, or nil, err.
function M.spawn(exec)
    local r, w = unistd.pipe()
    if not r then return nil, w end
    local pid, err = unistd.fork()
    if pid == nil then
        unistd.close(r); unistd.close(w)
        return nil, err
    end
    if pid == 0 then
        -- never return into the config's scheduler from the forked copy
        pcall(child, exec, w)
        unistd._exit(127)
    end
    unistd.close(w)
    local out, oerr = socket.fdopen(r)
    if not out then
        unistd.close(r)
        signal.kill(pid, signal.SIGKILL)
        wait.wait(pid)
        return nil, oerr
    end
    out:setmaxline(MAXLINE)
    return pid, out
end

-- Waits for pid without blocking the loop; SIGTERMs its group if it lingers
-- after closing stdout.
function M.reap(pid)
    local start, termed = cqueues.monotime(), false
    while true do
        local p = wait.wait(pid, wait.WNOHANG)
        if p ~= 0 then return end -- reaped, or nil (already gone / ECHILD)
        local waited = cqueues.monotime() - start
        if waited > 5 and not termed then
            signal.kill(-pid, signal.SIGTERM)
            termed = true
        end
        cqueues.sleep(waited > 5 and 1 or 0.1)
    end
end

local function read_file(path)
    local f = io.open(path)
    if not f then return nil end
    local s = f:read("a")
    f:close()
    return s
end

local function proc_stat(pid)
    return policy.parse_stat(read_file("/proc/" .. pid .. "/stat"))
end

function M.record(name, pid)
    if not dir then return end
    stat.mkdir(dir, 448) -- 0700; EEXIST is fine
    local st = proc_stat(pid)
    if not st then return end
    local f = io.open(dir .. "/" .. name .. ".pgid", "w")
    if not f then return end
    f:write(pid, " ", st.starttime, "\n")
    f:close()
end

function M.forget(name)
    if dir then os.remove(dir .. "/" .. name .. ".pgid") end
end

-- Calls on_line for each line of a long-running exec, restarting it when it exits.
function M.follow(name, exec, on_line)
    require("pinnacle.grpc.client").client.loop:wrap(function()
        while true do
            local ok, err = pcall(function()
                local pid, out = M.spawn(exec)
                if not pid then error(out, 0) end
                M.record(name, pid)
                for line in out:lines() do on_line(line) end
                out:close()
                M.reap(pid)
                M.forget(name)
            end)
            if not ok then print(name .. ": " .. tostring(err)) end
            cqueues.sleep(3)
        end
    end)
end

-- SIGTERM the feed groups a previous config generation left behind.
function M.kill_previous()
    if not dir then return end
    local ok, files = pcall(dirent.dir, dir) -- raises when the dir doesn't exist yet
    if not ok then return end
    local own = unistd.getpgrp()
    for _, file in ipairs(files) do
        if file:match("%.pgid$") then
            local path = dir .. "/" .. file
            local pgid, start = policy.parse_pgid_file(read_file(path))
            if pgid and policy.may_kill(pgid, start, proc_stat(pgid), own) then
                signal.kill(-pgid, signal.SIGTERM)
            end
            os.remove(path)
        end
    end
end

return M
