script_name('HideHUD')
script_author('you')

local sampev = require 'lib.samp.events'

local hiddenIds = {}

-- Зона скрытия: левый нижний угол (счётчик под радаром)
local zone = { x1 = 0, y1 = 405, x2 = 110, y2 = 448 }

local patterns = {
    '%d%d:%d%d:%d%d',                 -- время 23:22:00
    '%d%d:%d%d',                      -- время 23:22
    '%d%d[%.%-]%d%d[%.%-]%d%d%d%d',   -- дата 16.11.2026
    'MORDOR',
    'GTA SAMP',
    'SAMP',
    'ANDROID',
}

local function shouldHide(text)
    if not text or text == '' then return false end
    local up = tostring(text):gsub('~.-~', ''):upper()
    -- Keep the local Gang Wars timer from 2k24tablo.
    if up:match('^%s*TIME%s*:%s*%d%d?:%d%d%s*$') then return false end
    for _, p in ipairs(patterns) do
        if up:find(p) then return true end
    end
    return false
end

local function inZone(x, y)
    if not x or not y then return false end
    return x >= zone.x1 and x <= zone.x2 and y >= zone.y1 and y <= zone.y2
end

function sampev.onShowTextDraw(id, data)
    if shouldHide(data.text) or inZone(data.position.x, data.position.y) then
        hiddenIds[id] = true
        return false
    end
    hiddenIds[id] = nil
end

function sampev.onTextDrawSetString(id, text)
    if hiddenIds[id] then return false end
    if shouldHide(text) then
        hiddenIds[id] = true
        return false
    end
end

function main()
    while not isSampAvailable() do wait(100) end

    -- страховка: удаляем то, что успело появиться
    while true do
        wait(300)
        for id = 0, 2303 do
            if sampTextdrawIsExists(id) then
                local hide = hiddenIds[id]
                if not hide then
                    local ok, x, y = pcall(sampTextdrawGetPos, id)
                    hide = shouldHide(sampTextdrawGetString(id)) or (ok and inZone(tonumber(x), tonumber(y)))
                end
                if hide then
                    hiddenIds[id] = true
                    sampTextdrawDelete(id)
                end
            end
        end
    end
end
