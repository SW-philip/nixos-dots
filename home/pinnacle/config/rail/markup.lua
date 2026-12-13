-- The Pango subset waybar scripts emit (span, b, i, five entities, \n) →
-- { {runs = {{text, small, bold}}, rule = bool}, ... }. Colours are dropped on
-- purpose: the popover colours by structure (spec, "Tooltip markup").
local M = {}

local ENT = { amp = "&", lt = "<", gt = ">", quot = '"', apos = "'" }
local SMALL = { small = true, ["x-small"] = true, ["xx-small"] = true, smaller = true }

local function unescape(s)
    s = s:gsub("&#(%d+);", function(n) return utf8.char(tonumber(n)) end)
    return (s:gsub("&(%a+);", function(e) return ENT[e] or ("&" .. e .. ";") end))
end

function M.parse(s)
    local lines = { { runs = {} } }
    local stack = { { small = false, bold = false } }
    local function text(t)
        t = unescape(t)
        local first = true
        for piece in (t .. "\n"):gmatch("(.-)\n") do
            if not first then lines[#lines + 1] = { runs = {} } end
            first = false
            if piece ~= "" then
                local st, runs = stack[#stack], lines[#lines].runs
                runs[#runs + 1] = { text = piece, small = st.small, bold = st.bold }
            end
        end
    end
    local pos = 1
    while true do
        local a, b, close, name, attrs = s:find("<(/?)(%a+)([^>]*)>", pos)
        if not a then text(s:sub(pos)); break end
        text(s:sub(pos, a - 1))
        if close == "/" then
            if #stack > 1 then table.remove(stack) end
        elseif attrs:sub(-1) ~= "/" then
            local top = stack[#stack]
            local st = { small = top.small, bold = top.bold or name == "b" }
            if name == "span" then
                if SMALL[attrs:match("size%s*=%s*['\"]([%w%-]+)['\"]") or ""] then st.small = true end
                local w = attrs:match("weight%s*=%s*['\"](%a+)['\"]")
                if w == "bold" or w == "semibold" then st.bold = true end
            end
            stack[#stack + 1] = st
        end
        pos = b + 1
    end
    for _, l in ipairs(lines) do
        local parts = {}
        for _, r in ipairs(l.runs) do parts[#parts + 1] = r.text end
        local plain = table.concat(parts)
        l.rule = plain:find("─", 1, true) ~= nil and (plain:gsub("─", "")):match("^%s*$") ~= nil
        -- "── Label ─────": a section heading drawn as a labelled hairline
        -- "─" is three bytes, so `─+` would repeat only its last byte
        local label = plain:gsub("─", "\1"):match("^%s*\1+%s+(.-)%s+\1+%s*$")
        if label and label ~= "" and not label:find("\1", 1, true) then
            l.rule, l.label = true, label
        end
    end
    return lines
end

function M.strip(s)
    return unescape((s or ""):gsub("<[^>]*>", ""))
end

return M
