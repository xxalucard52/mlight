script_name('KillCard')
script_author('you')

local imgui = require 'mimgui'
local ffi = require 'ffi'
local sampev = require 'samp.events'

-- ================= НАСТРОЙКИ =================
local CFG = {
    dur_in   = 0.35,   -- выезд снизу, сек
    dur_hold = 3.0,    -- сколько висит, сек
    dur_out  = 0.45,   -- исчезновение, сек
    style = 1,         -- стиль плашки: 1 = фиолетовый, 2 = чёрный (меняется командой /cardstyle 1 или 2)
    strip_platform_tag = true, -- убирать из ника приписку вроде [PC] или [M]
    damager_window = 10, -- сколько секунд после попадания игрок считается возможным убийцей
    scale    = 0.62,   -- общий масштаб плашки (меньше = меньше табличка, текст уменьшается вместе с ней)
    width    = 600,    -- размеры при высоте экрана 1080
    height   = 142,
    y_pos    = 0.80,   -- итоговая позиция по Y (доля высоты экрана)
    slide    = 200,    -- с какой глубины выезжает
    nick_size   = 0.33, -- размер ника (доля высоты плашки)
    phrase_size = 0.17, -- размер подписи (доля высоты плашки)
    gun_angle   = -55, -- наклон дигла в градусах (минус = ствол вверх-вправо)
    gun_x       = 0.85, -- положение дигла по ширине плашки
    gun_size    = 0.0068, -- размер дигла (множитель от высоты плашки)
    sun_radius = 0.78,     -- длина оранжевых лучей (доля высоты плашки)
    ray_count  = 10,       -- количество лучей
    sun_glow   = 0.42,     -- радиус белого свечения вокруг пистолета
    sun_speed  = 0.60,     -- скорость вращения (рад/сек)
    -- своя картинка вместо нарисованного дигла (PNG с прозрачным фоном).
    -- Если файла нет, рисуется встроенный дигл.
    -- оружие, при убийстве которым показывается плашка (остальное игнорируется):
    -- [id оружия] = { картинка, k = множитель размера, dx = сдвиг по X (доля высоты плашки, - влево),
    --                 sx, sy = сдвиг солнца относительно центра картинки (доля высоты плашки, +вправо / +вниз) }
    weapons = {
        [24] = { name = 'Desert Eagle', path = getWorkingDirectory() .. '/mlight/resource/killcard_gun.png',  k = 1.1, dx = -0.03, sx = -0.06, sy = 0.03 },
        [31] = { name = 'M4',           path = getWorkingDirectory() .. '/mlight/resource/killcard_gun1.png', k = 1.01, dx = -0.03, sx = 0, sy = 0 },
    },
    gun_img_size  = 0.95,  -- размер картинки (по большей стороне, доля высоты плашки)
    gun_img_angle = 0,     -- поворот картинки в градусах (0 = как в файле)
    gun_img_dx    = 0,     -- сдвиг по X (доля высоты плашки, + вправо)
    gun_img_dy    = 0,     -- сдвиг по Y (доля высоты плашки, + вниз)
    -- настройки чёрного стиля (/cardstyle 2)
    s2 = {
        width = 600, height = 142,        -- размеры как у фиолетового стиля (600x142), чтобы плашки были одинаковыми
        nick_size = 0.34, phrase_size = 0.165,
        gun_x = 0.87, gun_size = 0.95,    -- положение дигла по ширине и его размер (0.95 = как в фиолетовом стиле, CFG.gun_img_size)
        gun_dx = 0, gun_dy = 0.02,        -- сдвиг дигла (доля высоты плашки)
        ray_count = 8, ray_len = 1.7,     -- красная звезда: число лучей и длина (доля высоты)
        spin = 0.30,                      -- скорость вращения звезды
    },
    -- шрифт с кириллицей: первый найденный файл будет использован
    font_paths = {
        getWorkingDirectory() .. '/resource/fonts/arialbd.ttf',
        getWorkingDirectory() .. '/resource/fonts/arial.ttf',
        getWorkingDirectory() .. '/resource/fonts/Arial.ttf',
        'C:/Windows/Fonts/arialbd.ttf',
    },
}

