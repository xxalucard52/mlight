-- mlight: local dependencies in this script's Lua state.
do
    local dir = getWorkingDirectory() .. '\\mlight\\'
    package.path = package.path .. ';' .. dir .. 'lib\\?.lua;' .. dir .. '?.lua'
    package.cpath = package.cpath .. ';' .. dir .. 'lib\\?.dll'
end
script_name("AutoSkate")
script_author("you")

local sampev = require 'samp.events'
local encoding = require 'encoding'
encoding.default = 'CP1251'
local u8 = encoding.UTF8

-- ===== НАСТРОЙКИ =====
local DELAY   = 150    -- задержка перед нажатием, мс
local TIMEOUT = 4      -- через сколько секунд сбросить, если что-то пошло не так

-- пропускаем предметы, в названии которых есть одно из этих слов (версии "на спину")
local EXCLUDE = { "спина", "Спина", "СПИНА", "спину", "Спину" }

-- команда -> какие слова искать в названии предмета
local ITEMS = {
    sk = { "Скейт", "скейт", "СКЕЙТ" },       -- /sk  скейтборд
    sb = { "Сноуборд", "сноуборд", "СНОУБОРД" }, -- /sb  сноуборд
}
-- =====================

local state = 0 -- 0 = ждём, 1 = ждём инвентарь, 2 = ждём меню предмета
local deadline = 0
local current = nil -- список слов текущего предмета

-- убираем цветовые коды и переводим CP1251 -> UTF-8
local function clean(s)
    s = s:gsub("{%x%x%x%x%x%x}", "")
    return u8(s)
end

local function hasAny(line, list)
    for _, w in ipairs(list) do
        if line:find(w, 1, true) then return true end
    end
    return false
end

local function isTarget(line)
    return current ~= nil and hasAny(line, current) and not hasAny(line, EXCLUDE)
end

local function isUse(line)
    return line:find("Использовать", 1, true) ~= nil
end

-- ищем индекс строки в диалоге по условию (учитывает style 5 - TABLIST_HEADERS)
local function findLine(text, style, matcher)
    local i = 0
    local first = true
    for line in (text .. "\n"):gmatch("(.-)\r?\n") do
        if not (style == 5 and first) then
            if matcher(clean(line)) then
                return i
            end
            i = i + 1
        end
        first = false
    end
    return nil
end

local function start(words)
    if state ~= 0 then return end
    current = words
    state = 1
    deadline = os.clock() + TIMEOUT
    sampSendChat("/inv")
end

function main()
    while not isSampAvailable() do wait(100) end

    for cmd, words in pairs(ITEMS) do
        sampRegisterChatCommand(cmd, function() start(words) end)
    end

    while true do
        wait(0)
        if state ~= 0 and os.clock() > deadline then
            state = 0
        end
    end
end

function sampev.onShowDialog(id, style, title, button1, button2, text)
    if state == 0 then return end

    local t = clean(title)

    -- 1 этап: инвентарь, ищем нужный предмет (без пометки "спина")
    if state == 1 and t:find("Инвентарь", 1, true) then
        local index = findLine(text, style, isTarget)
        lua_thread.create(function()
            wait(DELAY)
            if index then
                state = 2
                deadline = os.clock() + TIMEOUT
                sampSendDialogResponse(id, 1, index, "")
            else
                sampSendDialogResponse(id, 0, 0, "") -- подходящего предмета нет, закрываем
                state = 0
            end
        end)
        return false -- диалог не показываем
    end

    -- 2 этап: меню предмета, жмём "Использовать"
    if state == 2 and t:find("Слот предмета", 1, true) then
        local index = findLine(text, style, isUse) or 0
        lua_thread.create(function()
            wait(DELAY)
            sampSendDialogResponse(id, 1, index, "")
            state = 0
        end)
        return false
    end
end
