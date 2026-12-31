-- mlight: local dependencies in this script's Lua state.
do
    local dir = getWorkingDirectory() .. '\\mlight\\'
    package.path = package.path .. ';' .. dir .. 'lib\\?.lua;' .. dir .. '?.lua'
    package.cpath = package.cpath .. ';' .. dir .. 'lib\\?.dll'
end
script_name("Damage Informer")
script_author("sqowka & customized")
script_description("Всплывающий урон (-18.8) на теле + красное HP цели + 2D-список урона. Рендер через TextDraw'ы GTA/SA-MP")
script_version('6.0')

local sampev   = require 'lib.samp.events'
local json     = (function()
    local ok, lib = pcall(require, 'json')
    if ok and type(lib) == 'table' and lib.decode then return lib end
    return { decode = function(str) local r = decodeJson(str); if r == nil then error('json decode failed') end; return r end }
end)()
local inicfg   = require 'inicfg'
local imgui    = require 'imgui'
local bit      = require 'bit'
local encoding = require 'encoding'
encoding.default = 'CP1251'
local u8 = encoding.UTF8

local SRC_IS_UTF8 = (#"Я" == 2)

local function cp(s)
    if not SRC_IS_UTF8 then return s end
    local ok, res = pcall(function() return u8:decode(s) end)
    return (ok and res) and res or s
end

local function toUtf8(s)
    if SRC_IS_UTF8 then return s end
    local ok, res = pcall(function() return u8:encode(s) end)
    return (ok and res) and res or s
end

local function convArg(v)
    if type(v) == 'string' and v:find('[\128-\255]') then return toUtf8(v) end
    return v
end
for _, fname in ipairs({'Text', 'TextColored', 'TextWrapped', 'TextDisabled', 'Checkbox', 'RadioButton',
                        'SliderInt', 'SliderFloat', 'Button', 'InputInt', 'InputText', 'Begin',
                        'CollapsingHeader', 'BulletText', 'Selectable'}) do
    local orig = imgui[fname]
    if type(orig) == 'function' then
        imgui[fname] = function(...)
            local n = select('#', ...)
            local a = {...}
            for i = 1, n do a[i] = convArg(a[i]) end
            return orig(unpack(a, 1, n))
        end
    end
end

local cfg = {
    set = {
        enabled = true,
        enable_3d = true,
        hit_height_offset = -0.10,
        hit_rise = 0.12,
        hit_duration = 1.6,
        show_overhead_hp = true,
        show_hp_when_aiming = false,
        hp_decimals = true,
        overhead_offset = 0.15,
        hp_raise = 5,
        td_font = 1,
        td_dmg_x = 0.36,
        td_dmg_y = 1.00,
        td_hp_x = 0.40,
        td_hp_y = 1.10,
        td_outline = 1,
        enable_2d = true,
        x = 200, y = 365,
        xx = 440, yy = 365,
        style = 1
    }
}

local ini = inicfg.load(cfg, 'DamageInformer') or cfg

for k, v in pairs(cfg.set) do
    if ini.set[k] == nil then ini.set[k] = v end
end

if (ini.set.layout_ver or 0) < 2 then
    ini.set.hit_rise = 0.12
    ini.set.hp_raise = 5
    ini.set.layout_ver = 2
    inicfg.save(ini, 'DamageInformer')
end

local function saveini(key, value)
    ini.set[key] = value
    inicfg.save(ini, 'DamageInformer')
end

local weapons = {
    [0] = "Fist", [1] = "Brass_Knuckles", [2] = "Golf_Club", [3] = "Nightstick", [4] = "Knife", [5] = "Baseball_Bat", [6] = "Shovel", [7] = "Pool_Cue", [8] = "Katana", [9] = "Chainsaw",
    [22] = "Colt_45", [23] = "Silenced_9mm", [24] = "Deagle", [25] = "Shotgun", [26] = "Sawn-off", [27] = "Combat_Shotgun", [28] = "Mac-10", [29] = "MP5", [30] = "AK-47", [31] = "M4",
    [32] = "Tec-9", [33] = "Rifle", [34] = "Sniper", [38] = "Minigun", [41] = "Spraycan", [42] = "Fire_Extinguisher", [43] = "Camera", [46] = "Parachute",
    [71] = "Silver_Deagle", [72] = "Gold_Deagle", [73] = "Glock_Gradient", [74] = "Deagle_Flame", [75] = "Colt_Python_Royal", [76] = "Colt_Python_Silver", [77] = "AK47_Roses",
    [78] = "Tec-9", [79] = "M249_Graffiti", [80] = "Saiga_Gold", [81] = "PPSh_Standart", [82] = "M249_Standart", [83] = "Scorpion_Standart", [84] = "AKS74_Camo_1",
    [85] = "AK47_Camo_1", [86] = "Shotgun_Rebecca", [87] = "Doomgun", [88] = "Ice_Sword", [89] = "Portal_Gun", [90] = "Stun_Grenade", [91] = "Flash_Grenade",
    [92] = "McMillan_TAC-50", [93] = "Stun_Gun", [94] = "Snowgun", [95] = "Pixel_Blaster", [96] = "Golden_M4", [97] = "Bandit_Shotgun", [98] = "UZI_Graffiti",
    [99] = "Golden_tire_iron", [100] = "Compton_Baseball_Bat", [101] = "Sci-Fi_Deagle", [102] = "Sci-Fi_AK-47", [103] = "Sci-Fi_Shotgun", [104] = "Sci-Fi_Knife",
    [105] = "Scanner", [106] = "Golden_Knife", [107] = "Katana_Nir", [108] = "Invisible_knife", [109] = "Taser", [110] = "Fire_Pickaxe", [111] = "Mac-10", [112] = "Mac-10", [113] = "Mac-10",
    [114] = "Mac-10", [115] = "Tec-9", [116] = "Tec-9", [117] = "Tec-9", [118] = "Tec-9", [119] = "Sawn-off", [120] = "Sawn-off", [121] = "Sawn-off", [122] = "Sawn-off",
    [123] = "Deagle", [124] = "Deagle", [125] = "Deagle", [126] = "AK-47", [127] = "AK-47", [128] = "AK-47", [129] = "M4", [130] = "M4", [131] = "M4", [132] = "M4"
}

local TD_OUT_BASE, TD_IN_BASE = 2105, 2115
local MAX_SLOTS = 4
local damageOut, damageIn = {}, {}
local active = true
local dmgDebug = false
local arizonaIncomingSeen = false
local arizonaOutgoingSeen = false

local floatingHits  = {}
local bulletHits    = {}
local activeTargets = {}

local translate = {
    ["а"]="a", ["А"]="A", ["б"]="b", ["Б"]="B", ["в"]="v", ["В"]="V", ["г"]="g", ["Г"]="G",
    ["д"]="d", ["Д"]="D", ["е"]="e", ["Е"]="E", ["ё"]="e", ["Ё"]="E", ["ж"]="zh", ["Ж"]="Zh",
    ["з"]="z", ["З"]="Z", ["и"]="i", ["И"]="I", ["й"]="y", ["Й"]="Y", ["к"]="k", ["К"]="K",
    ["л"]="l", ["Л"]="L", ["м"]="m", ["М"]="M", ["н"]="n", ["Н"]="N", ["о"]="o", ["О"]="O",
    ["п"]="p", ["П"]="P", ["р"]="r", ["Р"]="R", ["с"]="s", ["С"]="S", ["т"]="t", ["Т"]="T",
    ["у"]="u", ["У"]="U", ["ф"]="f", ["Ф"]="F", ["х"]="h", ["Х"]="H", ["ц"]="ts", ["Ц"]="Ts",
    ["ч"]="ch", ["Ч"]="Ch", ["ш"]="sh", ["Ш"]="Sh", ["щ"]="sch", ["Щ"]="Sch", ["ъ"]="", ["ь"]="",
    ["ы"]="i", ["э"]="e", ["Э"]="E", ["ю"]="yu", ["Ю"]="Yu", ["я"]="ya", ["Я"]="Ya"
}

local main_window_state     = imgui.ImBool(false)
local show_demo             = imgui.ImBool(false)
local enabled_state         = imgui.ImBool(ini.set.enabled)
local enable_3d_state       = imgui.ImBool(ini.set.enable_3d)
local hit_height_state      = imgui.ImFloat(ini.set.hit_height_offset)
local hit_rise_state        = imgui.ImFloat(ini.set.hit_rise)
local show_overhead_state   = imgui.ImBool(ini.set.show_overhead_hp)
local show_hp_aim_state     = imgui.ImBool(ini.set.show_hp_when_aiming)
local hp_decimals_state     = imgui.ImBool(ini.set.hp_decimals)
local overhead_offset_state = imgui.ImFloat(ini.set.overhead_offset)
local hp_raise_state        = imgui.ImInt(ini.set.hp_raise)
local td_font_state         = imgui.ImInt(ini.set.td_font)
local td_dmg_x_state        = imgui.ImFloat(ini.set.td_dmg_x)
local td_dmg_y_state        = imgui.ImFloat(ini.set.td_dmg_y)
local td_hp_x_state         = imgui.ImFloat(ini.set.td_hp_x)
local td_hp_y_state         = imgui.ImFloat(ini.set.td_hp_y)
local td_outline_state      = imgui.ImInt(ini.set.td_outline)
local enable_2d_state       = imgui.ImBool(ini.set.enable_2d)
local outX  = imgui.ImInt(ini.set.x)
local outY  = imgui.ImInt(ini.set.y)
local inX   = imgui.ImInt(ini.set.xx)
local inY   = imgui.ImInt(ini.set.yy)
local styleId = imgui.ImInt(ini.set.style)

local TD3D_BASE, TD3D_MAX = 2200, 40
local tdUsed, tdUsedPrev, tdNext = {}, {}, 0

local function u32(c)
    if c < 0 then c = c + 4294967296 end
    return c
end

local function td3dBegin()
    tdUsedPrev, tdUsed, tdNext = tdUsed, {}, 0
end

local function td3dEnd()
    for id in pairs(tdUsedPrev) do
        if not tdUsed[id] and sampTextdrawIsExists(id) then sampTextdrawDelete(id) end
    end
end

function td3dClearAll()
    for i = 1, TD3D_MAX do
        local id = TD3D_BASE + i
        if sampTextdrawIsExists(id) then sampTextdrawDelete(id) end
    end
    tdUsed, tdUsedPrev, tdNext = {}, {}, 0
end

local function drawTD(kind, text, sx, sy, rgb, alpha)
    if tdNext >= TD3D_MAX then return end
    local sw, sh = getScreenResolution()
    if not sw or sw <= 0 then return end
    if sx < -50 or sy < -50 or sx > sw + 50 or sy > sh + 50 then return end

    tdNext = tdNext + 1
    local id = TD3D_BASE + tdNext
    local lx = (kind == "hp") and ini.set.td_hp_x or ini.set.td_dmg_x
    local ly = (kind == "hp") and ini.set.td_hp_y or ini.set.td_dmg_y
    local x = sx * 640 / sw
    local y = sy * 448 / sh - ly * 4.5

    local color  = u32(bit.bor(bit.lshift(alpha, 24), rgb))
    local outCol = u32(bit.lshift(alpha, 24))

    if not sampTextdrawIsExists(id) then
        sampTextdrawCreate(id, text, x, y)
    else
        sampTextdrawSetString(id, text)
        sampTextdrawSetPos(id, x, y)
    end
    sampTextdrawSetAlign(id, 2)
    sampTextdrawSetStyle(id, ini.set.td_font)
    sampTextdrawSetOutlineColor(id, ini.set.td_outline, outCol)
    sampTextdrawSetLetterSizeAndColor(id, lx, ly, color)
    sampTextdrawSetProportional(id, 1)
    tdUsed[id] = true
end

function getPlayerRealHp(playerId, ped)
    local hp = nil
    local armour = 0

    if playerId and sampIsPlayerConnected(playerId) then
        local okH, h = pcall(sampGetPlayerHealth, playerId)
        if okH and h and h >= 0 and h <= 500 then
            hp = h
        end
        local okA, a = pcall(sampGetPlayerArmour, playerId)
        if okA and a and a >= 0 and a <= 500 then
            armour = a
        end
    end

    if not hp and ped and doesCharExist(ped) then
        local okH, h = pcall(getCharHealth, ped)
        if okH and h then
            if h > 500 then h = h / 10 end
            hp = math.floor(h + 0.5)
        end
        local okA, a = pcall(getCharArmour, ped)
        if okA and a then
            if a > 500 then a = a / 10 end
            armour = math.floor(a + 0.5)
        end
    end

    hp = hp or 100
    local total = hp + armour
    if total > 500 then total = math.floor(total / 10 + 0.5) end
    return total
end

function apply_custom_style()
    imgui.SwitchContext()
    local style = imgui.GetStyle()
    local colors = style.Colors
    local clr = imgui.Col
    local ImVec4 = imgui.ImVec4

    style.WindowRounding = 6
    style.FrameRounding = 3.0
    style.GrabRounding = 1
    style.WindowTitleAlign = imgui.ImVec2(0.5, 0.5)
    style.ButtonTextAlign = imgui.ImVec2(0.5, 0.5)

    colors[clr.Text]                   = ImVec4(0.95, 0.96, 0.98, 1.00)
    colors[clr.TextDisabled]           = ImVec4(0.29, 0.29, 0.29, 1.00)
    colors[clr.WindowBg]               = ImVec4(0.14, 0.14, 0.14, 1.00)
    colors[clr.FrameBg]                = ImVec4(0.22, 0.22, 0.22, 1.00)
    colors[clr.FrameBgHovered]         = ImVec4(0.18, 0.18, 0.18, 1.00)
    colors[clr.FrameBgActive]          = ImVec4(0.09, 0.12, 0.14, 1.00)
    colors[clr.TitleBg]                = ImVec4(0.14, 0.14, 0.14, 0.81)
    colors[clr.TitleBgActive]          = ImVec4(0.14, 0.14, 0.14, 1.00)
    colors[clr.Button]                 = ImVec4(0.41, 0.41, 0.41, 1.00)
    colors[clr.ButtonHovered]          = ImVec4(0.50, 0.50, 0.50, 1.00)
    colors[clr.ButtonActive]           = ImVec4(0.75, 0.75, 0.75, 1.00)
    colors[clr.Header]                 = ImVec4(0.41, 0.41, 0.41, 1.00)
    colors[clr.HeaderHovered]          = ImVec4(0.50, 0.50, 0.50, 1.00)
    colors[clr.HeaderActive]           = ImVec4(0.75, 0.75, 0.75, 1.00)
end

local cyrFont = nil
local cyrFontTried = false

function imgui.BeforeDrawFrame()
    if cyrFontTried then return end
    cyrFontTried = true
    local io = imgui.GetIO()
    local ranges = io.Fonts:GetGlyphRangesCyrillic()
    local fontsDir = getFolderPath(0x14)
    for _, name in ipairs({'trebuc.ttf', 'arial.ttf', 'tahoma.ttf', 'verdana.ttf', 'segoeui.ttf'}) do
        local path = fontsDir .. '\\' .. name
        if doesFileExist(path) then
            local ok, f = pcall(function()
                return io.Fonts:AddFontFromFileTTF(path, 15.0, nil, ranges)
            end)
            if ok and f then
                cyrFont = f
                imgui.RebuildFonts()
                break
            end
        end
    end
end

function msg(text)
    sampAddChatMessage("{66CCFF}[Damage Informer]{FFFFFF} " .. cp(text), -1)
end

local function fullWidth()
    return imgui.ImVec2(imgui.GetWindowWidth() - 16, 25)
end

function imgui.OnDrawFrame()
    if not main_window_state.v then return end

    if cyrFont then imgui.PushFont(cyrFont) end
    imgui.SetNextWindowSize(imgui.ImVec2(440, 560), imgui.Cond.FirstUseEver)
    imgui.Begin('Damage Informer by sqowka', main_window_state, imgui.WindowFlags.NoResize + imgui.WindowFlags.NoCollapse)

    if imgui.Checkbox('Включить информер', enabled_state) then
        active = enabled_state.v
        saveini('enabled', active)
        if not active then
            clearOldTDs()
            td3dClearAll()
            floatingHits = {}
            activeTargets = {}
        end
        msg(active and 'Информер включен' or 'Информер выключен')
    end

    imgui.Separator()

    if active then
        imgui.TextColored(imgui.ImVec4(0.4, 0.8, 1.0, 1.0), 'Внешний вид цифр (шрифты GTA/SA-MP):')
        local tdNames = {'0: Gothic', '1: Clear', '2: Bank Gothic', '3: Pricedown'}
        for i = 0, 3 do
            if imgui.RadioButton(tdNames[i + 1], td_font_state, i) then
                td_font_state.v = i
                saveini('td_font', i)
            end
            if i < 3 then imgui.SameLine() end
        end
        imgui.PushItemWidth(150)
        if imgui.SliderFloat('Урон: ширина', td_dmg_x_state, 0.15, 0.90) then saveini('td_dmg_x', td_dmg_x_state.v) end
        if imgui.SliderFloat('Урон: высота', td_dmg_y_state, 0.40, 2.50) then saveini('td_dmg_y', td_dmg_y_state.v) end
        if imgui.SliderFloat('HP: ширина', td_hp_x_state, 0.15, 0.90) then saveini('td_hp_x', td_hp_x_state.v) end
        if imgui.SliderFloat('HP: высота', td_hp_y_state, 0.40, 2.50) then saveini('td_hp_y', td_hp_y_state.v) end
        if imgui.SliderInt('Контур', td_outline_state, 0, 3) then saveini('td_outline', td_outline_state.v) end
        imgui.PopItemWidth()

        imgui.Separator()

        imgui.TextColored(imgui.ImVec4(1.0, 0.9, 0.2, 1.0), '1. Жёлтый урон на теле (-18.8)')
        if imgui.Checkbox('Включить плавающий урон на теле', enable_3d_state) then
            saveini('enable_3d', enable_3d_state.v)
        end
        imgui.PushItemWidth(150)
        if imgui.SliderFloat('Смещение высоты урона', hit_height_state, -0.6, 0.6) then
            saveini('hit_height_offset', hit_height_state.v)
        end
        if imgui.SliderFloat('Подъём цифр урона', hit_rise_state, 0.0, 1.0) then
            saveini('hit_rise', hit_rise_state.v)
        end
        imgui.PopItemWidth()

        imgui.Separator()

        imgui.TextColored(imgui.ImVec4(0.9, 0.15, 0.15, 1.0), '2. Красное HP над головой цели (100)')
        if imgui.Checkbox('Показывать красное HP над головой', show_overhead_state) then
            saveini('show_overhead_hp', show_overhead_state.v)
        end
        if ini.set.show_overhead_hp then
            if imgui.Checkbox('Также показывать при прицеливании', show_hp_aim_state) then
                saveini('show_hp_when_aiming', show_hp_aim_state.v)
            end
            if imgui.Checkbox('HP с десятыми (109.0)', hp_decimals_state) then
                saveini('hp_decimals', hp_decimals_state.v)
            end
            imgui.PushItemWidth(150)
            if imgui.SliderFloat('Высота HP над головой', overhead_offset_state, -0.2, 0.8) then
                saveini('overhead_offset', overhead_offset_state.v)
            end
            if imgui.SliderInt('Зазор HP над уроном (px)', hp_raise_state, 0, 80) then
                saveini('hp_raise', hp_raise_state.v)
            end
            imgui.PopItemWidth()
        end

        imgui.Separator()

        imgui.Text('3. 2D Список урона на экране')
        if imgui.Checkbox('Показывать 2D список урона', enable_2d_state) then
            saveini('enable_2d', enable_2d_state.v)
            if not enable_2d_state.v then clearOldTDs() end
        end

        if ini.set.enable_2d then
            imgui.PushItemWidth(120)

            imgui.Text('Координаты Outgoing:')
            if imgui.InputInt("X##out_x", outX) then saveini('x', outX.v) refreshAll() end
            if imgui.InputInt("Y##out_y", outY) then saveini('y', outY.v) refreshAll() end

            imgui.Text('Координаты Incoming:')
            if imgui.InputInt("X##in_x", inX) then saveini('xx', inX.v) refreshAll() end
            if imgui.InputInt("Y##in_y", inY) then saveini('yy', inY.v) refreshAll() end

            imgui.PopItemWidth()
            imgui.Separator()

            imgui.Text('Стиль 2D списка:')
            local styles = {{1, 'Arizona RP'}, {2, 'Evolve RP'}, {3, 'Blood DM'}}
            for i, st in ipairs(styles) do
                if imgui.RadioButton(st[2], styleId, st[1]) then
                    styleId.v = st[1]
                    saveini('style', st[1])
                    msg('Стиль изменен на ' .. st[2])
                    refreshAll()
                end
                if i < #styles then imgui.SameLine() end
            end
        end

        imgui.Separator()

        if not show_demo.v then
            if imgui.Button('Показать тест / демо (как на скрине)', fullWidth()) then
                show_demo.v = true
                spawnDemo3D()
            end
        else
            if imgui.Button('Остановить демо', fullWidth()) then
                show_demo.v = false
                refreshAll()
                floatingHits = {}
                activeTargets = {}
            end
        end

        if imgui.Button('Сохранить настройки', fullWidth()) then
            inicfg.save(ini, 'DamageInformer')
            msg("Настройки сохранены!")
        end
    end

    imgui.End()
    if cyrFont then imgui.PopFont() end
end

local translateCP = nil
function replacenames(text)
    if not translateCP then
        translateCP = {}
        for k, v in pairs(translate) do translateCP[cp(k)] = v end
    end
    text = tostring(text)
    text = text:gsub(" ", "_")
    return (text:gsub(".", function(c)
        return translateCP[c] or c
    end))
end

function spawnDemo3D()
    local px, py, pz = getCharCoordinates(PLAYER_PED)
    local heading = getCharHeading(PLAYER_PED)
    local rad = math.rad(heading)
    local fx = px - math.sin(rad) * 3.5
    local fy = py + math.cos(rad) * 3.5
    local now = os.clock()
    local baseZ = pz + (ini.set.hit_height_offset or -0.10)

    floatingHits = {
        {x = fx - 0.25, y = fy, z = baseZ - 0.03, damage = 18.8, startTime = now, duration = 3.5, persistent = true, key = 9999},
        {x = fx - 0.1, y = fy, z = baseZ + 0.02, damage = 18.8, startTime = now, duration = 3.5, persistent = true, key = 9999},
        {x = fx + 0.2, y = fy, z = baseZ + 0.05, damage = 18.8, startTime = now, duration = 3.5, persistent = true, key = 9999},
        {x = fx + 0.35, y = fy, z = baseZ + 0.07, damage = 18.8, startTime = now, duration = 3.5, persistent = true, key = 9999}
    }

    activeTargets[9999] = {
        isDemo = true,
        x = fx,
        y = fy,
        z = pz + 1.0 + (ini.set.overhead_offset or 0.15),
        hp = 100,
        lastHit = now,
        duration = 5.0,
        persistent = true,
        anchor = floatingHits[#floatingHits]
    }
end

function main()
    while not isSampAvailable() do wait(100) end

    sampRegisterChatCommand("dmgedit", function()
        main_window_state.v = not main_window_state.v
    end)

    sampRegisterChatCommand("dmgdebug", function()
        dmgDebug = not dmgDebug
        msg(dmgDebug and "Debug ON" or "Debug OFF")
    end)

    apply_custom_style()
    active = ini.set.enabled
    enabled_state.v = active

    local lastCleanTime = os.clock()

    while true do
        wait(0)

        imgui.Process = main_window_state.v

        if active then
            local now = os.clock()

            if ini.set.show_overhead_hp and ini.set.show_hp_when_aiming then
                local res, targetedPed = getCharPlayerIsTargeting(PLAYER_HANDLE)
                if res and doesCharExist(targetedPed) then
                    local targetPlayerId = nil
                    for id = 0, 999 do
                        if sampIsPlayerConnected(id) then
                            local ok, p = sampGetCharHandleBySampPlayerId(id)
                            if ok and p == targetedPed then
                                targetPlayerId = id
                                break
                            end
                        end
                    end
                    local oppHp = getPlayerRealHp(targetPlayerId, targetedPed)
                    local key = targetPlayerId or 8888
                    activeTargets[key] = {
                        ped = targetedPed,
                        playerId = targetPlayerId,
                        hp = oppHp,
                        lastHit = now,
                        duration = 1.0
                    }
                end
            end

            td3dBegin()

            if ini.set.enable_3d and #floatingHits > 0 then
                for i = #floatingHits, 1, -1 do
                    local h = floatingHits[i]
                    local elapsed = now - h.startTime
                    if not h.persistent and elapsed >= h.duration then
                        table.remove(floatingHits, i)
                    else
                        local progress = h.persistent and 0 or (elapsed / h.duration)
                        local curZ = h.z + progress * ini.set.hit_rise
                        local sx, sy = convert3DCoordsToScreen(h.x, h.y, curZ)
                        if sx and sy then
                            local alpha = 255
                            if progress > 0.50 then
                                alpha = math.floor(255 * (1.0 - ((progress - 0.50) / 0.50)))
                                if alpha < 0 then alpha = 0 end
                            end

                            local dmgText = string.format("-%.1f", h.damage)
                            drawTD("dmg", dmgText, sx, sy, 0xE8E800, alpha)
                        end
                    end
                end
            end

            if ini.set.show_overhead_hp then
                for key, target in pairs(activeTargets) do
                    local elapsed = target.persistent and 0 or (now - target.lastHit)
                    local dur = target.duration or 3.2
                    if elapsed >= dur then
                        activeTargets[key] = nil
                    else
                        local ox, oy, oz
                        local curHp = target.hp or 100

                        if target.isDemo then
                            ox, oy, oz = target.x, target.y, target.z
                        else
                            local ped = target.ped
                            if (not ped or not doesCharExist(ped)) and target.playerId then
                                if sampIsPlayerConnected(target.playerId) then
                                    local ok, p = sampGetCharHandleBySampPlayerId(target.playerId)
                                    if ok and p and doesCharExist(p) then
                                        ped = p
                                        target.ped = ped
                                    end
                                end
                            end

                            if ped and doesCharExist(ped) then
                                local okB, hx, hy, hz = pcall(getBodyPartCoordinates, 8, ped)
                                if okB and hx and (hx ~= 0 or hy ~= 0 or hz ~= 0) then
                                    ox, oy, oz = hx, hy, hz + (ini.set.overhead_offset or 0.15)
                                else
                                    local px, py, pz = getCharCoordinates(ped)
                                    ox, oy, oz = px, py, pz + 0.80 + (ini.set.overhead_offset or 0.15)
                                end
                                curHp = getPlayerRealHp(target.playerId, ped)
                            elseif target.x then
                                ox, oy, oz = target.x, target.y, target.z
                            end
                        end

                        local anchor = target.anchor
                        if anchor and anchor.x then
                            local prog = 0
                            if not anchor.persistent then
                                prog = math.min(1, math.max(0, (now - anchor.startTime) / anchor.duration))
                            end
                            ox, oy, oz = anchor.x, anchor.y, anchor.z + prog * ini.set.hit_rise
                        end

                        if ox and oy and oz then
                            local sx, sy = convert3DCoordsToScreen(ox, oy, oz)
                            if sx and sy then
                                local _, scrH = getScreenResolution()
                                local topSy = nil
                                for _, fh in ipairs(floatingHits) do
                                    if fh.key == key then
                                        local fp = fh.persistent and 0 or math.min(1, math.max(0, (now - fh.startTime) / fh.duration))
                                        local fx, fy = convert3DCoordsToScreen(fh.x, fh.y, fh.z + fp * ini.set.hit_rise)
                                        if fx and fy and (not topSy or fy < topSy) then topSy = fy end
                                    end
                                end
                                if topSy then sy = topSy end
                                sy = sy - ini.set.hp_raise * ((scrH or 448) / 448)
                                local alpha = 255
                                if elapsed > (dur * 0.65) then
                                    local fadeProg = (elapsed - (dur * 0.65)) / (dur * 0.35)
                                    alpha = math.floor(255 * (1.0 - fadeProg))
                                    if alpha < 0 then alpha = 0 end
                                end

                                local hpText = ini.set.hp_decimals and string.format("%.1f", curHp) or string.format("%d", math.floor(curHp + 0.5))
                                drawTD("hp", hpText, sx, sy, 0xF01414, alpha)
                            end
                        end
                    end
                end
            end

            td3dEnd()

            if now - lastCleanTime > 0.1 then
                lastCleanTime = now
                local changed = false

                for _, list in ipairs({damageOut, damageIn}) do
                    for i = #list, 1, -1 do
                        if now - list[i].lastTime > 2.5 then
                            table.remove(list, i)
                            changed = true
                        end
                    end
                end

                if changed and ini.set.enable_2d then refreshAll() end

                if getCharHealth(PLAYER_PED) <= 0 and (#damageOut > 0 or #damageIn > 0) then
                    clearOldTDs()
                end

                if show_demo.v and ini.set.enable_2d then
                    local demoOut = {
                        {name = "Target_Player", sum = 18.8, gunId = 24, lastTime = os.clock()},
                        {name = "Target_Player", sum = 37.6, gunId = 31, lastTime = os.clock()}
                    }
                    local demoIn = {
                        {name = "Enemy_Player", sum = 18.8, gunId = 24, hp = 100.0, lastTime = os.clock()},
                        {name = "Enemy_Player", sum = 41.5, gunId = 34, hp = 123.5, lastTime = os.clock()}
                    }
                    renderList(demoOut, ini.set.x, "+", TD_OUT_BASE, true)
                    renderList(demoIn, ini.set.xx, "-", TD_IN_BASE, true)
                end
            end
        end
    end
end

function sampev.onSendTakeDamage(playerId, damage, weapon, bodypart)
    if dmgDebug then
        sampAddChatMessage(string.format('[DI-take] from=%s dmg=%.1f weapon=%s part=%s', tostring(playerId), tonumber(damage) or 0, tostring(weapon), tostring(bodypart)), -1)
    end

    -- fallback: если сервер не шлёт пакет initializeDamageInfo, берём входящий урон из стандартного RPC
    if not active or arizonaIncomingSeen then return end
    damage = tonumber(damage) or 0
    if damage <= 0 or weapon == 54 then return end

    local name = "Okruzhenie"
    if playerId and playerId >= 0 and playerId < 1000 and sampIsPlayerConnected(playerId) then
        name = replacenames(sampGetPlayerNickname(playerId))
    end

    local hp = getPlayerRealHp(nil, PLAYER_PED)
    local ok, err = pcall(updateDamage, name, "incoming", damage, tonumber(weapon) or -1, hp)
    if not ok then print('[DamageInformer] take damage error: ' .. tostring(err)) end
end

-- fallback: если сервер не шлёт initializeDamageInfo type=outgoing, берём исходящий урон из стандартного RPC
function sampev.onSendGiveDamage(playerId, damage, weapon, bodypart)
    if dmgDebug then
        sampAddChatMessage(string.format('[DI-give] to=%s dmg=%.1f weapon=%s part=%s', tostring(playerId), tonumber(damage) or 0, tostring(weapon), tostring(bodypart)), -1)
    end

    if not active or arizonaOutgoingSeen then return end
    damage = tonumber(damage) or 0
    if damage <= 0 then return end

    local name = "Unknown"
    if playerId and playerId >= 0 and playerId < 1000 and sampIsPlayerConnected(playerId) then
        name = replacenames(sampGetPlayerNickname(playerId))
    end

    local ok, err = pcall(updateDamage, name, "outgoing", damage, tonumber(weapon) or -1, 0, playerId)
    if not ok then print('[DamageInformer] give damage error: ' .. tostring(err)) end
end

function sampev.onSendBulletSync(data)
    if not active or not data then return end
    if data.targetType == 1 then
        local pt = data.target
        if pt then
            table.insert(bulletHits, {
                x = pt.x + (math.random(-10, 10) * 0.01),
                y = pt.y + (math.random(-10, 10) * 0.01),
                z = pt.z + (math.random(-3, 3) * 0.01) + (ini.set.hit_height_offset or -0.10),
                targetId = data.targetId,
                time = os.clock()
            })
            while #bulletHits > 32 do table.remove(bulletHits, 1) end
        end
    end
end

function onReceivePacket(id, bs)
    if id ~= 220 or not active then return true end

    local initialPos = raknetBitStreamGetReadOffset(bs)
    raknetBitStreamIgnoreBits(bs, 8)

    if raknetBitStreamReadInt8(bs) == 17 then
        raknetBitStreamIgnoreBits(bs, 32)
        local length = raknetBitStreamReadInt16(bs)
        local encoded = raknetBitStreamReadInt8(bs)

        if length > 0 and length < 65535 then
            local str = (encoded ~= 0) and raknetBitStreamDecodeString(bs, length + encoded) or raknetBitStreamReadString(bs, length)

            if dmgDebug and (str:find('amage', 1, true) or str:find('Hit', 1, true) or str:find('hit', 1, true)) then
                sampAddChatMessage('[DI-raw] ' .. str:sub(1, 110), -1)
            end
            if str:find("initializeDamageInfo", 1, true) then
                local json_raw = str:match("({.+})")
                local ok, data = pcall(json.decode, json_raw)

                if ok and data then
                    local info = data.args or data
                    local gunId = tonumber(info.imageId) or -1
                    if dmgDebug then
                        sampAddChatMessage(string.format('[DI] type=%s name=%s img=%s val=%s', tostring(info.type), tostring(info.name), tostring(info.imageId), tostring(info.value)), -1)
                    end

                    if tonumber(info.value) then
                        if info.name == cp("Урон от падения тела") or info.name == cp("Урон от падения вертолета") then
                            raknetBitStreamSetReadOffset(bs, initialPos)
                            return true
                        end

                        local hp = getCharHealth(PLAYER_PED) - (tonumber(info.value) or 0)

                        if info.type == "incoming" then arizonaIncomingSeen = true end
                        if info.type == "outgoing" then arizonaOutgoingSeen = true end
                        local okU, errU = pcall(updateDamage, replacenames(info.name or "Unknown"), info.type, tonumber(info.value) or 0, gunId, hp)
                        if not okU then print('[DamageInformer] updateDamage error: ' .. tostring(errU)) end

                        local newStr = str:gsub("initializeDamageInfo", "ignoredDamageInfo")
                        raknetBitStreamSetWriteOffset(bs, initialPos + 72)
                        if encoded ~= 0 then
                            raknetBitStreamEncodeString(bs, newStr)
                        else
                            raknetBitStreamWriteString(bs, newStr)
                        end
                    end
                end
            end
        end
    end

    raknetBitStreamSetReadOffset(bs, initialPos)
    return true
end

function updateDamage(name, dtype, value, gunId, hp, forcedId)
    if name == "Navyk_strelby_upal" then
        return
    end

    local now = os.clock()

    if dtype == "outgoing" then
        local hitX, hitY, hitZ
        local targetId = forcedId
        local targetPed = nil

        for i = #bulletHits, 1, -1 do
            if now - bulletHits[i].time < 1.5 then
                hitX, hitY, hitZ = bulletHits[i].x, bulletHits[i].y, bulletHits[i].z
                targetId = targetId or bulletHits[i].targetId
                table.remove(bulletHits, i)
                break
            end
        end

        if targetId and sampIsPlayerConnected(targetId) then
            local ok, p = sampGetCharHandleBySampPlayerId(targetId)
            if ok and p and doesCharExist(p) then
                targetPed = p
            end
        end

        if not hitX or not targetPed then
            local res, targeted = getCharPlayerIsTargeting(PLAYER_HANDLE)
            if res and doesCharExist(targeted) then
                targetPed = targeted
                local x, y, z = getCharCoordinates(targetPed)
                if not hitX then
                    hitX = x + (math.random(-15, 15) * 0.01)
                    hitY = y + (math.random(-15, 15) * 0.01)
                    hitZ = z + 0.20 + (ini.set.hit_height_offset or -0.10) + (math.random(-4, 4) * 0.01)
                end
            end
        end

        local oppHp = getPlayerRealHp(targetId, targetPed)
        local key = targetId or (targetPed and tostring(targetPed) or "target")

        local hitEntry = nil
        if hitX and ini.set.enable_3d then
            hitEntry = {
                key = key,
                x = hitX,
                y = hitY,
                z = hitZ,
                damage = value,
                startTime = now,
                duration = ini.set.hit_duration or 1.6
            }
            table.insert(floatingHits, hitEntry)
        end

        if targetPed or hitX then
            activeTargets[key] = {
                ped = targetPed,
                playerId = targetId,
                x = hitX,
                y = hitY,
                z = hitZ and (hitZ + 0.70) or nil,
                hp = oppHp,
                lastHit = now,
                duration = (ini.set.hit_duration or 1.6) + 0.8,
                anchor = hitEntry
            }
        end
    end

    if ini.set.enable_2d then
        local list = (dtype == "outgoing") and damageOut or damageIn
        local foundIdx = -1

        for i, v in ipairs(list) do
            if v.name == name then
                foundIdx = i
                break
            end
        end

        if foundIdx ~= -1 then
            list[foundIdx].sum = list[foundIdx].sum + value
            list[foundIdx].lastTime = now
            list[foundIdx].gunId = gunId
            table.insert(list, table.remove(list, foundIdx))
        else
            if #list >= MAX_SLOTS then
                table.remove(list, 1)
            end
            table.insert(list, {name = name, sum = value, gunId = gunId, hp = hp, lastTime = now})
        end

        refreshAll()
    end

    if dtype == "outgoing" then
        addOneOffSound(0, 0, 0, 17802)
    end
end

function refreshAll()
    if not ini.set.enable_2d then return end

    for i = 1, MAX_SLOTS do
        if sampTextdrawIsExists(TD_OUT_BASE + i) then sampTextdrawDelete(TD_OUT_BASE + i) end
        if sampTextdrawIsExists(TD_OUT_BASE + MAX_SLOTS + i) then sampTextdrawDelete(TD_OUT_BASE + MAX_SLOTS + i) end

        if sampTextdrawIsExists(TD_IN_BASE + i) then sampTextdrawDelete(TD_IN_BASE + i) end
        if sampTextdrawIsExists(TD_IN_BASE + MAX_SLOTS + i) then sampTextdrawDelete(TD_IN_BASE + MAX_SLOTS + i) end
    end
    renderList(damageOut, ini.set.x, "+", TD_OUT_BASE)
    renderList(damageIn, ini.set.xx, "-", TD_IN_BASE)
end

function renderList(list, x, prefix, baseId)
    local count = #list
    local yStart = (baseId == TD_OUT_BASE) and ini.set.y or ini.set.yy

    for i = 1, count do
        local slot = list[i]
        local weaponName = weapons[slot.gunId] or "Gun"
        local displayName = slot.name
        local hp = slot.hp or 100.0
        local hideName = (displayName == "Okruzhenie")
        local y = yStart + ((count - i + 1) * 8.3)

        if styleId.v == 1 or styleId.v == 2 then
            local tid = baseId + (count - i + 1)
            local color = (prefix == "+") and 0xFF97deb7 or 0xFFe6a5aa

            if styleId.v == 2 then
                color = (prefix == "+") and 0xFF7CFF9E or 0xFF8fd3ff
            end

            local infoText = ""
            if prefix == "+" then
                if styleId.v == 1 then
                    infoText = hideName and string.format("%s(%d)_+%.1f", weaponName, slot.gunId, slot.sum) or string.format("%s_-_%s(%d)_+%.1f", displayName, weaponName, slot.gunId, slot.sum)
                else
                    infoText = hideName and string.format("%s_+%.1f", weaponName, slot.sum) or string.format("%s_-_%s_+%.1f", displayName, weaponName, slot.sum)
                end
            else
                if styleId.v == 1 then
                    infoText = hideName and string.format("%s(%d)_-%.1f_(%.1f)", weaponName, slot.gunId, slot.sum, hp) or string.format("%s_-_%s(%d)_-%.1f_(%.1f)", displayName, weaponName, slot.gunId, slot.sum, hp)
                else
                    infoText = hideName and string.format("%s_-%.1f_(%.1f)", weaponName, slot.sum, hp) or string.format("%s_-_%s_-%.1f_(%.1f)", displayName, weaponName, slot.sum, hp)
                end
            end

            if not sampTextdrawIsExists(tid) then
                sampTextdrawCreate(tid, infoText, x, y)
            else
                sampTextdrawSetString(tid, infoText)
                sampTextdrawSetPos(tid, x, y)
            end
            sampTextdrawSetAlign(tid, 2)
            sampTextdrawSetStyle(tid, 1)
            sampTextdrawSetOutlineColor(tid, 1, 0x20000000)
            sampTextdrawSetLetterSizeAndColor(tid, 0.215, 0.85, color)
            sampTextdrawSetProportional(tid, 1)

        elseif styleId.v == 3 then
            local leftId = baseId + (count - i + 1)
            local rightId = baseId + MAX_SLOTS + (count - i + 1)

            local leftText = hideName and string.format("%s_", weaponName) or string.format("%s_-_%s_", displayName, weaponName)
            local rightText = string.format("%s%.2f", prefix, slot.sum)

            local offsetX = (prefix == "+") and 10 or 0
            local alignX = x + offsetX
            local color = (prefix == "+") and 0xFF405E2C or 0xFF3C5082

            if not sampTextdrawIsExists(leftId) then
                sampTextdrawCreate(leftId, leftText, alignX, y)
            else
                sampTextdrawSetString(leftId, leftText)
                sampTextdrawSetPos(leftId, alignX, y)
            end
            sampTextdrawSetAlign(leftId, 3)
            sampTextdrawSetStyle(leftId, 1)
            sampTextdrawSetOutlineColor(leftId, 1, 0x20000000)
            sampTextdrawSetLetterSizeAndColor(leftId, 0.215, 0.85, color)
            sampTextdrawSetProportional(leftId, 1)

            if not sampTextdrawIsExists(rightId) then
                sampTextdrawCreate(rightId, rightText, alignX, y)
            else
                sampTextdrawSetString(rightId, rightText)
                sampTextdrawSetPos(rightId, alignX, y)
            end
            sampTextdrawSetAlign(rightId, 1)
            sampTextdrawSetStyle(rightId, 1)
            sampTextdrawSetOutlineColor(rightId, 1, 0x20000000)
            sampTextdrawSetLetterSizeAndColor(rightId, 0.215, 0.85, 0xFFFFFFFF)
            sampTextdrawSetProportional(rightId, 1)
        end
    end
end

function clearOldTDs()
    for i = 1, MAX_SLOTS + 2 do
        if sampTextdrawIsExists(TD_OUT_BASE + i) then sampTextdrawDelete(TD_OUT_BASE + i) end
        if sampTextdrawIsExists(TD_OUT_BASE + MAX_SLOTS + i) then sampTextdrawDelete(TD_OUT_BASE + MAX_SLOTS + i) end

        if sampTextdrawIsExists(TD_IN_BASE + i) then sampTextdrawDelete(TD_IN_BASE + i) end
        if sampTextdrawIsExists(TD_IN_BASE + MAX_SLOTS + i) then sampTextdrawDelete(TD_IN_BASE + MAX_SLOTS + i) end
    end
    damageOut, damageIn = {}, {}
end

function onScriptTerminate(scr)
    if scr == thisScript() then
        clearOldTDs()
        td3dClearAll()
    end
end