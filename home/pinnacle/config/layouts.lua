-- Per-tag tiling: dwindle or scroll, switched with Mod+R. Nothing cascades:
-- every tiled window gets a tile (Pinnacle floats leftovers it has no tile
-- for, "spilled", which is the cascade this avoids).
--
-- scroll: niri's column strip squeezed onto one output. Pinnacle's tree
-- always fills the output and can't park windows off-screen (they'd land on
-- the next monitor), so instead the column in view takes `width` of the strip
-- and the rest share what's left. Mod+H/L move the view; the pointer never
-- does, or focus-follows-mouse would resize the strip under the cursor.
local M = {}

M.gaps = 8 -- Look → Gaps (look.lua), set by init.lua
M.DEFAULT = {} -- tag name → kind at login, from tags.lua
for _, t in ipairs(require("tags")) do M.DEFAULT[t.name] = t.layout end
M.KINDS = { "dwindle", "scroll" }
M.WIDTH = { default = 0.5, min = 0.3, max = 0.85, step = 0.05 }

-- tag id → state
local kind, view, width, count = {}, {}, {}, {}

-- Pure: the scroll tree for n columns with column `at` (0-based) in view.
function M.strip(n, at, w)
    local root = { gaps = M.gaps, layout_dir = "row", label = "scroll", children = {} }
    if n == 0 then return root end
    at = math.max(0, math.min(at or 0, n - 1))
    w = (n == 1) and 1 or (w or M.WIDTH.default)
    local rest = n > 1 and (1 - w) / (n - 1) or 0
    for i = 0, n - 1 do
        root.children[i + 1] = {
            traversal_index = i,
            gaps = M.gaps,
            label = "scroll.col",
            size_proportion = (i == at) and w or rest,
            children = {},
        }
    end
    return root
end

-- Pure: where the view goes after the window count changed from `before` to `n`.
-- Pinnacle appends a new window to the end, so a grown strip shows the newcomer.
function M.follow(before, n, at)
    if n > (before or 0) then return n - 1 end
    return math.max(0, math.min(at or 0, n - 1))
end

local dwindle
function M.kind(tag)
    return kind[tag.id] or M.DEFAULT[tag:name()] or "dwindle"
end

function M.cycle(tag)
    local now = M.kind(tag)
    for i, k in ipairs(M.KINDS) do
        if k == now then kind[tag.id] = M.KINDS[i % #M.KINDS + 1] end
    end
    return kind[tag.id]
end

function M.set_view(tag, at) view[tag.id] = at end
function M.view(tag) return view[tag.id] or 0 end

function M.grow(tag, by)
    local w = (width[tag.id] or M.WIDTH.default) + by
    width[tag.id] = math.max(M.WIDTH.min, math.min(M.WIDTH.max, w))
end

function M.tablet(n, portrait)
    return require("tablet").tree(n, portrait, M.gaps)
end

-- Layout.manage callback body.
function M.layout(args)
    local tag = args.tags[1]
    if not tag then return { root_node = {}, tree_id = 0 } end
    dwindle = dwindle or require("pinnacle.layout").builtin.dwindle({ outer_gaps = M.gaps, inner_gaps = M.gaps })
    local n = args.window_count
    local tablet = require("tablet")
    if tablet.applies(args.output) then
        local size = args.output:logical_size()
        local portrait = size ~= nil and size.height > size.width
        return { root_node = M.tablet(n, portrait), tree_id = 100000 + tag.id * 2 + (portrait and 1 or 0) }
    end
    local k = M.kind(tag)
    -- one tree per tag and kind, so Pinnacle remembers resized tiles for each
    local tree_id = tag.id * 2 + (k == "scroll" and 1 or 0) + 1
    if k == "scroll" then
        view[tag.id] = M.follow(count[tag.id], n, view[tag.id])
        count[tag.id] = n
        return { root_node = M.strip(n, view[tag.id], width[tag.id]), tree_id = tree_id }
    end
    count[tag.id] = n
    return { root_node = dwindle:layout(n), tree_id = tree_id }
end

return M
