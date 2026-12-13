-- Where the sun is, and which wallpaper of a brightness-sorted set that means.
-- Pure (no Pinnacle), so scripts/tests/test_pinnacle_look.lua loads it.
-- Spec: docs/superpowers/specs/2026-12-04-pinnacle-look-design.md, "Phase 1".
local M = {}

local rad, deg = math.pi / 180, 180 / math.pi
local function wrap(x, m) return x - m * math.floor(x / m) end

-- NOAA's low-precision solar position (good to ~0.5°, plenty for picking a picture).
-- t: unix seconds; lat/lon: degrees, east positive. Returns elevation, the day's
-- noon elevation (both degrees) and whether the sun is rising (before solar noon).
function M.position(t, lat, lon)
    local n = t / 86400 + 2440587.5 - 2451545.0
    local L = wrap(280.460 + 0.9856474 * n, 360)
    local g = wrap(357.528 + 0.9856003 * n, 360) * rad
    local lambda = (L + 1.915 * math.sin(g) + 0.020 * math.sin(2 * g)) * rad
    local eps = (23.439 - 0.0000004 * n) * rad
    local ra = math.atan(math.cos(eps) * math.sin(lambda), math.cos(lambda)) * deg
    local dec = math.asin(math.sin(eps) * math.sin(lambda))
    local gmst = wrap(18.697374558 + 24.06570982441908 * n, 24)
    local ha = wrap(gmst * 15 + lon - ra + 180, 360) - 180 -- hour angle, -180..180
    local phi = lat * rad
    local el = math.asin(math.sin(phi) * math.sin(dec) + math.cos(phi) * math.cos(dec) * math.cos(ha * rad)) * deg
    local noon = 90 - math.abs(lat - dec * deg)
    return el, noon, ha < 0
end

local NEW_MOON, MONTH = 947182440, 29.530588853 * 86400 -- 2000-01-06 18:14 UTC

-- Moon phase: 0 new, 0.25 first quarter, 0.5 full. The mean month, good to half a day.
function M.moon(t)
    return wrap(t - NEW_MOON, MONTH) / MONTH
end

M.DUSK = -6 -- civil twilight: below this it's night

-- 0 from civil dusk to civil dawn, 1 at solar noon. Measured against today's noon
-- height, so noon always reaches 1 and dawn and dusk follow the seasons.
function M.fraction(t, lat, lon)
    local el, noon, rising = M.position(t, lat, lon)
    local span = noon - M.DUSK
    if span <= 0 then return 0, rising end -- polar night
    return math.max(0, math.min(1, (el - M.DUSK) / span)), rising
end

-- "light" from sunrise to sunset, else "dark" (-0.83°: the disc's top edge, refracted).
function M.mode_at(t, lat, lon)
    return M.position(t, lat, lon) > -0.83 and "light" or "dark"
end

-- Index (1..n, darkest first) for fraction f.
function M.index(f, n)
    if n < 1 then return nil end
    return 1 + math.floor(f * (n - 1) + 0.5)
end

-- Picks for a set of n pictures. Returns { left, right, lone }:
--   left: the pick; right: its neighbour in the direction the day moves;
--   lone: for a desktop down to one monitor, neither of the pair, nearest by brightness.
function M.picks(f, rising, n)
    local i = M.index(f, n)
    if not i then return {} end
    local step = rising and 1 or -1
    local j = i + step
    if j < 1 or j > n then j = i - step end
    if j < 1 or j > n then j = i end
    local lone = i
    if n >= 3 then
        -- outward from the pair, the day's direction first
        local lo, hi = math.min(i, j), math.max(i, j)
        local ahead, behind = rising and hi + 1 or lo - 1, rising and lo - 1 or hi + 1
        if ahead >= 1 and ahead <= n then lone = ahead
        elseif behind >= 1 and behind <= n then lone = behind end
    end
    return { left = i, right = j, lone = lone }
end

-- Today's windows for the pick (the left/only monitor): { {index, from, to}, ... }
-- in time order, sampled each minute from day_start (unix seconds, local midnight).
function M.schedule(day_start, lat, lon, n, which)
    which = which or "left"
    local out, cur = {}, nil
    for m = 0, 1439 do
        local t = day_start + m * 60
        local f, rising = M.fraction(t, lat, lon)
        local idx = M.picks(f, rising, n)[which]
        if not cur or cur.index ~= idx then
            if cur then cur.to = t end
            cur = { index = idx, from = t }
            out[#out + 1] = cur
        end
    end
    if cur then cur.to = day_start + 1440 * 60 end
    return out
end

-- ~/.config/waybar/weather_location.json → lat, lon, name of USE_LOCATION (or nil).
-- The file is weather.py's json.dumps(indent=2); no JSON library in the config.
function M.location(json)
    if type(json) ~= "string" then return nil end
    local use = json:match('"USE_LOCATION"%s*:%s*"(.-)"')
    if not use then return nil end
    for obj in json:gmatch("{[^{}]*}") do
        local name = obj:match('"name"%s*:%s*"(.-)"')
        if name == use then
            local lat = tonumber(obj:match('"lat"%s*:%s*(-?[%d%.eE+-]+)'))
            local lon = tonumber(obj:match('"lon"%s*:%s*(-?[%d%.eE+-]+)'))
            if lat and lon then return lat, lon, name end
        end
    end
    return nil
end

return M
