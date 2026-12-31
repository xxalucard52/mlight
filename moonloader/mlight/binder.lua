-- mlight: local dependencies in this script's Lua state.
do
    local dir = getWorkingDirectory() .. '\\mlight\\'
    package.path = package.path .. ';' .. dir .. 'lib\\?.lua;' .. dir .. '?.lua'
    package.cpath = package.cpath .. ';' .. dir .. 'lib\\?.dll'
end
script_name('binder')
script_author('n3sh')
script_version('2.1')

local imgui    = require 'mimgui'
local vkeys    = require 'vkeys'
local encoding = require 'encoding'
local json     = require 'dkjson'
local ffi      = require 'ffi'
local bit      = require 'bit'

encoding.default = 'CP1251'
local u8 = encoding.UTF8
-- imgui хранит строки в UTF-8, а SAMP-чат ждёт CP1251 → конвертируем перед отправкой
local function cp(s) return u8:decode(s) end

local resX, resY = getScreenResolution()
local tag = '{00BFFF}[Binder]{FFFFFF} '

local CFG_DIR  = getWorkingDirectory() .. '\\config\\'
local CFG_PATH = CFG_DIR .. 'binder.json'

local ALT, CTRL, SHIFT = 0x12, 0x11, 0x10
-- чистые модификаторы нельзя назначать как основную клавишу
local MOD_KEYS = {
    [0x10] = true, [0x11] = true, [0x12] = true,
    [0xA0] = true, [0xA1] = true, [0xA2] = true, [0xA3] = true, [0xA4] = true, [0xA5] = true,
}

------------------------------------------------------------------- данные --
local binder = { enabled = true, binds = {} }

local function defaultBinds()
    return {
        { name = 'Пробив (id + time)', key = 0, mods = 0, text = '/id $myid$\n/time', delay = 500, active = true, ignoreChat = true },
        { name = 'Аптечка',  key = 0x05, mods = 0, text = '/dr 3',     delay = 300, active = true, ignoreChat = true },
        { name = 'Анимация', key = 0x06, mods = 0, text = '/anim 124', delay = 300, active = true, ignoreChat = true },
    }
end

local function normalizeBind(b)
    return {
        name       = tostring(b.name or ''),
        key        = tonumber(b.key) or 0,
        mods       = tonumber(b.mods) or 0,
        text       = tostring(b.text or ''),
        delay      = math.max(0, math.floor(tonumber(b.delay) or 300)),
        active     = (b.active ~= false),
        ignoreChat = (b.ignoreChat ~= false),
    }
end

local function saveBinds()
    if not doesDirectoryExist(CFG_DIR) then createDirectory(CFG_DIR) end
    local f = io.open(CFG_PATH, 'w')
    if not f then return end
    f:write(json.encode(binder, { indent = true }))
    f:close()
end