local PHRASES = {
    'Чау персик, дозревай',
    'Мимо, мимо, мимо',
    'В другой раз братишка, в другой раз',
    'Стрелять научись',
    'Не стой на месте',
    'Прицел поправь, дорогой',
    'В другой раз братишка, в другой раз',
    'Бывай, зая',
    'Это было больно, признай',
    'Не стой на месте',
    'Укрытие - твой лучший друг',
    'До связи, персик',
}

-- фразы для чёрного стиля
local PHRASES2 = {
    'В другой раз братишка, в другой раз',
    'Не повезло, братишка',
    'Бывает, братишка',
    'Целься лучше, братишка',
    'Реванш будет за тобой',
    'Сегодня не твой день',
    'Он был быстрее, братишка',
    'Тренируйся, братишка',
}

-- запоминаем выбранный стиль между запусками игры
local STYLE_FILE = getWorkingDirectory() .. '/config/killcard_style.txt'
local function loadStyle()
    local f = io.open(STYLE_FILE, 'r')
    if f then
        local v = tonumber(f:read('*l'))
        f:close()
        if v == 1 or v == 2 then CFG.style = v end
    end
end
local function saveStyle()
    pcall(createDirectory, getWorkingDirectory() .. '/config')
    local f = io.open(STYLE_FILE, 'w')
    if f then f:write(tostring(CFG.style)) f:close() end
end
loadStyle()
-- =============================================

-- еле заметные белые точки на фоне под текстом: {x (доля ширины), y (доля высоты), радиус (доля высоты)}
local DOTS = {
    {0.04,0.22,0.07},{0.11,0.80,0.09},{0.17,0.50,0.05},{0.22,0.10,0.05},{0.27,0.88,0.075},
    {0.33,0.20,0.09},{0.38,0.62,0.06},{0.44,0.34,0.08},{0.49,0.90,0.055},{0.55,0.14,0.07},
    {0.57,0.58,0.09},{0.08,0.52,0.05},{0.31,0.46,0.045},{0.62,0.85,0.06},
}

-- мелкие блёстки по всей плашке (генерируются один раз, всегда одинаковые)
local SPECK = {}
do
    local seed = 4321
    local function rnd() seed = (seed * 16807) % 2147483647; return seed / 2147483647 end
    for i = 1, 40 do SPECK[i] = { rnd(), rnd(), 0.012 + rnd() * 0.03 } end
end

local show, startTime = false, 0
local warmup = false   -- true во время тихого прогрева imgui после захода в игру (плашка рисуется, но невидима)
local animTime, lastFrame = 0, nil   -- время анимации считается по кадрам, а не по часам
local killer, phrase, lastIdx = '', '', 0
local font
local gunTexs = {}      -- [id оружия] = { tex, w, h, k }
local curWeapon = 24   -- чем убили (для текущей плашки)

local function col(r, g, b, a)
    return imgui.ColorConvertFloat4ToU32(imgui.ImVec4(r, g, b, a))
end

local function easeOutCubic(t) return 1 - (1 - t) ^ 3 end
local function easeInCubic(t) return t * t * t end

