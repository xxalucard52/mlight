script_name('ChatHideDeath')
script_author('you')

local sampev = require 'samp.events'

-- ================= НАСТРОЙКИ =================
-- Строки, которые прячутся всегда (ищется кусок текста, цветовые теги игнорируются).
local HIDE_ALWAYS = {
    'Вы были убиты игроком',
    'Время смерти',
    'Дата смерти',
}

-- Строки, которые прячутся только в течение window секунд после «Вы были убиты…».
-- Строка скрывается, если в ней есть ВСЕ части из набора.
local HIDE_AFTER_KILL = {
    window = 3,
    { 'Счастье:', 'счастливы на' },
}
-- =============================================

local debugOn = false

-- ---------- кодировки ----------
-- Чат SA-MP приходит в CP1251, а этот файл в UTF-8.
-- Поэтому каждый кусок текста ищем в обоих видах.
local function cp1251ToUtf8(str)
    return (str:gsub('[\128-\255]', function(ch)
        local b = ch:byte()
        local cp
        if b >= 0xC0 then cp = 0x410 + (b - 0xC0)
        elseif b == 0xA8 then cp = 0x401
        elseif b == 0xB8 then cp = 0x451
        else return '?' end
        return string.char(0xC0 + math.floor(cp / 64), 0x80 + cp % 64)
    end))
end

local function utf8ToCp1251(str)
    return (str:gsub('[\208\209][\128-\191]', function(ch)
        local b1, b2 = ch:byte(1, 2)
        local cp = (b1 - 0xC0) * 64 + (b2 - 0x80)
        if cp >= 0x410 and cp <= 0x44F then return string.char(0xC0 + cp - 0x410)
        elseif cp == 0x401 then return '\168'
        elseif cp == 0x451 then return '\184' end
        return ch
    end))
end

local function makePart(s) return { utf = s, cp = utf8ToCp1251(s) } end

local ALWAYS = {}
for i, s in ipairs(HIDE_ALWAYS) do ALWAYS[i] = makePart(s) end
local AFTER = { window = HIDE_AFTER_KILL.window }
for i, set in ipairs(HIDE_AFTER_KILL) do
    AFTER[i] = {}
    for j, s in ipairs(set) do AFTER[i][j] = makePart(s) end
end

local function matches(raw, conv, part)
    return raw:find(part.utf, 1, true) or raw:find(part.cp, 1, true) or conv:find(part.utf, 1, true)
end

local function hex(str)
    local t = {}
    for i = 1, math.min(#str, 48) do t[#t + 1] = string.format('%02X', str:byte(i)) end
    return table.concat(t, ' ')
end

local lastKill = -100

function sampev.onServerMessage(color, text)
    local raw = text:gsub('{%x%x%x%x%x%x}', '')         -- убираем цветовые теги
    local conv = cp1251ToUtf8(raw)
    if debugOn then print('[ChatHide] msg: ' .. hex(raw)) end

    for i, part in ipairs(ALWAYS) do
        if matches(raw, conv, part) then
            if i == 1 then lastKill = os.clock() end
            if debugOn then sampAddChatMessage('[ChatHide] hidden line (rule ' .. i .. ')', 0x66CCFF) end
            return false                                  -- не показывать в чате
        end
    end

    if os.clock() - lastKill < AFTER.window then
        for k, set in ipairs(AFTER) do
            local all = true
            for _, part in ipairs(set) do
                if not matches(raw, conv, part) then all = false break end
            end
            if all then
                if debugOn then sampAddChatMessage('[ChatHide] hidden line (after-kill ' .. k .. ')', 0x66CCFF) end
                return false
            end
        end
    end
end

function main()
    while not isSampAvailable() do wait(100) end
    -- отладка: /hidedebug. Пишет в чат, какие строки спрятаны, и в moonloader.log байты сообщений
    sampRegisterChatCommand('hidedebug', function()
        debugOn = not debugOn
        sampAddChatMessage('[ChatHide] debug ' .. (debugOn and 'ON' or 'OFF'), 0x66CCFF)
    end)
    wait(-1)
end
