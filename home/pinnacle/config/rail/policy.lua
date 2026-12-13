-- Pure feed rules (no posix/cqueues here so scripts/tests can load them).
local M = {}

-- Respawn delay: 1 s, doubling to 30 s.
function M.backoff(prev) return prev and math.min(prev * 2, 30) or 1 end

-- Next delay state after a streaming feed exits; nil = reset (caller sleeps 1 s).
-- Only a run that delivered a frame and stayed up resets, or a script that
-- prints one frame and dies respawns at 1 Hz forever.
function M.next_delay(prev, got, lasted)
    if got and lasted >= 10 then return nil end
    return M.backoff(prev)
end

-- feeds.lua interval → nil (streaming: respawn on exit), false (run once, then
-- only when poked) or seconds between runs.
function M.interval(v)
    if v == nil then return nil end
    local n = tonumber(v)
    if n == nil then return false end
    if n <= 0 then return false end
    return n
end

-- /proc/<pid>/stat → { pgrp, session, starttime }. comm may hold spaces and
-- parens, so fields are counted from the last ')'.
function M.parse_stat(line)
    if type(line) ~= "string" then return nil end
    local rest = line:match("^%d+ %(.*%) (.*)$")
    if not rest then return nil end
    local f = {}
    for w in rest:gmatch("%S+") do f[#f + 1] = w end
    -- f[1] is field 3 (state), so field n is f[n - 2]
    local pgrp, session, start = tonumber(f[3]), tonumber(f[4]), f[20]
    if not (pgrp and session and start) then return nil end
    return { pgrp = pgrp, session = session, starttime = start }
end

-- pgid file body: "<pgid> <starttime>".
function M.parse_pgid_file(body)
    local pgid, start = tostring(body or ""):match("^(%d+) (%d+)")
    return tonumber(pgid), start
end

-- Safe to kill -pgid only if it is still the session leader we started (same
-- start time guards against PID reuse) and not our own group.
function M.may_kill(pgid, start, stat, own_pgrp)
    if not pgid or pgid <= 1 or pgid == own_pgrp or not stat then return false end
    return stat.pgrp == pgid and stat.session == pgid and stat.starttime == start
end

return M