local function pickPhrase()
    local list = (CFG.style == 2) and PHRASES2 or PHRASES
    local i
    repeat i = math.random(#list) until i ~= lastIdx or #list == 1
    lastIdx = i
    return list[i]
end

local function trigger(nick, weapon)
    if show and killer == nick and os.clock() - startTime < 1.5 then return end
    curWeapon = weapon or 24
    killer = nick
    phrase = pickPhrase()
    startTime = os.clock()
    animTime, lastFrame = 0, nil
    show = true
end

-- ---------- определение убийцы (без чата сервера) ----------
local debugOn = false
local function dbg(msg)
    if debugOn then sampAddChatMessage('[KillCard] ' .. msg, 0xFFAA00) end
end

local lastTrigger = -100
local function fire(nick, src, weapon)
    if not nick or nick == '' then return end
    if not CFG.weapons[weapon or -1] then               -- только дигл и M4
        dbg('ignored: weapon=' .. tostring(weapon) .. ' via ' .. src)
        return
    end
    if CFG.strip_platform_tag then
        nick = (nick:gsub('%s*%[[^%]]*%]%s*$', ''))      -- Kevin_Hatake[PC] -> Kevin_Hatake
    end
    if os.clock() - lastTrigger < 3 then return end      -- одна смерть = одна плашка
    lastTrigger = os.clock()
    dbg('killer=' .. nick .. ' weapon=' .. weapon .. ' via ' .. src)
    trigger(nick, weapon)
end

-- кто последним по нам попал
local damager = { id = nil, time = -100, weapon = nil }
local function setDamager(id, src, weapon)
    if id and id >= 0 and id < 1004 then
        damager.id, damager.time, damager.weapon = id, os.clock(), weapon
        dbg('hit by id ' .. id .. ' weapon=' .. tostring(weapon) .. ' via ' .. src)
    end
end
local function damagerNick()
    if damager.id and os.clock() - damager.time < CFG.damager_window
       and sampIsPlayerConnected(damager.id) then
        return sampGetPlayerNickname(damager.id)
    end
end

local function myId()
    local ok, id = sampGetPlayerIdByCharHandle(PLAYER_PED)
    return ok and id or -1
end

-- 1) клиент сообщает серверу о нашем уроне от игрока
function sampev.onSendTakeDamage(playerId, damage, weapon, bodypart)
    setDamager(playerId, 'takeDamage', weapon)
end

-- 2) по нам попала пуля игрока (запасной источник)
function sampev.onBulletSync(playerId, data)
    if data.targetType == 1 and data.targetId == myId() then
        setDamager(playerId, 'bullet', data.weaponId)
    end
end

-- 3) клиент сообщает серверу о нашей смерти и убийце
function sampev.onSendDeathNotification(reason, killerId)
    dbg('death rpc, killerId=' .. tostring(killerId) .. ' weapon=' .. tostring(reason))
    local w = reason
    if not w or w < 0 or w > 46 then w = damager.weapon end
    if killerId and killerId ~= 65535 and sampIsPlayerConnected(killerId) then
        fire(sampGetPlayerNickname(killerId), 'deathRpc', w)
    else
        fire(damagerNick(), 'lastDamager', w)
    end
    lastTrigger = os.clock()          -- смерть обработана, запасной опрос не нужен
end

-- 4) стандартное уведомление о смерти (если сервер его шлёт)
function sampev.onPlayerDeathNotification(killerId, killedId, reason)
    if killedId == myId() and killerId ~= 65535 and sampIsPlayerConnected(killerId) then
        fire(sampGetPlayerNickname(killerId), 'deathNotification', reason)
    end
end

-- ---------- инициализация mimgui ----------
imgui.OnInitialize(function()
    imgui.GetIO().IniFilename = nil
    local fonts = imgui.GetIO().Fonts
    local glyph = fonts:GetGlyphRangesCyrillic()
    for _, path in ipairs(CFG.font_paths) do
        local okExists, exists = pcall(doesFileExist, path)
        if okExists and exists then
            font = fonts:AddFontFromFileTTF(path, 64, nil, glyph)
            break
        end
    end
    -- картинки оружия (PNG с прозрачным фоном)
    for id, wp in pairs(CFG.weapons) do
        local okG, existsG = pcall(doesFileExist, wp.path)
        if okG and existsG then
            local tex = imgui.CreateTextureFromFile(wp.path)
            local gw, gh = 1, 1
            local fh = io.open(wp.path, 'rb')            -- читаем размеры из заголовка PNG
            if fh then
                local hdr = fh:read(24)
                fh:close()
                if hdr and #hdr == 24 then
                    local function be(o)
                        local a, b, c, d = hdr:byte(o, o + 3)
                        return ((a * 256 + b) * 256 + c) * 256 + d
                    end
                    gw, gh = math.max(1, be(17)), math.max(1, be(21))
                end
            end
            gunTexs[id] = { tex = tex, w = gw, h = gh, k = wp.k or 1, dx = wp.dx or 0, sx = wp.sx or 0, sy = wp.sy or 0 }
        end
    end
end)

