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

-- A Snowcap button starts from iced's default style, a solid blue, and a state
-- the style leaves out (disabled, often) shows that blue. Every button gets all
-- four: a missing one takes the nearest given, and no style at all is clear.
local okw, widget = pcall(require, "snowcap.widget")
if okw and type(widget.button) == "function" then
    local clear = { background = { color = { red = 0, green = 0, blue = 0, alpha = 0 } }, border = { width = 0 } }
    local button = widget.button
    widget.button = function(b)
        if b then
            local s = b.style or {}
            local active = s.active or s.hovered or s.pressed or clear
            b.style = { active = active, hovered = s.hovered or active, pressed = s.pressed or s.hovered or active,
                disabled = s.disabled or active }
        end
        return button(b)
    end
end
