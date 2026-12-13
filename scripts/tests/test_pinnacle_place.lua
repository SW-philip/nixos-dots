-- place.lua: retries only Snowcap's unknown-output refusal.
-- Run: nix shell nixpkgs#lua5_4 -c lua scripts/tests/test_pinnacle_place.lua
local here = arg[0]:match("^(.*)/[^/]+$") or "."
package.path = here .. "/../../home/pinnacle/config/?.lua;" .. package.path

local failures = 0
local function test(name, fn)
    local ok, err = pcall(fn)
    print((ok and "ok   " or "FAIL ") .. name .. (ok and "" or ("\n     " .. tostring(err))))
    if not ok then failures = failures + 1 end
end
local function eq(a, b, msg)
    if a ~= b then error((msg or "") .. " expected " .. tostring(b) .. ", got " .. tostring(a), 2) end
end

-- Each new_widget call takes the next script entry: a handle, or an error to log.
local script, calls, sleeps, printed = {}, 0, 0, {}
local log = { error = function() end }
package.preload["snowcap.log"] = function() return log end
package.preload["snowcap.layer"] = function()
    return { new_widget = function()
        calls = calls + 1
        local step = script[calls] or script[#script]
        if step.err then log.error(step.err); return nil end
        return step.handle
    end }
end
package.preload["cqueues"] = function() return { sleep = function() sleeps = sleeps + 1 end } end
package.preload["pinnacle.grpc.client"] = function()
    return { client = { loop = { wrap = function(_, f) f() end } } }
end
local real_print = print
local place = require("place")

local function run(steps)
    script, calls, sleeps, printed = steps, 0, 0, {}
    local got = "unset"
    print = function(s) printed[#printed + 1] = s end
    place({ output = "DP-1" }, function(h) got = h end)
    print = real_print
    return got
end

test("placed on the first try", function()
    eq(run({ { handle = "h" } }), "h"); eq(calls, 1); eq(sleeps, 0)
end)

test("an unknown output is retried until Snowcap knows it", function()
    local nf = { err = "error from response: code = NOT_FOUND, msg = no output named DP-1" }
    eq(run({ nf, nf, { handle = "h" } }), "h"); eq(calls, 3); eq(sleeps, 2)
end)

test("any other error is final and printed as it came", function()
    eq(run({ { err = "error from response: code = INVALID_ARGUMENT, msg = widget def was null" } }), nil)
    eq(calls, 1); eq(sleeps, 0)
    assert(printed[1]:find("widget def was null", 1, true), tostring(printed[1]))
    assert(not printed[1]:find("no output named", 1, true), "blamed the output")
end)

test("log.error is restored after each call", function()
    local before = log.error
    run({ { err = "boom" } })
    eq(log.error, before)
end)

if failures > 0 then os.exit(1) end
