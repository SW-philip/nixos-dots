-- apps.lua: each launch's scope, and the force quit that finds it again.
-- Run: nix shell nixpkgs#lua5_4 -c lua scripts/tests/test_pinnacle_apps.lua
local here = arg[0]:match("^(.*)/[^/]+$") or "."
package.path = here .. "/../../home/pinnacle/config/?.lua;" .. package.path
package.preload["categories"] = function() return { load = function() return { half = {}, sections = {} } end } end
local apps = require("apps")

local failures = 0
local function test(name, fn)
    local ok, err = pcall(fn)
    print((ok and "ok   " or "FAIL ") .. name .. (ok and "" or ("\n     " .. tostring(err))))
    if not ok then failures = failures + 1 end
end
local function eq(a, b, msg)
    if a ~= b then error((msg or "") .. " expected " .. tostring(b) .. ", got " .. tostring(a), 2) end
end

test("a scope is named app-pinnacle-<id>-<n>, odd characters made safe", function()
    eq(apps.scope_unit("org.kde.krita", "17-1"), "app-pinnacle-org.kde.krita-17-1")
    eq(apps.scope_unit("org.test.Sleepy", "1"), "app-pinnacle-org.test.sleepy-1", "lowercased, so force quit's glob finds it")
    eq(apps.scope_unit("my app/x", "1"), "app-pinnacle-my_app_x-1")
end)

test("a launch runs the command in its own scope under app.slice", function()
    local argv = apps.launch_argv("org.kde.krita", "krita %U", "5")
    eq(argv[1], "systemd-run")
    eq(table.concat(argv, " "):find("--slice=app.slice", 1, true) ~= nil, true, "slice")
    eq(table.concat(argv, " "):find("--unit=app-pinnacle-org.kde.krita-5", 1, true) ~= nil, true, "unit")
    eq(argv[#argv], "krita %U")
    eq(argv[#argv - 1], "-c")
end)

test("force quit matches the scope by the id's last dotted part", function()
    local cmd = apps.force_quit_cmd("org.kde.Krita")
    eq(cmd:find("'app-pinnacle-*krita*.scope'", 1, true) ~= nil, true, "glob")
    eq(cmd:find("pkill -KILL -u \"$USER\" -i -x 'krita'", 1, true) ~= nil, true, "fallback")
end)

test("force quit refuses an empty or all-symbol app id", function()
    eq(apps.force_quit_cmd(""), nil)
    eq(apps.force_quit_cmd("*.?"), nil)
end)

local function ids(list)
    local out = {}
    for i, a in ipairs(list) do out[i] = a.id end
    return table.concat(out, " ")
end

test("tiles go most launched first, ties in the file's order", function()
    local list = { { id = "a" }, { id = "b" }, { id = "c" }, { id = "d" } }
    eq(ids(apps.by_use(list, { c = 5, d = 1 })), "c d a b")
    eq(ids(list), "a b c d", "the list itself is left alone")
end)

test("the half sun takes the four most launched and keeps its own names", function()
    local half = { { id = "web", label = "Browser" }, { id = "mail", label = "Mail" } }
    local secs = { { apps = { { id = "web", label = "Floorp" }, { id = "x" }, { id = "y" }, { id = "z" }, { id = "never" } } } }
    local out = apps.half_by_use(half, secs, { web = 9, x = 3, y = 4, z = 5 })
    eq(ids(out), "web z y x")
    eq(out[1].label, "Browser")
    eq(ids(apps.half_by_use(half, secs, {})), "web mail", "nothing opened yet: just its own")
end)

test("an entry can name the open window it loads into", function()
    eq(apps.shares_window("[Desktop Entry]\nExec=firefox https://pbskids.org/\nX-Pinnacle-Raise=firefox\n"), "firefox")
    eq(apps.shares_window("[Desktop Entry]\nExec=krita\n"), nil)
end)

if failures > 0 then os.exit(1) end