-- ---------- Desert Eagle ----------
-- Рисуется в локальных координатах (ствол вправо), затем поворачивается.
local function drawDeagle(dl, cx, cy, k, angleDeg, a)
    local ang = math.rad(angleDeg)
    local ca, sa = math.cos(ang), math.sin(ang)
    local PX, PY = 54, 38                       -- центр вращения
    local function P(px, py, ox, oy)
        local dx, dy = px - PX, py - PY
        return imgui.ImVec2(cx + (dx * ca - dy * sa) * k + (ox or 0),
                            cy + (dx * sa + dy * ca) * k + (oy or 0))
    end
    local function poly(pts, c, ox, oy)         -- выпуклый многоугольник
        local n = #pts / 2
        local arr = ffi.new('ImVec2[?]', n)
        for i = 0, n - 1 do arr[i] = P(pts[i * 2 + 1], pts[i * 2 + 2], ox, oy) end
        dl:AddConvexPolyFilled(arr, n, c)
    end
    local function line(x1, y1, x2, y2, c, th, ox, oy)
        dl:AddLine(P(x1, y1, ox, oy), P(x2, y2, ox, oy), c, th)
    end

    local white = col(1.00, 1.00, 1.00, a)
    local light = col(0.82, 0.82, 0.90, a)
    local gray  = col(0.66, 0.66, 0.76, a)
    local dark  = col(0.16, 0.13, 0.26, a)
    local edge  = col(0.12, 0.09, 0.22, 0.9 * a)

    local slide = { 8,0, 92,0, 104,9, 104,21, 8,21, 3,12 }
    local frame = { 6,21, 74,21, 74,29, 6,29 }
    local rail  = { 70,21, 109,21, 109,27, 70,27 }
    local grip  = { 10,29, 46,29, 34,81, -2,81 }
    local rsight = { 8,-4, 17,-4, 17,0, 8,0 }
    local fsight = { 88,-4, 98,-4, 98,0, 88,0 }
    local guardW = math.max(2, k * 3.4)

    -- контур: те же фигуры тёмным цветом со сдвигом во все стороны
    local r = math.max(1.2, k * 2.0)
    for i = 0, 7 do
        local ox, oy = math.cos(i * math.pi / 4) * r, math.sin(i * math.pi / 4) * r
        poly(slide, edge, ox, oy); poly(frame, edge, ox, oy); poly(rail, edge, ox, oy)
        poly(grip, edge, ox, oy);  poly(rsight, edge, ox, oy); poly(fsight, edge, ox, oy)
        line(48,29, 46,45, edge, guardW + r, ox, oy)
        line(46,45, 66,45, edge, guardW + r, ox, oy)
        line(66,45, 72,29, edge, guardW + r, ox, oy)
    end

    -- корпус
    poly(grip, white); poly(frame, light); poly(rail, gray)
    poly(slide, white); poly(rsight, white); poly(fsight, white)
    -- скоба
    line(48,29, 46,45, white, guardW); line(46,45, 66,45, white, guardW); line(66,45, 72,29, white, guardW)
    line(57,30, 55,40, dark, math.max(1.5, k * 2.2))                       -- спуск
    -- тени
    poly({ 8,14, 104,14, 104,21, 8,21 }, light)                            -- низ затвора
    poly({ 38,29, 46,29, 34,81, 27,81 }, gray)                             -- грань рукояти
    -- детали
    poly({ 40,4, 68,4, 68,11, 40,11 }, dark)                               -- окно выброса
    for i = 0, 3 do line(14 + i * 4, 3, 12 + i * 4, 14, gray, math.max(1, k * 0.9)) end   -- насечки затвора
    for i = 0, 4 do                                                        -- насечки рукояти
        local yy = 38 + i * 8
        line(8 - i * 1.4 + 3, yy, 38 - i * 1.4, yy, light, math.max(1, k * 0.8))
    end
end

