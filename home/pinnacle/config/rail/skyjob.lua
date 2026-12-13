-- Makes a sky picture in the background and hands back its path once it exists.
-- A missing one is made, then done() runs so the caller redraws; a failed one
-- waits a minute before the next try.
local spawn = require("rail.spawn")
local cqueues = require("cqueues")
local loop = require("pinnacle.grpc.client").client.loop
local ui = require("ui")

local M = {}
local tried = {} -- out path → monotime of the last attempt, or true while making it

-- job: { out, cmd } from rail/sky.lua; done: called after the picture is made.
function M.get(job, done)
    if not job then return nil end
    if ui.image_ok(job.out) then return job.out end
    local last = tried[job.out]
    if last and (last == true or cqueues.monotime() - last < 60) then return nil end
    tried[job.out] = true
    loop:wrap(function()
        local ok, err = pcall(function()
            local pid, out = spawn.spawn(job.cmd)
            if not pid then error(out, 0) end
            for _ in out:lines() do end
            pcall(out.close, out)
            spawn.reap(pid)
        end)
        if not ok then print("sky picture: " .. tostring(err)) end
        tried[job.out] = cqueues.monotime()
        if ui.image_ok(job.out) and done then done() end
    end)
    return nil
end

return M
