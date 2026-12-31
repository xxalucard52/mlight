require 'lib.moonloader'
local sampev = require 'lib.samp.events'
local bit = require 'bit'

local TARGET_ALPHA = 0xB5

local function boostGangZoneColor(abgr)
    local bgr = bit.band(abgr, 0x00FFFFFF)
    return bit.bor(bit.lshift(TARGET_ALPHA, 24), bgr)
end

function sampev.onCreateGangZone(zoneId, squareStart, squareEnd, color)
    return {zoneId, squareStart, squareEnd, boostGangZoneColor(color)}
end

function sampev.onGangZoneFlash(zoneId, color)
    return {zoneId, boostGangZoneColor(color)}
end