-- ---------- чёрный стиль (/cardstyle 2) ----------
-- белая сетчатая «лента» из волнистых линий
local function drawMesh(dl, x0, wr, yc, hr, phase, s, alpha)
    local thick = math.max(1, s * 1.3)
    local function pt(u, v)
        local yMid = yc + hr * 0.5 * math.sin(u * 5.6 + phase)
        local hwid = hr * (0.35 + 0.30 * (0.5 + 0.5 * math.sin(u * 8.2 + phase * 1.3 + 1)))
        local X = x0 + wr * u + (v - 0.5) * wr * 0.10 * math.sin(u * 6.0 + phase)
        local Y = yMid + (v - 0.5) * 2 * hwid
        return imgui.ImVec2(X, Y)
    end
    local cRow = col(1, 1, 1, 0.55 * alpha)
    local cCol = col(1, 1, 1, 0.38 * alpha)
    local ROWS, COLS, SEG = 8, 16, 24
    for k = 0, ROWS - 1 do                               -- продольные линии
        local v = k / (ROWS - 1)
        local prev = pt(0, v)
        for i = 1, SEG do
            local cur = pt(i / SEG, v)
            dl:AddLine(prev, cur, cRow, thick)
            prev = cur
        end
    end
    for m = 0, COLS do                                   -- поперечные линии
        local u = m / COLS
        local prev = pt(u, 0)
        for j = 1, 6 do
            local cur = pt(u, j / 6)
            dl:AddLine(prev, cur, cCol, thick)
            prev = cur
        end
    end
end

local function drawStyle2(dl, x, y, w, h, s, el, alpha)
    local S = CFG.s2
    local p1 = imgui.ImVec2(x, y)
    local p2 = imgui.ImVec2(x + w, y + h)
    local round = 9 * s

    -- тень и чёрный фон
    dl:AddRectFilled(imgui.ImVec2(x + 3 * s, y + 5 * s), imgui.ImVec2(x + w + 3 * s, y + h + 5 * s),
        col(0, 0, 0, 0.45 * alpha), round)
    dl:AddRectFilled(p1, p2, col(0.03, 0.03, 0.04, 0.97 * alpha), round)
    dl:AddRectFilled(p1, imgui.ImVec2(x + w, y + h * 0.40), col(1, 1, 1, 0.04 * alpha), round)

    local gt = gunTexs[curWeapon]
    local cx, cy = x + w * S.gun_x + (gt and gt.dx or 0) * h, y + h * 0.5   -- центр звезды следует за оружием
    local c = imgui.ImVec2(cx, cy)
    dl:PushClipRect(p1, p2, true)

    -- две сетчатые ленты, медленно «плывут»
    drawMesh(dl, x + w * 0.36, w * 0.36, y + h * 0.55, h * 0.55, el * 0.5, s, alpha)
    drawMesh(dl, x + w * 0.54, w * 0.30, y + h * 0.45, h * 0.50, 2 - el * 0.4, s, alpha)

    -- красная звезда (лучи без наложений, чтобы не было пятен при исчезновении)
    local L  = h * S.ray_len
    local r0 = h * 0.16
    local n  = S.ray_count
    local period = 2 * math.pi / n
    local rot = el * S.spin
    local red = col(0.88, 0.06, 0.08, alpha)
    for i = 0, n - 1 do
        local a = rot + i * period
        local al, ar = a - period / 2, a + period / 2
        dl:AddQuadFilled(c,
            imgui.ImVec2(cx + math.cos(al) * r0, cy + math.sin(al) * r0),
            imgui.ImVec2(cx + math.cos(a) * L,  cy + math.sin(a) * L),
            imgui.ImVec2(cx + math.cos(ar) * r0, cy + math.sin(ar) * r0), red)
    end
    dl:PopClipRect()

    -- тонкая обводка
    dl:AddRect(p1, p2, col(1, 1, 1, 0.10 * alpha), round, 15, 1.2 * s)

    -- дигл (может выступать за границы плашки)
    local gx, gy = cx + S.gun_dx * h, cy + S.gun_dy * h
    local gunTex, gunW, gunH, gk = gt and gt.tex, gt and gt.w or 1, gt and gt.h or 1, gt and gt.k or 1
    if gunTex then
        local m = h * S.gun_size * gk
        local ratio = gunW / gunH
        local hw, hh
        if ratio >= 1 then hw, hh = m / 2, m / 2 / ratio else hh, hw = m / 2, m / 2 * ratio end
        local ang = math.rad(CFG.gun_img_angle)
        local ca, sa = math.cos(ang), math.sin(ang)
        local function R(px, py) return imgui.ImVec2(gx + px * ca - py * sa, gy + px * sa + py * ca) end
        dl:AddImageQuad(gunTex, R(-hw, -hh), R(hw, -hh), R(hw, hh), R(-hw, hh),
            imgui.ImVec2(0, 0), imgui.ImVec2(1, 0), imgui.ImVec2(1, 1), imgui.ImVec2(0, 1),
            col(1, 1, 1, alpha))
    elseif curWeapon == 24 then
        drawDeagle(dl, gx, gy, h * CFG.gun_size, CFG.gun_angle, alpha)
    end
