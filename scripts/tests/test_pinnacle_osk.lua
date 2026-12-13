-- Unit tests for the on-screen keyboard's browsers-only rule (osk.lua).
-- Run: nix shell nixpkgs#lua5_4 -c lua scripts/tests/test_pinnacle_osk.lua
local here = arg[0]:match("^(.*)/[^/]+$") or "."
package.path = here .. "/../../home/pinnacle/config/?.lua;" .. package.path

local osk = require("osk")

local log = {}
local follow = osk.follower(
    function(c) log[#log + 1] = c:match("enabled=(%a+)") end,
    function() log[#log + 1] = "hide" end)

for _, app in ipairs({ "com.mitchellh.ghostty", "floorp", "firefox", "nemo", "nemo" }) do
    follow(app)
end
follow(nil)

local got = table.concat(log, " ")
if got ~= "false true false hide" then
    print("FAIL " .. got)
    os.exit(1)
end
print("ok   auto-show follows browser focus and hides on the way out")
