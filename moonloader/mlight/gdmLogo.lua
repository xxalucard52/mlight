-- mlight: local dependencies in this script's Lua state.
do
    local dir = getWorkingDirectory() .. '\\mlight\\'
    package.path = package.path .. ';' .. dir .. 'lib\\?.lua;' .. dir .. '?.lua'
    package.cpath = package.cpath .. ';' .. dir .. 'lib\\?.dll'
end
script_name('gdmLogo')
script_author('custom')

require 'lib.moonloader'
require 'lib.sampfuncs'
local inicfg = require 'lib.inicfg'

local POS_X = 547.0
local POS_Y = 30.0
local LINE_H = 6.0
local CLOCK_CONFIG = 'gdmLogo_clock.ini'
local offset = 0

local function valid_offset(value)
    return type(value) == 'number' and math.abs(value) <= 86400 and value % 1 == 0
end

local function clock_command(args)
    local input = (args or ''):match('^%s*(.-)%s*$')
    local status = ''
    if input ~= '' then
        local value = tonumber(input:match('^([+-]?%d+)$') or '')
        if not valid_offset(value) then
            sampAddChatMessage('[gdmLogo] /gdmtime +10 | -10 | 0  (seconds)', -1)
            return
        end
        offset = value
        local ok, saved = pcall(inicfg.save, {clock = {seconds = offset}}, CLOCK_CONFIG)
        if not ok or not saved then status = ' (not saved)' end
    end
    local now = os.time()
    sampAddChatMessage(('[gdmLogo] PC %s | HUD %s | %+d s%s'):format(
        os.date('%H:%M:%S', now), os.date('%H:%M:%S', now + offset), offset, status), -1)
end

-- Use GTA text so HideHUD can still filter server textdraws independently.
local labels = {
    { x = POS_X,        y = POS_Y,          text = 'MORDOR' },
    { x = POS_X + 32.0, y = POS_Y,          text = 'DEATHMATCH' },
    { x = POS_X,        y = POS_Y + LINE_H, format = '%Y-%m-%d' },
    { x = POS_X + 41.0, y = POS_Y + LINE_H, format = '%H:%M' }
}

local function update_labels(now)
    for _, label in ipairs(labels) do
        local text = label.format and os.date(label.format, now) or label.text
        if not label.key then
            label.key = setFreeGxtEntry(text)
        elseif text ~= label.text then
            setGxtEntry(label.key, text)
        end
        label.text = text
    end
end

local function draw_label(label)
    setTextFont(1)
    setTextScale(0.19, 0.65)
    setTextColour(255, 255, 255, 255)
    setTextProportional(true)
    setTextCentre(false)
    setTextRightJustify(false)
    setTextJustify(false)
    setTextWrapx(640.0)
    setTextBackground(false)
    setTextDropshadow(2, 0, 0, 0, 180)
    setTextEdge(1, 0, 0, 0, 200)
    displayText(label.x, label.y, label.key)
end

function main()
    repeat wait(100) until isSampAvailable()
    local ok, cfg = pcall(inicfg.load, {}, CLOCK_CONFIG)
    if ok and cfg and type(cfg.clock) == 'table' and valid_offset(cfg.clock.seconds) then
        offset = cfg.clock.seconds
    end
    sampRegisterChatCommand('gdmtime', clock_command)
    local last_second
    while true do
        wait(0)
        if isSampAvailable() and sampGetGamestate() == 3
            and not isPauseMenuActive() and not sampIsScoreboardOpen() then
            local now = os.time() + offset
            if now ~= last_second then
                update_labels(now)
                last_second = now
            end
            useRenderCommands(true)
            for _, label in ipairs(labels) do
                draw_label(label)
            end
        end
    end
end

function onScriptTerminate(script, quitGame)
    if script == thisScript() and not quitGame then
        for _, label in ipairs(labels) do
            if label.key then clearGxtEntry(label.key) end
        end
    end
end
