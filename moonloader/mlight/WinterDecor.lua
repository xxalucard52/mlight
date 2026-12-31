local function sendChat1251(text, color)
    sampAddChatMessage(require('encoding').UTF8:decode(text, 'CP1251'), color)
end
script_name('Mordor - Winter Decor')
script_version('2.0')

-- Combines HideVenok with remove_balls v1.1 by Antigravity.
require 'lib.moonloader'

-- MoonLoader 0.26+ / SAMPFUNCS / SAMP.Lua. UTF-8 source, Windows-1251 chat.
-- This is the model from Mordor SAMP.ide, not a server object number.
local MODEL = 6611 -- mrp_venokbig
-- These three models stay disabled independently of /venok.
local remove = {
    [6606] = true, -- mrp_girlandasmall
    [6609] = true, -- mrp_sharilk
    [6610] = true  -- mrp_sugrobtall
}
local hide = true
local blocked, hidden = {}, {}
local eventsOK, events = pcall(require, 'samp.events')

local function say(text)
    sendChat1251('{FFDE61}[Venok] {FFFFFF}' .. text, -1)
end

-- Keep only coordinates for the nearest-object readout. SA-MP can reuse IDs.
if eventsOK then
    function events.onCreateObject(id, data)
        blocked[id] = nil
        if remove[data.modelId] then return false end
        if hide and data.modelId == MODEL then
            local p = data.position
            blocked[id] = {x = p.x, y = p.y, z = p.z}
            return false -- also prevents the model's embedded lights from spawning
        end
    end

    function events.onDestroyObject(id)
        blocked[id] = nil
    end

    local function clearStream()
        blocked = {}
    end
    events.onInitGame = clearStream
    events.onConnectionClosed = clearStream
    events.onConnectionLost = clearStream
else
    print('SAMP.Lua unavailable, using visibility only: ' .. tostring(events))
end

local function isWreath(h)
    return doesObjectExist(h) and getObjectModel(h) == MODEL
end

-- One pass handles existing objects after reload and local spawns.
-- Preserve remove_balls behavior for its three models only.
local function scan()
    local current = {}
    for _, h in pairs(getAllObjects()) do
        if doesObjectExist(h) then
            local model = getObjectModel(h)
            if remove[model] then
                deleteObject(h)
            elseif hide and model == MODEL then
                setObjectVisible(h, false)
                current[h] = true
            end
        end
    end
    hidden = current
end

local function restore()
    for h in pairs(hidden) do
        if isWreath(h) then setObjectVisible(h, true) end
    end
    hidden = {}
end

local function identify()
    say('ID модели: 6611 (mrp_venokbig).')
    if not sampIsLocalPlayerSpawned() then return end
    local x, y, z = getCharCoordinates(PLAYER_PED)
    local nearest, best
    local function check(id, ox, oy, oz)
        local d = (x - ox)^2 + (y - oy)^2 + (z - oz)^2
        if not best or d < best then
            nearest, best = id, d
        end
    end
    for id, p in pairs(blocked) do
        check(id, p.x, p.y, p.z)
    end
    for _, h in pairs(getAllObjects()) do
        if isWreath(h) then
            local ok, ox, oy, oz = getObjectCoordinates(h)
            if ok then
                local id = sampGetObjectSampIdByHandle(h)
                if id and id >= 0 and id < 65535 then check(id, ox, oy, oz) end
            end
        end
    end
    if nearest then
        say(('Ближайший венок: SA-MP ID %d, до центра %.1f м.'):format(nearest, math.sqrt(best)))
    else
        say('В зоне загрузки нет венков с известным SA-MP ID.')
    end
end

local function command(arg)
    arg = (arg or ''):lower():match('^%s*(.-)%s*$')
    if arg == 'id' then return identify() end
    if arg ~= '' and arg ~= 'hide' and arg ~= 'show' then
        return say('/venok | /venok id | /venok hide | /venok show')
    end
    if arg == '' then hide = not hide else hide = arg == 'hide' end
    if hide then
        scan()
        say('Скрытие венков 6611 включено. Если осталось свечение, перезайди на сервер.')
    else
        restore()
        say('Венки 6611 включены. Модели 6606, 6609 и 6610 по-прежнему убраны.')
        if next(blocked) then say('Чтобы вернуть пропущенные венки, отъедь и вернись или перезайди на сервер.') end
    end
end

function main()
    if not isSampLoaded() or not isSampfuncsLoaded() then return end
    while not isSampAvailable() do wait(200) end
    sampRegisterChatCommand('venok', command)
    scan()
    if not eventsOK then
        say('Нет SAMP.Lua. Венки скрыты, но свечение может остаться.')
    end
    while true do
        wait(200)
        if isSampAvailable() then scan() end
    end
end

function onExitScript(quitGame)
    if not quitGame and next(hidden) then restore() end
end
