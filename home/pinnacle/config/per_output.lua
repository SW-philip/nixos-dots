-- One Snowcap layer per output name. Pinnacle closes an output's layers when
-- it is unplugged but never fires Output "connect" when it comes back (the
-- FIXME in pinnacle/output.lua; src/backend/udev.rs, src/output.rs
-- remove_output), so sync() re-places missing layers and runs on cheap
-- triggers that fire around a reconnect.
local Output = require("pinnacle.output")
local place = require("place")

-- make(output) returns Layer.new_widget args (output is filled in here).
-- place() hands back nil when it gives up; that clears pending so a later
-- sync() can try again.
return function(make)
    local handles, pending = {}, {}
    local reg = {}

    local function add(output)
        local name = output.name
        if handles[name] or pending[name] then return end
        -- Claim the name before anything yields: re-enabling an output fires
        -- move and focused together, and a second add() slipping past the
        -- check above while this one waits on the API places a second layer.
        local token = {}
        pending[name] = token
        if not output:enabled() then pending[name] = nil; return end
        -- make() makes API calls; at startup an error here would abort the whole
        -- config and Pinnacle would fall back to its defaults.
        local ok, args = pcall(make, output)
        if pending[name] ~= token then return end -- disconnected meanwhile
        if not ok then
            pending[name] = nil
            print("per_output: " .. name .. ": " .. tostring(args))
            return
        end
        args.output = name
        place(args, function(handle)
            if pending[name] == token then
                pending[name] = nil
                handles[name] = handle
            elseif handle then
                handle:close() -- unplugged (and maybe re-placed) while place() retried
            end
        end)
    end

    function reg.sync()
        for _, output in ipairs(Output.get_all_enabled()) do add(output) end
    end

    -- Snapshot first: f may yield (send_message) and a place() can land mid-loop.
    function reg.each(f)
        local list = {}
        for _, handle in pairs(handles) do list[#list + 1] = handle end
        for _, handle in ipairs(list) do f(handle) end
    end

    Output.for_each_output(add)
    Output.connect_signal({
        disconnect = function(output)
            if handles[output.name] then handles[output.name]:close() end
            handles[output.name], pending[output.name] = nil, nil
        end,
        focused = reg.sync,
        move = reg.sync,
    })
    return reg
end
