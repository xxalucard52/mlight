local function sendChat1251(text, color)
    sampAddChatMessage(require('encoding').UTF8:decode(text, 'CP1251'), color)
end
-- mlight: local dependencies in this script's Lua state.
do
    local dir = getWorkingDirectory() .. '\\mlight\\'
    package.path = package.path .. ';' .. dir .. 'lib\\?.lua;' .. dir .. '?.lua'
    package.cpath = package.cpath .. ';' .. dir .. 'lib\\?.dll'
end
local sampev = require('lib.samp.events')
local inicfg = require('inicfg')

local ini = inicfg.load({cfg = {acsrem = false, acsremme = false}}, 'acsremove.ini')

local acsrem = ini.cfg.acsrem
local acsremme = ini.cfg.acsremme

function main()
    while not isSampAvailable() do wait(0) end
    
    sampRegisterChatCommand('acsrem', function()
        acsrem = not acsrem
        sendChat1251('Аксессуары ' .. (acsrem and 'от' or 'в') ..'ключены у всех игроков', -1)
        if acsrem then
            for k, v in ipairs(getAllChars()) do
                local res, id = sampGetPlayerIdByCharHandle(v)
                if v ~= 1 and res and not sampIsPlayerNpc(id) then
                    deleteAllAcs(id)
                end
            end
        else
            sendChat1251('Требуется перезагрузка зоны стрима (войдите в интерьер и выйдите)', -1)
        end
        ini.cfg.acsrem = acsrem
        inicfg.save(ini, 'acsremove.ini')
    end)

    sampRegisterChatCommand('delacs', function()
        acsremme = not acsremme
        sendChat1251('Ваши аксессуары ' .. (acsremme and 'от' or 'в') ..'ключены', -1)
        if acsremme then
            deleteAllAcs(select(2, sampGetPlayerIdByCharHandle(1)))
        else
            sendChat1251('Требуется снять и заново надеть все аксессуары', -1)
        end
        ini.cfg.acsremme = acsremme
        inicfg.save(ini, 'acsremove.ini')
    end)

    wait(-1)
end

function sampev.onSetPlayerAttachedObject(id, index, create, object)
    local myId = select(2, sampGetPlayerIdByCharHandle(1))
    if ((id == myId and acsremme) or (id ~= myId and acsrem)) and create then
        return false
    end
end

function onReceivePacket(id, bs) 
    if id == 220 then
        raknetBitStreamIgnoreBits(bs, 8)
        local type = raknetBitStreamReadInt8(bs)
        if type == 155 then
            local playerId = raknetBitStreamReadInt16(bs)
            local index = raknetBitStreamReadInt32(bs)
            local create = raknetBitStreamReadBool(bs)
            local myId = select(2, sampGetPlayerIdByCharHandle(1))
            if ((playerId == myId and acsremme) or (playerId ~= myId and acsrem)) and create then
                return false
            end
        end
    end
end

function deleteAllAcs(id)
    local bs = raknetNewBitStream()
    for i = 0, 7 do
        raknetBitStreamWriteInt16(bs, id)
        raknetBitStreamWriteInt32(bs, i)
        raknetBitStreamWriteBool(bs, false)
        raknetEmulRpcReceiveBitStream(113, bs)
        raknetResetBitStream(bs)

        raknetBitStreamWriteInt8(bs, 155)
        raknetBitStreamWriteInt16(bs, id)
        raknetBitStreamWriteInt32(bs, i)
        raknetBitStreamWriteBool(bs, false)
        raknetEmulPacketReceiveBitStream(220, bs)
        raknetResetBitStream(bs)
    end
    raknetDeleteBitStream(bs)
end
