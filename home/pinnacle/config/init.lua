local Pinnacle = require("pinnacle")
local Output = require("pinnacle.output")
local Tag = require("pinnacle.tag")
local Window = require("pinnacle.window")
local Layout = require("pinnacle.layout")
local Snowcap = require("pinnacle.snowcap")

local config_dir = (os.getenv("XDG_CONFIG_HOME") or (os.getenv("HOME") .. "/.config")) .. "/pinnacle"
package.path = config_dir .. "/?.lua;" .. config_dir .. "/?/init.lua;" .. package.path
if Snowcap then require("snowcap_compat") end
local theme = require("rail.theme")
local layouts = require("layouts")
local rules = require("rules")
local monitors = require("monitors")
local binds = require("binds")
local palette = theme.load_palette()
local desk = palette and palette.desk or palette -- windows and wallpaper; the rest is the bars'
local look = require("look")
theme.accent = look.get("accent")
layouts.gaps = tonumber(look.get("gaps")) or layouts.gaps
theme.set_density(look.get("density"))
theme.sizes.dots = look.get("tags") == "dots"

local rail, panel -- set in setup once Snowcap is known to be present
Pinnacle.setup(function()
    local mod = Pinnacle.backend() == "window" and "alt" or "super"

    -- Layout: dwindle or scroll per tag (layouts.lua), Mod+R switches
    local requester = Layout.manage(function(args)
        if rail then rail.refresh() end
        return layouts.layout(args)
    end)

    -- Tags
    local tag_names = {}
    for i, t in ipairs(require("tags")) do tag_names[i] = t.name end
    Output.for_each_output(function(output)
        Tag.add(output, tag_names)[1]:set_active(true)
    end)

    -- Outputs: left monitor primary, right to its right, by serial (monitors.lua)
    local all = Output.get_all()
    local left, right = monitors.find(all, "left"), monitors.find(all, "right")
    if left and right then
        left:set_loc(0, 0)
        right:set_loc_adj_to(left, "right_align_top")
    end
    monitors.set_bridge_edge()
    -- Surface: same 2.0 as niri (home/niri/config.kdl.nix)
    local edp = Output.get_by_name("eDP-1")
    if edp then edp:set_scale(2) end

    -- Focus follows pointer, across windows and outputs
    Window.connect_signal({ pointer_enter = function(w)
        if binds.pointer_may_focus() then w:set_focused(true) end
    end })
    Output.connect_signal({ pointer_enter = function(o) o:focus() end })

    -- Leaf corners and focus borders in palette colours; Snowcap defaults for a
    -- missing or bad value
    if Snowcap then
        local leaf = require("leaf")
        leaf.radius = leaf.SHAPES[look.get("corners")] or leaf.radius
        leaf.thickness = tonumber(look.get("border")) or leaf.thickness
        local focused = theme.colors(desk).accent
        local off = look.get("unfocused")
        local unfocused = off == "none" and { red = 0, green = 0, blue = 0, alpha = 0 }
            or theme.rgba(desk and (desk[off] or desk.NIGHT))
        local function decorate(w)
            if rules.snap_group(w:title()) then return end
            leaf.decorate(Snowcap, w, focused, unfocused)
        end
        for _, w in ipairs(Window.get_all()) do decorate(w) end
        Window.add_window_rule(function(w)
            if rules.snap_group(w:title()) then return end
            w:set_decoration_mode("server_side")
            decorate(w)
        end)
    end

    Window.add_window_rule(function(w)
        local ok, err = pcall(rules.apply, w)
        if not ok then print("rules: " .. tostring(err)) end
    end)
    local ok, err = pcall(function() require("snaplayout").setup() end)
    if not ok then print("snaplayout: " .. tostring(err)) end
    ok, err = pcall(function() require("osk").setup() end)
    if not ok then print("osk: " .. tostring(err)) end

    if Snowcap then
        require("wallpaper").setup(desk)
        local ok2, err2 = pcall(function() require("horizon").setup(palette) end)
        if not ok2 then print("horizon: " .. tostring(err2)) end
        rail = require("rail")
        rail.setup(palette)
        local ok3, err3 = pcall(function() require("snowhush").setup() end)
        if not ok3 then print("snowhush: " .. tostring(err3)) end
        panel = require("panel")
        panel.setup(palette)
        rail.open_panel = panel.open_on
        require("automode").setup()
        require("rail.popover").open_panel = panel.open_on
        local session = require("session")
        session.setup(palette)
        rail.open_session = session.toggle
    end

    binds.setup({ mod = mod, requester = requester, rail = rail, panel = panel, tag_names = tag_names })

    -- after the rail, whose feed setup kills the previous config's children
    ok, err = pcall(function() require("iio").setup() end)
    if not ok then print("iio: " .. tostring(err)) end
    -- a reload takes the welcome card's layer with it (welcome/init.lua)
    local welcome = io.open((os.getenv("XDG_RUNTIME_DIR") or "/tmp") .. "/horizn-welcome")
    if welcome then
        welcome:close()
        require("pinnacle.process").spawn({ "horizn-welcome", "resume" })
    end

    ok, err = pcall(function() require("devices").setup() end)
    if not ok then print("devices: " .. tostring(err)) end
    ok, err = pcall(function() require("warmth").setup() end)
    if not ok then print("warmth: " .. tostring(err)) end
    if rail then require("tablet").on_change(function() rail.refresh() end) end
    if Snowcap then
        ok, err = pcall(function() require("attach").setup(palette) end)
        if not ok then print("attach: " .. tostring(err)) end
    end
    ok, err = pcall(function() require("tablet").setup(requester) end)
    if not ok then print("tablet: " .. tostring(err)) end
end)
