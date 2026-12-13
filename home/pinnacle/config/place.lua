-- Layer.new_widget on a named output, retried. Snowcap learns a hotplugged
-- output a moment after Pinnacle reports it, and the patched server refuses a
-- name it doesn't know yet (overlays/pinnacle/snowcap-output.patch). Only that
-- refusal is worth a retry; any other error is final and printed as it came.
local Layer = require("snowcap.layer")
local log = require("snowcap.log")
local cqueues = require("cqueues")
local loop = require("pinnacle.grpc.client").client.loop

-- new_widget logs its error instead of returning it; catch what it logs.
local function attempt(args)
    local orig, said = log.error, nil
    log.error = function(msg) said = said or tostring(msg) end
    local ok, handle = pcall(Layer.new_widget, args)
    log.error = orig
    if not ok then error(handle, 0) end
    return handle, said
end

local function try(args, on_placed)
    local err
    for _ = 1, 20 do
        local handle
        handle, err = attempt(args)
        if handle then return on_placed(handle) end
        if not (err and err:find("NOT_FOUND", 1, true)) then
            print("place: layer not placed on " .. tostring(args.output) .. ": " .. tostring(err or "no handle"))
            return on_placed(nil)
        end
        cqueues.sleep(0.25)
    end
    print("place: no output named " .. tostring(args.output) .. " after 5s; layer not placed")
    on_placed(nil)
end

-- An error escaping a loop:wrap coroutine stops the whole config loop, and
-- Pinnacle falls back to its default config mid-session.
return function(args, on_placed)
    loop:wrap(function()
        local told = false
        local ok, err = pcall(try, args, function(handle) told = true; on_placed(handle) end)
        if not ok then
            print("place: " .. tostring(err))
            -- or the caller believes it is open for ever
            if not told then pcall(on_placed, nil) end
        end
    end)
end
