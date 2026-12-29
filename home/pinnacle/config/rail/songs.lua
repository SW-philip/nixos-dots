-- The music popover when its frame carries `lists` (kid-music.py): a chip per
-- playlist, then that playlist's songs; a press plays from that song.
local ui = require("ui")

local M = {}
local ROW, MAX_HEIGHT = 34, 360

local function short(s, n)
    if (utf8.len(s) or 0) <= n then return s end
    return s:sub(1, utf8.offset(s, n) - 1) .. "…"
end

-- The playing playlist, until a chip picks another.
function M.tab(frame, picked)
    if picked and frame.lists[picked] then return picked end
    for i, l in ipairs(frame.lists) do
        if type(frame.now) == "table" and l.uri == frame.now.context then return i end
    end
    return 1
end

-- The uris come from Spotify and end up in a shell command: plain ones only.
function M.command(msg, feed)
    local list, song = tostring(msg.play), tostring(msg.skip)
    if not (feed and feed.play and list:match("^spotify:playlist:%w+$")
        and (song:match("^spotify:track:%w+$") or song:match("^spotify:episode:%w+$"))) then return nil end
    return feed.play .. " " .. list .. " " .. song
end

function M.rows(W, C, S, frame, picked)
    local tab = M.tab(frame, picked)
    local chips = {}
    for i, l in ipairs(frame.lists) do
        chips[i] = ui.chip(W, C, S, short(tostring(l.label), 24), { tab = i }, i == tab)
    end
    local list = frame.lists[tab]
    local songs = {}
    for i, s in ipairs(list.songs or {}) do
        local playing = type(frame.now) == "table" and s.uri == frame.now.track
        songs[i] = ui.chip(W, C, S, short(tostring(s.name), 34), { play = list.uri, skip = s.uri }, playing)
    end
    local rows = {
        W.scrollable({
            width = W.length.Fill,
            direction = { horizontal = { width_pixels = 2, scroller_width_pixels = 2 } },
            child = W.row({ spacing = 4, padding = { top = 0, right = 0, bottom = 6, left = 0 }, children = chips }),
        }),
    }
    if #songs == 0 then
        rows[2] = ui.run(W, list.loading and "Finding the songs…" or "No songs here yet", C.dim, 13,
            W.font.weight.NORMAL)
    else
        rows[2] = W.scrollable({
            width = W.length.Fill,
            height = W.length.Fixed(math.min(#songs * ROW, MAX_HEIGHT)),
            direction = { vertical = { width_pixels = 6, scroller_width_pixels = 6 } },
            child = W.column({ width = W.length.Fill, spacing = 4, children = songs }),
        })
    end
    return rows
end

return M
