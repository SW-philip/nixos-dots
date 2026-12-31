-- Clicking a notification brings its app's window forward. The app only opens the
-- right page inside its window: with no xdg-activation token it can't raise itself.
local Window = require("pinnacle.window")
local loop = require("pinnacle.grpc.client").client.loop
local cqueues = require("cqueues")
local pips = require("rail.pips")

-- msg: a click from a toast or the center; frame: the cairn frame it came from
return function(msg, frame)
    if msg.cairn ~= "open" and msg.cairn ~= "default" then return end
    for _, it in ipairs(type(frame.items) == "table" and frame.items or {}) do
        if it.id == msg.id then
            return loop:wrap(function()
                local ok, err = pcall(function()
                    for _, w in ipairs(Window.get_all()) do
                        if pips.matches(w:app_id(), it) then
                            local tag = not w:is_on_active_tag() and (w:tags() or {})[1]
                            if tag and tag:name() == "parked" then require("tablet").show(w.id)
                            elseif tag then tag:switch_to() end
                            -- or the window now under the pointer takes the focus back
                            require("binds").quiet_until = cqueues.monotime() + 0.4
                            w:set_focused(true)
                            w:raise()
                            return
                        end
                    end
                end)
                if not ok then print("raise: " .. tostring(err)) end
            end)
        end
    end
end
