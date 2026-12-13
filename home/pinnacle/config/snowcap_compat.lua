-- Snowcap on upstream main calls program:connect/:event on every program, so a
-- program has to inherit snowcap.widget.base.Base. Ours are plain tables with
-- view/update; give them a Base on the way into Layer/Decoration/Popup.
local ok, base = pcall(require, "snowcap.widget.base")
if not ok then return end
local Base = base.Base

local function adopt(program)
    if type(program) == "table" and program.connect == nil then
        local b = Base.new()
        program._signaler, program.widget_id = b._signaler, b.widget_id
        if getmetatable(program) == nil then
            setmetatable(program, Base)
        else
            local mt = getmetatable(program)
            local idx = mt.__index
            mt.__index = function(t, k)
                local v
                if type(idx) == "function" then v = idx(t, k) elseif idx then v = idx[k] end
                if v == nil then v = Base[k] end
                return v
            end
        end
    end
end

for _, name in ipairs({ "snowcap.layer", "snowcap.decoration", "snowcap.popup" }) do
    local okm, m = pcall(require, name)
    if okm and type(m.new_widget) == "function" then
        local orig = m.new_widget
        m.new_widget = function(args, ...)
            if args then adopt(args.program) end
            return orig(args, ...)
        end
    end
end
