-- Pegasus window handling under Pinnacle (pad Home button, four-finger quit),
-- run through `pinnacle client -e`. Pinnacle keeps no focus history, so the window left
-- for Pegasus is noted in the runtime dir.
local M = {}

-- Pure: windows are { id, app, focused }. Returns "spawn", or "focus", the id
-- and the id to remember, or nothing.
function M.pick(windows, previous)
    local peg, from, other, back
    for _, w in ipairs(windows) do
        if (w.app or ""):lower():find("pegasus", 1, true) then
            peg = peg or w
        else
            if w.focused then from = w.id end
            if w.id == previous then back = w.id end
            other = w.id
        end
    end
    if not peg then return "spawn" end
    if not peg.focused then return "focus", peg.id, from end
    if back or other then return "focus", back or other end
end

-- Pure: the id of the focused window when it is Pegasus.
function M.front(windows)
    for _, w in ipairs(windows) do
        if w.focused and (w.app or ""):lower():find("pegasus", 1, true) then return w.id end
    end
end

local function snapshot()
    local handles, windows = {}, {}
    for _, w in ipairs(Window.get_all()) do
        handles[w.id] = w
        windows[#windows + 1] = { id = w.id, app = w:app_id(), focused = w:focused() }
    end
    return windows, handles
end

-- pegasus-exit (home/session/scripts.nix) reads this off stdout.
function M.focused()
    local id = M.front((snapshot()))
    if id then print("pegasus-id=" .. id) end
end

function M.quit(id)
    local _, handles = snapshot()
    if handles[id] then handles[id]:close() end
end

local function focus(window)
    local tags, shown = window:tags(), false
    for _, t in ipairs(tags) do shown = shown or t:active() end
    if not shown and tags[1] then tags[1]:switch_to() end
    window:set_focused(true)
    window:raise()
end

function M.run(frontend)
    local runtime = os.getenv("XDG_RUNTIME_DIR")
    local note = runtime and runtime .. "/pegasus-home-previous"
    local previous
    local f = note and io.open(note)
    if f then previous = tonumber(f:read("a")); f:close() end

    local windows, handles = snapshot()
    local action, id, remember = M.pick(windows, previous)
    if action == "spawn" then
        Process.spawn(frontend)
    elseif action == "focus" then
        f = remember and note and io.open(note, "w")
        if f then f:write(remember); f:close() end
        focus(handles[id])
    end
end

return M