end

-- ---------- отрисовка ----------
imgui.OnFrame(function() return show end, function(player)
    player.HideCursor = true

    local sw, sh = getScreenResolution()
    local s = (sh / 1080) * CFG.scale
    -- время идёт по кадрам, а за один кадр прибавляем не больше 0.05 сек:
    -- если игра подвисла (смерть, респавн, загрузка), выезд плашки не пропадёт
    local now = os.clock()
    local dt = lastFrame and math.min(now - lastFrame, 0.05) or 0
    lastFrame = now
    animTime = animTime + dt
    local el = animTime
    local total = CFG.dur_in + CFG.dur_hold + CFG.dur_out
    if el >= total then show = false; warmup = false return end

    local st = CFG.style
    local w, h
    if st == 2 then w, h = CFG.s2.width * s, CFG.s2.height * s
    else w, h = CFG.width * s, CFG.height * s end
    local x = (sw - w) / 2
    local yEnd = sh * CFG.y_pos
    local y, alpha

    if el < CFG.dur_in then                         -- выезд снизу вверх
        local t = easeOutCubic(el / CFG.dur_in)
        y = yEnd + (1 - t) * CFG.slide * s
        alpha = math.min(1, el / (CFG.dur_in * 0.6))
    elseif el < CFG.dur_in + CFG.dur_hold then      -- держится
        y, alpha = yEnd, 1
    else                                            -- уезжает вниз и гаснет
        local t = (el - CFG.dur_in - CFG.dur_hold) / CFG.dur_out
        y = yEnd + easeInCubic(t) * (CFG.slide * 0.5) * s
        alpha = 1 - t
    end

    if warmup then alpha = 0 end   -- тихий прогрев: весь код отрисовки отрабатывает как обычно, но невидимо

    local dl = imgui.GetBackgroundDrawList()
    local p1 = imgui.ImVec2(x, y)
    local p2 = imgui.ImVec2(x + w, y + h)
    local round = 9 * s

    if st == 2 then
        drawStyle2(dl, x, y, w, h, s, el, alpha)
    else
    -- тень
    dl:AddRectFilled(imgui.ImVec2(x + 3 * s, y + 5 * s), imgui.ImVec2(x + w + 3 * s, y + h + 5 * s),
        col(0, 0, 0, 0.35 * alpha), round)
    -- фон
    dl:AddRectFilled(p1, p2, col(0.42, 0.27, 0.82, 0.97 * alpha), round)
    -- лёгкий блик сверху
    dl:AddRectFilled(p1, imgui.ImVec2(x + w, y + h * 0.42), col(1, 1, 1, 0.07 * alpha), round)

    local gt0 = gunTexs[curWeapon]
    local cx, cy = x + w * CFG.gun_x + (gt0 and gt0.dx or 0) * h, y + h * 0.47   -- центр лучей следует за оружием
    local scx, scy = cx + (gt0 and gt0.sx or 0) * h, cy + (gt0 and gt0.sy or 0) * h   -- центр солнца (по самому диглу)
    local c = imgui.ImVec2(scx, scy)
    dl:PushClipRect(p1, p2, true)

    -- еле заметные белые точки под текстом и мелкие блёстки (слегка мерцают)
    for i, d in ipairs(DOTS) do
        local tw = 0.5 + 0.5 * math.sin(el * 1.4 + i * 1.7)
        dl:AddCircleFilled(imgui.ImVec2(x + d[1] * w, y + d[2] * h), d[3] * h,
            col(1, 1, 1, (0.08 + 0.08 * tw) * alpha), 20)
    end
    for i, d in ipairs(SPECK) do
        local tw = 0.5 + 0.5 * math.sin(el * 1.1 + i * 2.3)
        dl:AddCircleFilled(imgui.ImVec2(x + d[1] * w, y + d[2] * h), d[3] * h,
            col(1, 1, 1, (0.07 + 0.09 * tw) * alpha), 12)
    end

    -- оранжевые острые лучи (звезда), вращаются
    local L  = h * CFG.sun_radius
    local r0 = h * 0.21
    local n  = CFG.ray_count
    local period = 2 * math.pi / n
    local hw = period * 0.46                        -- половина ширины основания луча
    local rot = el * CFG.sun_speed
    local orange = col(1.0, 0.55, 0.10, alpha)
    -- звезда собрана из лучей-«ромбов» от центра без наложений:
    -- так при полупрозрачности (исчезновении) не проступает тёмный круг в середине
    for i = 0, n - 1 do
        local a  = rot + i * period
        local al, ar = a - period / 2, a + period / 2
        dl:AddQuadFilled(c,
            imgui.ImVec2(scx + math.cos(al) * r0, scy + math.sin(al) * r0),
            imgui.ImVec2(scx + math.cos(a) * L,  scy + math.sin(a) * L),
            imgui.ImVec2(scx + math.cos(ar) * r0, scy + math.sin(ar) * r0), orange)
    end

    -- белое свечение вокруг пистолета
    local gr = h * CFG.sun_glow
    for i = 7, 1, -1 do
        dl:AddCircleFilled(c, gr * i / 7, col(1, 1, 1, 0.06 * alpha), 48)
    end
    dl:PopClipRect()

    -- обводка плашки
    dl:AddRect(p1, p2, col(1, 1, 1, 0.16 * alpha), round, 15, 1.5 * s)

    -- оружие
    local gt = gunTexs[curWeapon]
    local gunTex, gunW, gunH, gk = gt and gt.tex, gt and gt.w or 1, gt and gt.h or 1, gt and gt.k or 1
    if gunTex then
        local m = h * CFG.gun_img_size * gk
        local ratio = gunW / gunH
        local hw, hh
        if ratio >= 1 then hw, hh = m / 2, m / 2 / ratio else hh, hw = m / 2, m / 2 * ratio end
        local gx, gy = cx + CFG.gun_img_dx * h, cy + CFG.gun_img_dy * h
        local ang = math.rad(CFG.gun_img_angle)
        local ca, sa = math.cos(ang), math.sin(ang)
        local function R(px, py) return imgui.ImVec2(gx + px * ca - py * sa, gy + px * sa + py * ca) end
        dl:AddImageQuad(gunTex, R(-hw, -hh), R(hw, -hh), R(hw, hh), R(-hw, hh),
            imgui.ImVec2(0, 0), imgui.ImVec2(1, 0), imgui.ImVec2(1, 1), imgui.ImVec2(0, 1),
            col(1, 1, 1, alpha))
    elseif curWeapon == 24 then
        drawDeagle(dl, cx, cy, h * CFG.gun_size, CFG.gun_angle, alpha)
    end
    end

    -- текст: размер задаём через font.Scale
    -- (в твоей версии mimgui нет AddText с параметром размера шрифта)
    local f = font or imgui.GetFont()
    local base = f.FontSize
    local oldScale = f.Scale

    local function textWidth(size, str)
        f.Scale = size / base
        imgui.PushFont(f)
        local v = imgui.CalcTextSize(str).x
        imgui.PopFont()
        return v
    end
    local function textAt(size, px, py, c, str)
        f.Scale = size / base
        imgui.PushFont(f)
        dl:AddText(imgui.ImVec2(px, py), c, str)
        imgui.PopFont()
    end

    local padX, maxNick, maxPhrase, nickFrac, phraseFrac, nickY, phraseY
    if st == 2 then
        padX = h * 0.33
        maxNick, maxPhrase = w * 0.62 - padX, w * 0.74 - padX
        nickFrac, phraseFrac = CFG.s2.nick_size, CFG.s2.phrase_size
        nickY, phraseY = 0.11, 0.62
    else
        padX = h * 0.26
        maxNick = w * 0.62 - padX          -- чтобы ник не залезал на пистолет
        maxPhrase = maxNick
        nickFrac, phraseFrac = CFG.nick_size, CFG.phrase_size
        nickY, phraseY = 0.07, 0.60
    end
    local nickSize = h * nickFrac
    local tw = textWidth(nickSize, killer)
    if tw > maxNick then nickSize = nickSize * maxNick / tw end
    local phraseSize = h * phraseFrac
    local pw = textWidth(phraseSize, phrase)               -- длинная фраза чуть сжимается
    if pw > maxPhrase then phraseSize = phraseSize * maxPhrase / pw end

    local shadowA = (st == 2) and 0.75 or 0.35
    -- ник (с мягкой тенью)
    textAt(nickSize, x + padX + 1.5 * s, y + h * nickY + 1.5 * s, col(0, 0, 0, shadowA * alpha), killer)
    textAt(nickSize, x + padX, y + h * nickY, col(1, 1, 1, alpha), killer)
    -- подпись
    if st == 2 then
        textAt(phraseSize, x + padX + 1.2 * s, y + h * phraseY + 1.2 * s, col(0, 0, 0, shadowA * alpha), phrase)
    end
    textAt(phraseSize, x + padX, y + h * phraseY, col(1, 1, 1, ((st == 2) and 1 or 0.92) * alpha), phrase)

    f.Scale = oldScale
end)