local function loadBinds()
    if not doesFileExist(CFG_PATH) then
        binder.binds = defaultBinds()
        saveBinds()
        return
    end
    local f = io.open(CFG_PATH, 'r')
    if not f then binder.binds = defaultBinds() return end
    local raw = f:read('*a'); f:close()
    local data = raw and json.decode(raw) or nil
    if type(data) == 'table' and type(data.binds) == 'table' then
        binder.enabled = (data.enabled ~= false)
        binder.binds = {}
        for _, b in ipairs(data.binds) do
            binder.binds[#binder.binds + 1] = normalizeBind(b)
        end
    else
        binder.binds = defaultBinds()
    end
end

--------------------------------------------------------------- выполнение --
local function splitLines(text)
    local lines = {}
    for raw in (text .. '\n'):gmatch('(.-)\r?\n') do
        local line = raw:match('^%s*(.-)%s*$')
        if line ~= '' then lines[#lines + 1] = line end
    end
    return lines
end

-- Подстановка переменных в момент отправки: $myid$ $nick$ $time$ $date$
local function resolveVars(s)
    return (s:gsub('%$(%w+)%$', function(name)
        name = name:lower()
        if name == 'myid' or name == 'id' then
            local ok, id = sampGetPlayerIdByCharHandle(playerPed)
            return ok and tostring(id) or '0'
        elseif name == 'nick' or name == 'name' or name == 'myname' then
            local ok, id = sampGetPlayerIdByCharHandle(playerPed)
            return (ok and sampGetPlayerNickname(id)) or ''
        elseif name == 'time' then
            return os.date('%H:%M:%S')
        elseif name == 'date' then
            return os.date('%d.%m.%Y')
        end
        return '$' .. name .. '$'  -- неизвестная — оставляем как есть
    end))
end

-- Отправка одной строки — как будто игрок сам её ввёл и нажал Enter.
-- ВАЖНО: команды шлём через sampProcessChatInput, а НЕ sampSendChat. Иначе
-- клиентские команды других скриптов (например /de, /m4 из fastgun.lua,
-- зарегистрированные через sampRegisterChatCommand) не срабатывают: sampSendChat
-- уходит сразу на сервер в обход клиентских обработчиков. ProcessChatInput же
-- прогоняет строку через клиентский диспетчер, поэтому работают и клиентские,
-- и серверные команды, и обычный текст — и ничего не дублируется.
-- Пустую строку шлём через sampSendChat('') (ProcessChatInput пустое игнорирует).
local function sendLine(text)
    if text == '' then
        sampSendChat('')
    else
        sampProcessChatInput(text)
    end
end

local function runBind(b)
    local lines = splitLines(b.text)
    lua_thread.create(function()
        if #lines == 0 then
            sendLine('')   -- пустой бинд -> отправляем пустое сообщение
            return
        end
        for i, line in ipairs(lines) do
            -- cp(): UTF-8 (из imgui) -> CP1251, затем подстановка переменных ($myid$ и т.п.)
            sendLine(resolveVars(cp(line)))
            if i < #lines then wait(b.delay > 0 and b.delay or 1) end
        end
    end)
end

------------------------------------------------------------- клавиши/ярлык --
local function curMods()
    local m = 0
    if isKeyDown(ALT)   then m = m + 1 end
    if isKeyDown(CTRL)  then m = m + 2 end
    if isKeyDown(SHIFT) then m = m + 4 end
    return m
end

local function modsMatch(m)
    return isKeyDown(ALT)   == (bit.band(m, 1) ~= 0)
       and isKeyDown(CTRL)  == (bit.band(m, 2) ~= 0)
       and isKeyDown(SHIFT) == (bit.band(m, 4) ~= 0)
end

local function keyLabel(key, mods)
    if not key or key <= 0 then return 'не задана' end
    local p = {}
    if bit.band(mods, 1) ~= 0 then p[#p + 1] = 'ALT' end
    if bit.band(mods, 2) ~= 0 then p[#p + 1] = 'CTRL' end
    if bit.band(mods, 4) ~= 0 then p[#p + 1] = 'SHIFT' end
    p[#p + 1] = vkeys.id_to_name(key) or string.format('0x%02X', key)
    return table.concat(p, ' + ')
end

local function firstLine(s)
    local l = s:match('([^\r\n]*)') or ''
    if #l > 34 then l = l:sub(1, 34) .. '...' end
    return l
end

----------------------------------------------------------------- состояние --
local winOpen   = imgui.new.bool(false)
local enabledRef = imgui.new.bool(true)
local capturing = false            -- ждём нажатие клавиши для редактора
local deleteIdx = nil              -- отложенное удаление бинда из списка
local cooldown  = {}               -- анти-дребезг: время последнего срабатывания по биндам

-- редактор: idx = nil (закрыт), 0 (новый), >0 (правим binder.binds[idx])
local edit = { idx = nil, key = 0, mods = 0 }
local eb = {
    name       = imgui.new.char[64](),
    text       = imgui.new.char[1024](),
    delay      = imgui.new.int(300),
    active     = imgui.new.bool(true),
    ignoreChat = imgui.new.bool(true),
}

local function openEditor(idx)
    edit.idx = idx
    capturing = false
    local b = (idx and idx > 0) and binder.binds[idx] or nil
    if b then
        imgui.StrCopy(eb.name, b.name)
        imgui.StrCopy(eb.text, b.text)
        eb.delay[0]      = b.delay
        eb.active[0]     = b.active
        eb.ignoreChat[0] = b.ignoreChat
        edit.key, edit.mods = b.key, b.mods
    else
        imgui.StrCopy(eb.name, '')
        imgui.StrCopy(eb.text, '')
        eb.delay[0]      = 300
        eb.active[0]     = true
        eb.ignoreChat[0] = true
        edit.key, edit.mods = 0, 0
    end
end

local function saveEditor()
    local b = normalizeBind({
        name       = ffi.string(eb.name),
        text       = ffi.string(eb.text),
        key        = edit.key,
        mods       = edit.mods,
        delay      = eb.delay[0],
        active     = eb.active[0],
        ignoreChat = eb.ignoreChat[0],
    })
    if b.name == '' then b.name = firstLine(b.text):gsub('%s+$', '') end
    if b.name == '' then b.name = '(пустое сообщение)' end
    if edit.idx == 0 then
        binder.binds[#binder.binds + 1] = b
    elseif binder.binds[edit.idx] then
        binder.binds[edit.idx] = b
    end
    saveBinds()
    edit.idx = nil
    capturing = false
end

local function handleCapture()
    if not capturing then return end
    if not winOpen[0] or edit.idx == nil then capturing = false return end
    if wasKeyPressed(vkeys.VK_ESCAPE) then
        edit.key, edit.mods = 0, 0
        capturing = false
        return
    end
    for code = 3, 254 do
        if not MOD_KEYS[code] and wasKeyPressed(code) then
            edit.key  = code
            edit.mods = curMods()
            capturing = false
            return
        end
    end
end

------------------------------------------------------------------- стиль UI --
imgui.OnInitialize(function()
    imgui.GetIO().IniFilename = nil
    local s = imgui.GetStyle()
    s.WindowRounding = 9; s.FrameRounding = 6; s.GrabRounding = 6; s.PopupRounding = 6
    s.ChildRounding = 6
    s.WindowBorderSize = 0
    s.WindowPadding = imgui.ImVec2(14, 12)
    s.FramePadding  = imgui.ImVec2(8, 4)
    s.ItemSpacing   = imgui.ImVec2(8, 8)
    s.GrabMinSize = 8
    s.WindowTitleAlign = imgui.ImVec2(0.5, 0.5)
    local c, C = s.Colors, imgui.Col
    c[C.WindowBg]       = imgui.ImVec4(0.085, 0.085, 0.10, 0.99)
    c[C.ChildBg]        = imgui.ImVec4(0.11, 0.11, 0.14, 0.60)
    c[C.PopupBg]        = imgui.ImVec4(0.10, 0.10, 0.13, 0.99)
    c[C.TitleBg]        = imgui.ImVec4(0.11, 0.11, 0.14, 1.0)
    c[C.TitleBgActive]  = imgui.ImVec4(0.13, 0.13, 0.17, 1.0)
    c[C.FrameBg]        = imgui.ImVec4(0.16, 0.16, 0.19, 1.0)
    c[C.FrameBgHovered] = imgui.ImVec4(0.21, 0.21, 0.25, 1.0)
    c[C.FrameBgActive]  = imgui.ImVec4(0.24, 0.24, 0.29, 1.0)
    c[C.Button]         = imgui.ImVec4(0.18, 0.18, 0.22, 1.0)
    c[C.ButtonHovered]  = imgui.ImVec4(0.24, 0.36, 0.55, 1.0)
    c[C.ButtonActive]   = imgui.ImVec4(0.26, 0.45, 0.70, 1.0)
    c[C.Header]         = imgui.ImVec4(0.22, 0.22, 0.28, 1.0)
    c[C.HeaderHovered]  = imgui.ImVec4(0.27, 0.27, 0.33, 1.0)
    c[C.CheckMark]      = imgui.ImVec4(0.26, 0.59, 0.98, 1.0)
    c[C.SliderGrab]     = imgui.ImVec4(0.26, 0.59, 0.98, 1.0)
    c[C.Text]           = imgui.ImVec4(0.92, 0.92, 0.92, 1.0)
    c[C.TextDisabled]   = imgui.ImVec4(0.46, 0.46, 0.51, 1.0)
    c[C.Separator]      = imgui.ImVec4(0.28, 0.28, 0.34, 0.9)
    c[C.Border]         = imgui.ImVec4(0, 0, 0, 0)
end)

-------------------------------------------------------------- хелперы UI --
local switchAnim = {}
local function vec(x, y) return imgui.ImVec2(x, y) end
local function vec4(r, g, b, a) return imgui.ImVec4(r, g, b, a or 1.0) end
local function lerp(a, b, t) return a + (b - a) * t end
local function u32(r, g, b, a) return imgui.ColorConvertFloat4ToU32(vec4(r, g, b, a)) end

local function toggleW() return imgui.GetFrameHeight() * 0.72 * 1.75 end

local function ToggleSwitch(id, ref)
    local dl  = imgui.GetWindowDrawList()
    local pos = imgui.GetCursorScreenPos()
    local fh  = imgui.GetFrameHeight()
    local h   = fh * 0.72
    local w   = h * 1.75
    local pressed = imgui.InvisibleButton(id, vec(w, fh))
    if pressed then ref[0] = not ref[0] end
    local oy = pos.y + (fh - h) * 0.5
    local r  = h * 0.5
    local goal = ref[0] and 1 or 0
    local t = switchAnim[id]; if t == nil then t = goal end
    t = t + (goal - t) * 0.25
    if math.abs(t - goal) < 0.001 then t = goal end
    switchAnim[id] = t
    local bg = u32(lerp(0.30, 0.26, t), lerp(0.30, 0.59, t), lerp(0.34, 0.98, t), 1.0)
    dl:AddRectFilled(vec(pos.x, oy), vec(pos.x + w, oy + h), bg, r)
    dl:AddCircleFilled(vec(lerp(pos.x + r, pos.x + w - r, t), oy + r), r - 2.0, u32(1, 1, 1, 1), 24)
    return pressed
end

local function coloredText(colvec, str)
    imgui.PushStyleColor(imgui.Col.Text, colvec)
    imgui.TextUnformatted(str)
    imgui.PopStyleColor()
end

local tmpActive = imgui.new.bool(false)
local COL_ON  = vec4(0.86, 0.90, 0.96, 1.0)
local COL_OFF = vec4(0.48, 0.48, 0.53, 1.0)
local COL_SUB = vec4(0.55, 0.57, 0.63, 1.0)

--------------------------------------------------------------- окно списка --
local function drawList()
    if imgui.Button('+  Добавить бинд', vec(-1, 0)) then openEditor(0) end
    imgui.Spacing()

    imgui.BeginChild('##list', vec(0, -34), true)
    if #binder.binds == 0 then
        coloredText(COL_SUB, 'Пока нет ни одного бинда.')
        coloredText(COL_SUB, 'Нажми "Добавить бинд", чтобы создать первый.')
    end
    for i, b in ipairs(binder.binds) do
        tmpActive[0] = b.active
        if ToggleSwitch('##act' .. i, tmpActive) then b.active = tmpActive[0]; saveBinds() end
        imgui.SameLine(0, 10)
        imgui.BeginGroup()
            coloredText(b.active and COL_ON or COL_OFF, b.name ~= '' and b.name or '(без названия)')
            coloredText(COL_SUB, '[' .. keyLabel(b.key, b.mods) .. ']   ' .. firstLine(b.text))
        imgui.EndGroup()
        imgui.SameLine()
        imgui.SetCursorPosX(imgui.GetWindowWidth() - 54 - 30 - 22)
        if imgui.Button('Изм.##e' .. i, vec(54, 0)) then openEditor(i) end
        imgui.SameLine(0, 6)
        if imgui.Button('X##d' .. i, vec(24, 0)) then deleteIdx = i end
        imgui.Separator()
    end
    imgui.EndChild()

    coloredText(COL_SUB, ('Биндов: %d   -   v2.1'):format(#binder.binds))
end

------------------------------------------------------------- окно редактора --
local function drawEditor()
    coloredText(COL_ON, edit.idx == 0 and 'Новый бинд' or 'Редактирование бинда')
    imgui.Separator()
    imgui.Spacing()

    imgui.Text('Название (необязательно):')
    imgui.SetNextItemWidth(-1)
    imgui.InputText('##name', eb.name, ffi.sizeof(eb.name))

    imgui.Text('Клавиша:')
    local lbl = capturing and 'Нажми клавишу...  (ESC — сброс)' or ('Клавиша: ' .. keyLabel(edit.key, edit.mods))
    if imgui.Button(lbl .. '##capture', vec(-1, 0)) then capturing = not capturing end
    if edit.key <= 0 and not capturing then
        coloredText(vec4(0.95, 0.70, 0.30, 1.0), 'Без клавиши бинд не будет срабатывать.')
    end

    imgui.Spacing()
    imgui.Text('Команды (по одной в строке):')
    imgui.InputTextMultiline('##text', eb.text, ffi.sizeof(eb.text), vec(-1, 96))
    coloredText(COL_SUB, 'Переменные: $myid$   $nick$   $time$   $date$')

    imgui.Text('Задержка между строками (мс):')
    imgui.SetNextItemWidth(140)
    if imgui.InputInt('##delay', eb.delay, 50) then
        if eb.delay[0] < 0 then eb.delay[0] = 0 end
        if eb.delay[0] > 60000 then eb.delay[0] = 60000 end
    end

    imgui.Spacing()
    imgui.Text('Активен')
    imgui.SameLine(); imgui.SetCursorPosX(imgui.GetWindowWidth() - toggleW() - 14)
    ToggleSwitch('##ed_active', eb.active)

    imgui.Text('Не срабатывать при открытом чате/диалоге')
    imgui.SameLine(); imgui.SetCursorPosX(imgui.GetWindowWidth() - toggleW() - 14)
    ToggleSwitch('##ed_ignore', eb.ignoreChat)

    imgui.Separator()
    imgui.Spacing()
    local half = (imgui.GetContentRegionAvail().x - 8) * 0.5
    if imgui.Button('Сохранить', vec(half, 0)) then saveEditor() end
    imgui.SameLine(0, 8)
    if imgui.Button('Отмена', vec(half, 0)) then edit.idx = nil; capturing = false end
    if edit.idx ~= 0 then
        if imgui.Button('Удалить этот бинд', vec(-1, 0)) then
            if binder.binds[edit.idx] then table.remove(binder.binds, edit.idx); saveBinds() end
            edit.idx = nil; capturing = false
        end
    end
end

----------------------------------------------------------------- рендер --
imgui.OnFrame(function() return winOpen[0] end, function(self)
    self.HideCursor = false
    enabledRef[0] = binder.enabled

    imgui.SetNextWindowPos(vec(resX / 2, resY / 2), imgui.Cond.FirstUseEver, vec(0.5, 0.5))
    imgui.SetNextWindowSize(vec(460, 540), imgui.Cond.FirstUseEver)
    imgui.SetNextWindowSizeConstraints(vec(420, 300), vec(700, 1000))
    imgui.Begin('Binder', winOpen, imgui.WindowFlags.NoCollapse)

    coloredText(COL_ON, 'Биндер')
    imgui.SameLine(); imgui.SetCursorPosX(imgui.GetWindowWidth() - toggleW() - 14)
    if ToggleSwitch('##enabled', enabledRef) then binder.enabled = enabledRef[0]; saveBinds() end
    imgui.Separator()
    imgui.Spacing()

    if edit.idx == nil then drawList() else drawEditor() end

    imgui.End()

    if deleteIdx then
        if binder.binds[deleteIdx] then table.remove(binder.binds, deleteIdx); saveBinds() end
        deleteIdx = nil
    end
end)

------------------------------------------------------------------- main --
function onScriptTerminate(s)
    if s == thisScript() then saveBinds() end
end

function main()
    while not isSampAvailable() do wait(100) end
    loadBinds()
    enabledRef[0] = binder.enabled

    sampRegisterChatCommand('bind',   function() winOpen[0] = not winOpen[0] end)
    sampRegisterChatCommand('binder', function() winOpen[0] = not winOpen[0] end)
    sampAddChatMessage(cp(tag .. 'Загружен. Меню биндов: {00BFFF}/bind'), -1)

    while true do
        wait(0)
        handleCapture()
        if binder.enabled and not winOpen[0] then
            local chatOpen = sampIsChatInputActive() or sampIsDialogActive()
            local now = os.clock()
            for _, b in ipairs(binder.binds) do
                if b.active and b.key and b.key > 0
                   and wasKeyPressed(b.key) and modsMatch(b.mods)
                   and not (b.ignoreChat and chatOpen)
                   and now - (cooldown[b] or 0) > 0.15 then   -- не чаще раза в 150 мс
                    cooldown[b] = now
                    runBind(b)
                end
            end
        end
    end
end
