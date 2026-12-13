-- Tag pips: a notification marks the tags of matching windows you can't see
-- (spec, "Tag pips"). Pinnacle 0.2.4 has no urgency signal and no window pid,
-- so app_id is matched against the notification's desktop-entry and app name.
local M = {}

function M.matches(app_id, note)
    if type(app_id) ~= "string" or app_id == "" then return false end
    local a = app_id:lower()
    local entry, app = (note.entry or ""):lower(), (note.app or ""):lower()
    if entry ~= "" and a == entry then return true end
    if app ~= "" and a == app then return true end
    return entry ~= "" and a == entry:match("([^%.]+)$")
end

-- windows: { {app_id, on_active, tag_ids}, ... }
function M.flag(flags, windows, note)
    for _, w in ipairs(windows) do
        if not w.on_active and M.matches(w.app_id, note) then
            for _, id in ipairs(w.tag_ids or {}) do flags[id] = true end
        end
    end
    return flags
end

-- seen: id → true from the last cairn frame (nil before the first, which only
-- seeds it: a reload must not flag what was already there). Returns the
-- {app, entry} of unread items new since then, and the next seen set.
function M.fresh(seen, frame)
    if frame.down then return {}, seen end
    local now, out = {}, {}
    for _, it in ipairs(type(frame.items) == "table" and frame.items or {}) do
        if type(it.id) == "number" then
            now[it.id] = true
            if seen and not seen[it.id] and it.read == false then
                out[#out + 1] = { app = tostring(it.app or ""), entry = tostring(it.entry or "") }
            end
        end
    end
    return out, now
end

return M