function main()
    while not isSampAvailable() do wait(100) end
    math.randomseed(os.time())

    -- тихий прогрев: раньше для этого нужно было вручную писать /killtest после каждого захода.
    -- Первый реальный показ плашки у mimgui дороже обычного (создание шрифтовой текстуры,
    -- текстур оружия и внутренних буферов), из-за чего в бою при первой смерти был микрофриз.
    -- Прогоняем этот первый показ один раз сами, невидимо, пока игрок ещё не в бою.
    wait(1000)
    warmup = true
    trigger('', curWeapon)
    -- тест без смерти: /killtest или /killtest Ник
    -- /killtest [24|31] [Ник]   (24 = дигл, 31 = M4)
    sampRegisterChatCommand('killtest', function(arg)
        local w, nick = arg:match('^(%d+)%s*(.*)$')
        w = tonumber(w)
        if not w then nick = arg end
        if not CFG.weapons[w or 24] then w = 24 end
        startTime = -100
        trigger((nick and nick ~= '') and nick or 'Warrior_Nemesiz', w or 24)
    end)
    -- смена стиля плашки: /cardstyle 1 (фиолетовый) или /cardstyle 2 (чёрный)
    sampRegisterChatCommand('cardstyle', function(arg)
        local n = tonumber(arg)
        if n ~= 1 and n ~= 2 then
            sampAddChatMessage('[KillCard] use /cardstyle 1 or /cardstyle 2 (now: ' .. CFG.style .. ')', 0xFFAA00)
            return
        end
        CFG.style = n
        lastIdx = 0
        saveStyle()
        sampAddChatMessage('[KillCard] style ' .. n, 0xFFAA00)
        startTime = -100                      -- чтобы превью не заблокировалось защитой от дубля
        trigger('Warrior_Nemesiz', curWeapon) -- показываем превью
    end)
    -- отладка: пишет в чат, откуда пришёл ник убийцы
    sampRegisterChatCommand('killdebug', function()
        debugOn = not debugOn
        sampAddChatMessage('[KillCard] debug ' .. (debugOn and 'ON' or 'OFF'), 0xFFAA00)
    end)

    -- запасной вариант: если события смерти не пришло, смотрим сами на смерть персонажа
    local wasDead = false
    while true do
        wait(0)
        local dead = isCharDead(PLAYER_PED)
        if dead and not wasDead then
            wasDead = true
            wait(700)                                    -- даём шанс обычным событиям
            if os.clock() - lastTrigger > 3 then
                fire(damagerNick(), 'healthPoll', damager.weapon)
            end
        elseif not dead then
            wasDead = false
        end
    end
end

function onExitScript(quitGame)
    if quitGame then return end
    for _, v in pairs(gunTexs) do
        if v.tex then pcall(imgui.ReleaseTexture, v.tex) end
    end
end