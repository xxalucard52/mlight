-- mlight: local dependencies in this script's Lua state.
do
    local dir = getWorkingDirectory() .. '\\mlight\\'
    package.path = package.path .. ';' .. dir .. 'lib\\?.lua;' .. dir .. '?.lua'
    package.cpath = package.cpath .. ';' .. dir .. 'lib\\?.dll'
end
script_name('PingMark')
script_version('4.4')

require 'lib.moonloader'
local vk = require 'vkeys'
local imgui = require 'imgui'
local inicfg = require 'inicfg'

local okSocket, socket = pcall(require, 'socket')

-- ===== НАСТРОЙКИ =====
local cfg = {
    key      = vk.VK_X,   -- клавиша для метки
    port     = 7777,      -- UDP порт (одинаковый у обоих)
    friendIp = nil,       -- Radmin IP друга, задаётся /pingip [ip]
    lifetime = 8,        -- сколько секунд живёт метка
    cooldown = 1,         -- пауза между отправками (сек)
    maxDist  = 400,       -- дальность луча от камеры
}
-- =====================

local marks = {}
local lastSend = -math.huge
local audioStreams = {}
local screenMarks = {}
local udp
local peers, roster = {}, {}
local lastHello, lastReply, latency = -math.huge, -math.huge, nil
local netStatus = ""
local maxPlayers = 11
local palette = {
    {255,180,110}, {85,210,255}, {255,90,105}, {105,230,120},
    {190,125,255}, {255,145,65}, {255,115,200}, {65,225,190},
    {120,150,255}, {205,235,90}, {225,225,235}
}
local ownSlot = 1
local function colorFor(slot)
    return palette[tonumber(slot)] or palette[2]
end

local cfgPath = getWorkingDirectory() .. '\\config\\pingmark_ip.txt'

local encoding = require 'encoding'
encoding.default = 'CP1251'
local u8 = encoding.UTF8
local status = ''
local function msg(text)
    status = text
end

local function validIp(ip)
    if type(ip) ~= 'string' then return false end
    local a, b, c, d = ip:match('^(%d+)%.(%d+)%.(%d+)%.(%d+)$')
    if not a then return false end
    for _, n in ipairs({ tonumber(a), tonumber(b), tonumber(c), tonumber(d) }) do
        if n > 255 then return false end
    end
    return true
end

local defaults = { key = vk.VK_X, clearKey = 0, port = 7777, friendIp = '',
    lifetime = 8, cooldown = 1, maxDist = 400, sound = 'pingmark.wav', volume = 65, soundEnabled = 1, ownSound = 0, schema = 4, mode = 1, password = '' }
local iniName = 'pingmark'
local settings = inicfg.load({ main = defaults }, iniName) or { main = defaults }
local menu = imgui.ImBool(false)
local ui = {
    mode = 1, password = imgui.ImBuffer(64), ip = imgui.ImBuffer(64), key = vk.VK_X, clearKey = 0,
    port = imgui.ImInt(7777), lifetime = imgui.ImInt(8),
    cooldown = imgui.ImFloat(1), maxDist = imgui.ImFloat(400),
    sound = imgui.ImBuffer(260), volume = imgui.ImInt(65), soundEnabled = imgui.ImBool(true), ownSound = imgui.ImBool(false)
}
local capturing = false
local heldKeys, pressedKeys = {}, {}
local page = 1

local function bounded(value, default, lo, hi, integer)
    local n = tonumber(value) or default
    if n ~= n then n = default end
    n = math.max(lo, math.min(hi, n))
    return integer and math.floor(n) or n
end

local function saveConfig()
    local data = { main = {} }
    for k, v in pairs(cfg) do data.main[k] = v end
    data.main.friendIp = cfg.friendIp or ''
    local ok, result = pcall(inicfg.save, data, iniName)
    return ok and result ~= false
end

local function loadConfig()
    local t = settings.main or {}
    cfg.key = bounded(t.key, defaults.key, 0, 254, true)
    cfg.clearKey = bounded(t.clearKey, 0, 0, 254, true)
    if cfg.clearKey == cfg.key then cfg.clearKey = 0 end
    cfg.port = bounded(t.port, defaults.port, 1, 65535, true)
    cfg.lifetime = bounded(t.lifetime, defaults.lifetime, 2, 60, true)
    local old = io.open(getWorkingDirectory() .. '\\config\\pingmark.ini', 'r')
    if old then
        local raw = old:read('*a'); old:close()
        if not raw:match('schema%s*=') and tonumber(t.lifetime) == 30 then cfg.lifetime = 8 end
    end
    cfg.schema = 4
    cfg.mode = bounded(t.mode, 1, 1, 3, true)
    cfg.password = tostring(t.password or ""):sub(1, 48)
    if cfg.password:find('[^%w_%-]') then cfg.password = '' end
    cfg.sound = tostring(t.sound or defaults.sound)
    cfg.volume = bounded(t.volume, 65, 0, 100, true)
    cfg.soundEnabled = tonumber(t.soundEnabled) == 0 and 0 or 1
    cfg.ownSound = tonumber(t.ownSound) == 1 and 1 or 0
    cfg.cooldown = bounded(t.cooldown, defaults.cooldown, 0, 60)
    cfg.maxDist = bounded(t.maxDist, defaults.maxDist, 1, 3000)
    if validIp(t.friendIp) then cfg.friendIp = t.friendIp end
    -- Import IP from the old version only when no INI exists.
    if not doesFileExist(getWorkingDirectory() .. '\\config\\pingmark.ini') then
        local f = io.open(cfgPath, 'r')
        if f then
            local ip = f:read('*l'); f:close()
            if validIp(ip) then cfg.friendIp = ip end
        end
    end
end

local function syncUI(t)
    ui.mode = t.mode or 1
    ui.password.v = t.password or ""
    ui.ip.v = t.friendIp or ''
    ui.key = t.key
    ui.clearKey = t.clearKey or 0
    ui.port.v = t.port
    ui.lifetime.v = t.lifetime
    ui.cooldown.v = t.cooldown
    ui.maxDist.v = t.maxDist
    ui.sound.v = u8(t.sound or defaults.sound)
    ui.volume.v = t.volume or 65
    ui.soundEnabled.v = t.soundEnabled == 1
    ui.ownSound.v = t.ownSound == 1
end

local function bindPort(port, mode)
    local new, err = socket.udp()
    if not new then return nil, err end
    new:settimeout(0)
    local ok, err = new:setsockname('*', mode == 3 and 0 or port)
    if not ok then new:close(); return nil, err end
    return new
end

local function applyUI()
    local ip = ui.ip.v:match('^%s*(.-)%s*$')
    if ip ~= '' and not validIp(ip) then
        status = 'Некорректный IPv4-адрес'; return
    end
    if ui.key ~= 0 and ui.key == ui.clearKey then
        status = 'Назначьте разные клавиши для установки и очистки'; return
    end
    if ui.mode == 3 and ip == '' then ip = '127.0.0.1' end
    local password = ui.password.v
    if #password > 48 or password:find('[^%w_%-]') then
        status = 'Пароль: до 48 латинских букв, цифр, _ или -'; return
    end
    local port = bounded(ui.port.v, cfg.port, 1, 65535, true)
    if not udp or (ui.mode == 3) ~= (cfg.mode == 3) or (ui.mode ~= 3 and port ~= cfg.port) then
        local new, err = bindPort(port, ui.mode)
        if not new then status = 'Ошибка открытия UDP-порта: ' .. tostring(err); return end
        if udp then udp:close() end
        udp = new
    end
    if cfg.mode ~= ui.mode or cfg.port ~= port or (cfg.friendIp or '') ~= ip or cfg.password ~= password then
        peers, roster = {}, {}
        lastHello, lastReply, latency = -math.huge, -math.huge, nil
        netStatus = ''
    end
    cfg.mode, cfg.password = ui.mode, password
    cfg.friendIp = ip ~= '' and ip or nil
    cfg.key = ui.key
    cfg.clearKey = ui.clearKey
    cfg.port = port
    cfg.lifetime = bounded(ui.lifetime.v, cfg.lifetime, 2, 60, true)
    cfg.cooldown = bounded(ui.cooldown.v, cfg.cooldown, 0, 60)
    cfg.maxDist = bounded(ui.maxDist.v, cfg.maxDist, 1, 3000)
    cfg.sound = u8:decode(ui.sound.v)
    cfg.volume = ui.volume.v
    cfg.soundEnabled = ui.soundEnabled.v and 1 or 0
    cfg.ownSound = ui.ownSound.v and 1 or 0
    syncUI(cfg)
    status = saveConfig() and 'Настройки сохранены' or 'Настройки применены, но INI не сохранён'
end

local function keyName(key)
    if key == 0 then return "Не назначена" end
    local mouseNames = {[1]="ЛКМ", [2]="ПКМ", [4]="СКМ", [5]="Mouse 4", [6]="Mouse 5"}
    if mouseNames[key] then return mouseNames[key] end
    if vk.id_to_name then
        local ok, name = pcall(vk.id_to_name, key)
        if ok and name then return name end
    end
    if key >= 65 and key <= 90 or key >= 48 and key <= 57 then
        return string.char(key)
    end
    return string.format('VK 0x%02X', key)
end

-- Луч камеры с поправкой на положение прицела
local function getAimPoint()
    local cx, cy, cz = getActiveCameraCoordinates()
    local tx, ty, tz = getActiveCameraPointAt()
    -- LOCKTARGET: учитываем игровую клавишу прицеливания, а не только ПКМ.
    local aiming = isKeyDown(vk.VK_RBUTTON)
    if type(getGameKeyState) == 'function' then
        aiming = aiming or getGameKeyState(6) ~= 0
    end
    local weapon = getCurrentCharWeapon(PLAYER_PED)
    if aiming and weapon >= 22 and weapon <= 38 then
        local w, h = getScreenResolution()
        local ax, ay = 0.53, 0.40
        -- Снайперская винтовка и ракетницы используют центральный прицел.
        if weapon == 34 or weapon == 35 or weapon == 36 then
            ax, ay = 0.5, 0.5
        end
        local ok, x, y, z = pcall(convertScreenCoordsToWorld3D, w * ax, h * ay, 10.0)
        if ok and type(x) == 'number' and type(y) == 'number' and type(z) == 'number' then
            tx, ty, tz = x, y, z
        end
    end
    local dx, dy, dz = tx - cx, ty - cy, tz - cz
    local len = math.sqrt(dx * dx + dy * dy + dz * dz)
    if len == 0 then return nil end
    dx, dy, dz = dx / len, dy / len, dz / len

    local ex, ey, ez = cx + dx * cfg.maxDist, cy + dy * cfg.maxDist, cz + dz * cfg.maxDist
    local ok, col = processLineOfSight(cx, cy, cz, ex, ey, ez, true, false, false, true, false, false, false, false)
    if ok and col and col.pos then
        return col.pos[1], col.pos[2], col.pos[3]
    end
    return nil
end

local function releaseSound()
    for i = #audioStreams, 1, -1 do
        pcall(releaseAudioStream, audioStreams[i])
        audioStreams[i] = nil
    end
end

local function cleanupSounds()
    for i = #audioStreams, 1, -1 do
        local handle = audioStreams[i]
        local ok, state = pcall(getAudioStreamState, handle)
        if ok and state == -1 then
            pcall(releaseAudioStream, handle)
            table.remove(audioStreams, i)
        end
    end
end

local function playSound(name, volume, fallback)
    local path = name or ''
    if not path:match('^%a:[/\\]') and not path:match('^[/\\]') then
        path = getWorkingDirectory() .. '\\' .. path
    end
    if name and name ~= '' and doesFileExist(path) then
        local ok, handle = pcall(loadAudioStream, path)
        if ok and handle and handle ~= 0 and handle ~= -1 then
            local played = pcall(function()
                setAudioStreamVolume(handle, math.max(0, math.min(100, volume)) / 100)
                setAudioStreamState(handle, 1)
            end)
            if played then
                audioStreams[#audioStreams + 1] = handle
                return true
            end
            pcall(releaseAudioStream, handle)
        end
    end
    if fallback then addOneOffSound(0, 0, 0, 1058) end
    return false
end

local function addMark(x, y, z, remote, slot)
    if not x or not y or not z or math.abs(x)>20000 or math.abs(y)>20000 or math.abs(z)>20000 then return end
    if #marks >= 24 then removeBlip(marks[1].blip); table.remove(marks, 1) end
    local blip = addBlipForCoord(x, y, z)
    changeBlipColour(blip, 0xFF0000FF)
    changeBlipScale(blip, 2)
    local now = socket.gettime()
    table.insert(marks, { blip = blip, x = x, y = y, z = z, remote = remote, slot = slot,
        born = now, expire = now + cfg.lifetime, duration = cfg.lifetime })
end

local function removeAllMarks()
    for _, m in ipairs(marks) do removeBlip(m.blip) end
    marks = {}
    screenMarks = {}
end

-- UDP room protocol: PM5, with source endpoint registration and heartbeat.
local function ownName()
    local ok, id = sampGetPlayerIdByCharHandle(PLAYER_PED)
    local name = ok and sampGetPlayerNickname(id) or 'Player'
    return tostring(name or 'Player'):gsub('[^%w_%-]', '_'):sub(1,24)
end

local function activeCount()
    local count = 0
    for _ in pairs(peers) do count = count + 1 end
    return count
end

local function roomNames()
    local names = {'1=' .. ownName()}
    for _, peer in pairs(peers) do names[#names+1] = peer.slot .. '=' .. peer.name end
    return table.concat(names, ',')
end

local function broadcast(data, except)
    for id, peer in pairs(peers) do
        if id ~= except then udp:sendto(data, peer.ip, peer.port) end
    end
end

local function remoteMark(x,y,z,slot)
    x,y,z = tonumber(x),tonumber(y),tonumber(z)
    if not x or not y or not z or math.abs(x)>20000 or math.abs(y)>20000 or math.abs(z)>20000 then return false end
    addMark(x,y,z,true,slot)
    if cfg.soundEnabled == 1 then playSound(cfg.sound,cfg.volume,true) end
    return true
end

local function sendMark(x,y,z)
    if not udp then return end
    local payload = string.format('%.1f:%.1f:%.1f',x,y,z)
    if cfg.mode == 2 then
        broadcast('PM5:M:1:' .. payload)
    elseif cfg.friendIp then
        if cfg.mode == 3 then
            if socket.gettime()-lastReply <= 12 then udp:sendto('PM5:P:' .. payload,cfg.friendIp,cfg.port) end
        else
            udp:sendto('PING:' .. payload,cfg.friendIp,cfg.port)
        end
    end
end

local coords = '(%-?%d+%.?%d*):(%-?%d+%.?%d*):(%-?%d+%.?%d*)'
local function receiveMarks()
    if not udp then return end
    local now = socket.gettime()
    if cfg.mode == 2 then
        for id, peer in pairs(peers) do if now-peer.seen > 12 then peers[id] = nil end end
    elseif cfg.mode == 3 and cfg.friendIp and now-lastHello >= 2 then
        lastHello = now
        udp:sendto('PM5:H:' .. cfg.password .. ':' .. ownName() .. ':' .. string.format('%.3f',now),cfg.friendIp,cfg.port)
    end
    for _ = 1, 64 do
        local data, ip, port = udp:receivefrom()
        if not data then break end
        if #data <= 1024 then
            if cfg.mode == 1 and ip == cfg.friendIp then
                local x,y,z = data:match('^PING:' .. coords .. '$')
                if x then remoteMark(x,y,z) end
            elseif cfg.mode == 2 then
                local id = ip .. ':' .. port
                local password,name,stamp = data:match('^PM5:H:([%w_%-]*):([%w_%-]+):(%d+%.%d+)$')
                if password then
                    if password ~= cfg.password then
                        udp:sendto('PM5:E:password',ip,port)
                    elseif #name <= 24 and (peers[id] or activeCount() < maxPlayers-1) then
                        local peer = peers[id]
                        if not peer then
                            local used = {[1]=true}
                            for _, other in pairs(peers) do used[other.slot] = true end
                            for slot = 2, #palette do
                                if not used[slot] then
                                    peer = {ip=ip,port=port,lastMark=-math.huge,slot=slot}
                                    break
                                end
                            end
                        end
                        peer.name,peer.seen = name,now
                        peers[id] = peer
                        udp:sendto('PM5:A:' .. stamp .. ':' .. peer.slot .. ':' .. roomNames(),ip,port)
                    else
                        udp:sendto('PM5:E:full',ip,port)
                    end
                elseif peers[id] then
                    local x,y,z = data:match('^PM5:P:' .. coords .. '$')
                    local peer = peers[id]
                    if x and now-peer.lastMark >= 0.15 and remoteMark(x,y,z,peer.slot) then
                        peer.lastMark = now
                        broadcast('PM5:M:' .. peer.slot .. ':' .. x .. ':' .. y .. ':' .. z,id)
                    end
                end
            elseif cfg.mode == 3 and ip == cfg.friendIp and port == cfg.port then
                local stamp,slot,names = data:match('^PM5:A:(%d+%.%d+):(%d+):([%w_,=%-]+)$')
                if stamp and palette[tonumber(slot)] then
                    ownSlot = tonumber(slot)
                    lastReply,latency = now,math.max(0,math.floor((now-tonumber(stamp))*1000+0.5))
                    netStatus,roster = '',{}
                    for n,name in names:gmatch('(%d+)=([%w_%-]+)') do
                        if #roster < maxPlayers and palette[tonumber(n)] then roster[#roster+1] = {name=name,slot=tonumber(n)} end
                    end
                elseif data == 'PM5:E:password' or data == 'PM5:E:full' then
                    lastReply = -math.huge
                    netStatus = data == 'PM5:E:password' and 'Неверный пароль' or 'Комната заполнена'
                elseif now-lastReply <= 12 then
                    local slot,x,y,z = data:match('^PM5:M:(%d+):' .. coords .. '$')
                    if slot and palette[tonumber(slot)] and tonumber(slot) ~= ownSlot then remoteMark(x,y,z,tonumber(slot)) end
                end
            end
        end
    end
end

-- Screen-space overlay: no world depth test or visibility raycast.
local function rgba(r,g,b,a)
    return math.floor(a)*16777216 + b*65536 + g*256 + r
end
local function drawMarks()
    if #screenMarks == 0 then return end
    local w,h = getScreenResolution()
    local V = imgui.ImVec2
    local F = imgui.WindowFlags
    imgui.SetNextWindowPos(V(0,0), imgui.Cond.Always)
    imgui.SetNextWindowSize(V(w,h), imgui.Cond.Always)
    imgui.PushStyleVar(imgui.StyleVar.WindowPadding, V(0,0))
    imgui.PushStyleColor(imgui.Col.WindowBg, imgui.ImVec4(0,0,0,0))
    imgui.Begin('##PingMarkOverlay', nil, F.NoTitleBar + F.NoResize + F.NoMove + F.NoScrollbar + F.NoScrollWithMouse + F.NoInputs + F.NoSavedSettings + F.NoFocusOnAppearing + F.NoBringToFrontOnFocus)
    local dl = imgui.GetWindowDrawList()
    for _,m in ipairs(screenMarks) do
        local x,y = m.sx,m.sy
        local a = math.floor(255*m.alpha)
        local r,g,b = 255,210,65
        if m.remote then r,g,b = unpack(colorFor(m.slot or 2)) end
        local c = rgba(r,g,b,a)
        local shadow = rgba(10,14,20,math.floor(a*0.85))
        local size = 10 + 3*m.pulse
        local top,right,bottom,left = V(x,y-size),V(x+size,y),V(x,y+size),V(x-size,y)
        dl:AddTriangleFilled(top,right,bottom,shadow)
        dl:AddTriangleFilled(top,bottom,left,shadow)
        dl:AddLine(top,right,c,2); dl:AddLine(right,bottom,c,2)
        dl:AddLine(bottom,left,c,2); dl:AddLine(left,top,c,2)
        dl:AddCircleFilled(V(x,y), 2.5,c,12)
        dl:AddLine(V(x,y+size+2),V(x,y+size+7),c,1.5)
        local label = string.format('%d m', math.floor(m.dist+0.5))
        local ts = imgui.CalcTextSize(label)
        local half = math.max(25,ts.x/2+8)
        local yy = y+size+8
        dl:AddRectFilled(V(x-half,yy),V(x+half,yy+ts.y+10),shadow,5)
        dl:AddText(V(x-ts.x/2,yy+3),rgba(255,255,255,a),label)
        dl:AddLine(V(x-half+5,yy+ts.y+7),V(x-half+5+(half*2-10)*m.progress,yy+ts.y+7),c,2)
    end
    imgui.End()
    imgui.PopStyleColor()
    imgui.PopStyleVar()
end

local menuFont
local function initMenuFont()
    imgui.SwitchContext()
    local io = imgui.GetIO()
    local path = (os.getenv('WINDIR') or 'C:\\Windows') .. '\\Fonts\\arial.ttf'
    if doesFileExist(path) then
        local ok, f = pcall(function()
            return io.Fonts:AddFontFromFileTTF(path, 14, nil, io.Fonts:GetGlyphRangesCyrillic())
        end)
        if ok then menuFont = f end
    end
end

local function pushMenuStyle()
    local count = 0
    if imgui.Col.Text ~= nil then imgui.PushStyleColor(imgui.Col.Text, imgui.ImVec4(1.00, 1.00, 1.00, 1.00)); count = count + 1 end
    if imgui.Col.TextDisabled ~= nil then imgui.PushStyleColor(imgui.Col.TextDisabled, imgui.ImVec4(1.00, 1.00, 1.00, 0.20)); count = count + 1 end
    if imgui.Col.WindowBg ~= nil then imgui.PushStyleColor(imgui.Col.WindowBg, imgui.ImVec4(0.07, 0.07, 0.09, 1.00)); count = count + 1 end
    if imgui.Col.PopupBg ~= nil then imgui.PushStyleColor(imgui.Col.PopupBg, imgui.ImVec4(0.07, 0.07, 0.09, 1.00)); count = count + 1 end
    if imgui.Col.Border ~= nil then imgui.PushStyleColor(imgui.Col.Border, imgui.ImVec4(0, 0, 0, 1.00)); count = count + 1 end
    if imgui.Col.SliderGrab ~= nil then imgui.PushStyleColor(imgui.Col.SliderGrab, imgui.ImVec4(0.90, 0.90, 0.90, 1.00)); count = count + 1 end
    if imgui.Col.SliderGrabActive ~= nil then imgui.PushStyleColor(imgui.Col.SliderGrabActive, imgui.ImVec4(0.70, 0.70, 0.70, 1.00)); count = count + 1 end
    if imgui.Col.BorderShadow ~= nil then imgui.PushStyleColor(imgui.Col.BorderShadow, imgui.ImVec4(0.00, 0.00, 0.00, 0.00)); count = count + 1 end
    if imgui.Col.ScrollbarBg ~= nil then imgui.PushStyleColor(imgui.Col.ScrollbarBg, imgui.ImVec4(0, 0, 0, 0.90)); count = count + 1 end
    if imgui.Col.ScrollbarGrab ~= nil then imgui.PushStyleColor(imgui.Col.ScrollbarGrab, imgui.ImVec4(1, 1, 1, 1.00)); count = count + 1 end
    if imgui.Col.ScrollbarGrabHovered ~= nil then imgui.PushStyleColor(imgui.Col.ScrollbarGrabHovered, imgui.ImVec4(1, 1, 1, 1.00)); count = count + 1 end
    if imgui.Col.ScrollbarGrabActive ~= nil then imgui.PushStyleColor(imgui.Col.ScrollbarGrabActive, imgui.ImVec4(1, 1, 1, 1.00)); count = count + 1 end
    if imgui.Col.CheckMark ~= nil then imgui.PushStyleColor(imgui.Col.CheckMark, imgui.ImVec4(1.00, 1.00, 1.00, 1.00)); count = count + 1 end
    if imgui.Col.TextSelectedBg ~= nil then imgui.PushStyleColor(imgui.Col.TextSelectedBg, imgui.ImVec4(0.80, 0.80, 0.80, 0.80)); count = count + 1 end
    if imgui.Col.Button ~= nil then imgui.PushStyleColor(imgui.Col.Button, imgui.ImVec4(0, 0, 0, 1.00)); count = count + 1 end
    if imgui.Col.ButtonHovered ~= nil then imgui.PushStyleColor(imgui.Col.ButtonHovered, imgui.ImVec4(0.22, 0.22, 0.26, 1.00)); count = count + 1 end
    if imgui.Col.ButtonActive ~= nil then imgui.PushStyleColor(imgui.Col.ButtonActive, imgui.ImVec4(0.32, 0.32, 0.36, 1.00)); count = count + 1 end
    if imgui.Col.TitleBg ~= nil then imgui.PushStyleColor(imgui.Col.TitleBg, imgui.ImVec4(0.07, 0.07, 0.09, 1.00)); count = count + 1 end
    if imgui.Col.TitleBgActive ~= nil then imgui.PushStyleColor(imgui.Col.TitleBgActive, imgui.ImVec4(0.07, 0.07, 0.09, 1.00)); count = count + 1 end
    if imgui.Col.FrameBg ~= nil then imgui.PushStyleColor(imgui.Col.FrameBg, imgui.ImVec4(0.20, 0.20, 0.24, 1)); count = count + 1 end
    if imgui.Col.FrameBgHovered ~= nil then imgui.PushStyleColor(imgui.Col.FrameBgHovered, imgui.ImVec4(0.20, 0.20, 0.24, 1)); count = count + 1 end
    if imgui.Col.FrameBgActive ~= nil then imgui.PushStyleColor(imgui.Col.FrameBgActive, imgui.ImVec4(0.20, 0.20, 0.24, 1)); count = count + 1 end
    if imgui.Col.Header ~= nil then imgui.PushStyleColor(imgui.Col.Header, imgui.ImVec4(0, 0, 0, 1)); count = count + 1 end
    if imgui.Col.HeaderHovered ~= nil then imgui.PushStyleColor(imgui.Col.HeaderHovered, imgui.ImVec4(0, 0, 0, 1)); count = count + 1 end
    if imgui.Col.HeaderActive ~= nil then imgui.PushStyleColor(imgui.Col.HeaderActive, imgui.ImVec4(0, 0, 0, 1)); count = count + 1 end
    local vars = 0
    if imgui.StyleVar.WindowRounding ~= nil then imgui.PushStyleVar(imgui.StyleVar.WindowRounding, 5.0); vars = vars + 1 end
    if imgui.StyleVar.ChildRounding ~= nil then imgui.PushStyleVar(imgui.StyleVar.ChildRounding, 5.0); vars = vars + 1 end
    if imgui.StyleVar.FrameRounding ~= nil then imgui.PushStyleVar(imgui.StyleVar.FrameRounding, 5.0); vars = vars + 1 end
    if imgui.StyleVar.FramePadding ~= nil then imgui.PushStyleVar(imgui.StyleVar.FramePadding, imgui.ImVec2(8, 5)); vars = vars + 1 end
    if imgui.StyleVar.WindowPadding ~= nil then imgui.PushStyleVar(imgui.StyleVar.WindowPadding, imgui.ImVec2(12, 12)); vars = vars + 1 end
    if imgui.StyleVar.ButtonTextAlign ~= nil then imgui.PushStyleVar(imgui.StyleVar.ButtonTextAlign, imgui.ImVec2(0.5, 0.5)); vars = vars + 1 end
    if imgui.StyleVar.WindowTitleAlign ~= nil then imgui.PushStyleVar(imgui.StyleVar.WindowTitleAlign, imgui.ImVec2(0.5, 0.5)); vars = vars + 1 end
    if imgui.StyleVar.GrabMinSize ~= nil then imgui.PushStyleVar(imgui.StyleVar.GrabMinSize, 12); vars = vars + 1 end
    if imgui.StyleVar.GrabRounding ~= nil then imgui.PushStyleVar(imgui.StyleVar.GrabRounding, 15); vars = vars + 1 end
    return count, vars
end

local function coloredName(name, slot, isOwn)
    local c = colorFor(slot)
    imgui.TextColored(imgui.ImVec4(c[1]/255,c[2]/255,c[3]/255,1), name .. (isOwn and ' (вы)' or ''))
end

-- Keyboard and mouse input via Windows messages. One virtual key per bind.
local mouseDown = {[0x0201]=1, [0x0204]=2, [0x0207]=4}
local mouseUp = {[0x0202]=1, [0x0205]=2, [0x0208]=4}
local swallowedKeys = {}
addEventHandler('onWindowMessage', function(message, wparam, lparam)
    if message == 0x0008 or (message == 0x001C and wparam == 0) then
        heldKeys, pressedKeys, swallowedKeys = {}, {}, {}
        capturing = false
        return
    end
    local key, down
    if message == 0x0100 or message == 0x0104 then
        key, down = wparam, true
    elseif message == 0x0101 or message == 0x0105 then
        key, down = wparam, false
    elseif mouseDown[message] then
        key, down = mouseDown[message], true
    elseif mouseUp[message] then
        key, down = mouseUp[message], false
    elseif message == 0x020B or message == 0x020C then
        local button = math.floor(wparam / 65536) % 65536
        if button ~= 1 and button ~= 2 then return end
        key, down = button + 4, message == 0x020B
    else
        return
    end
    if key < 1 or key > 254 then return end
    if not down then
        heldKeys[key] = nil
        if swallowedKeys[key] then
            swallowedKeys[key] = nil
            consumeWindowMessage(true, false)
        end
        return
    end
    if heldKeys[key] then
        if swallowedKeys[key] then consumeWindowMessage(true, false) end
        return
    end
    heldKeys[key] = true
    if menu.v and capturing then
        local field = capturing
        capturing = false
        if key == 8 then
            ui[field] = 0
        elseif key ~= 27 then
            local other = field == 'key' and 'clearKey' or 'key'
            if ui[other] == key then
                status = 'Эта кнопка уже назначена другому действию'
            else
                ui[field] = key
                status = 'Бинд изменён. Нажмите «Сохранить».'
            end
        end
        swallowedKeys[key] = true
        consumeWindowMessage(true, false)
    elseif not menu.v then
        -- Do not queue actions while typing, in dialogs or using the cursor.
        if not sampIsChatInputActive() and not sampIsDialogActive() and not sampIsCursorActive() then
            pressedKeys[key] = true
        end
    end
end)

local function bindButton(field, label)
    imgui.Text(label)
    if imgui.Button(capturing == field and 'Нажмите клавишу...##' .. field or keyName(ui[field]) .. '##' .. field, imgui.ImVec2(-1, 30)) then
        capturing = capturing ~= field and field or false

    end
end

function imgui.OnDrawFrame()
    drawMarks()
    if not menu.v then return end
    local colors, vars = pushMenuStyle()
    if menuFont then imgui.PushFont(menuFont) end
    local w,h = getScreenResolution()
    local width, height = math.min(540,w-24), math.min(480,h-24)
    imgui.SetNextWindowPos(imgui.ImVec2((w-width)/2,(h-height)/2), imgui.Cond.FirstUseEver)
    imgui.SetNextWindowSize(imgui.ImVec2(width,height), imgui.Cond.Always)
    if imgui.Begin('PingMark | Настройки', menu, imgui.WindowFlags.NoResize + imgui.WindowFlags.NoCollapse) then
        local tabs = {'Основное', 'Метки и бинды', 'Звук'}
        local tw = (imgui.GetContentRegionAvail().x - 16)/3
        for i = 1, 3 do
            if i > 1 then imgui.SameLine() end
            if page == i then imgui.PushStyleColor(imgui.Col.Button, imgui.ImVec4(0.30,0.30,0.34,1)) end
            local clicked = imgui.Button(tabs[i], imgui.ImVec2(tw,32))
            if page == i then imgui.PopStyleColor() end
            if clicked then page = i; capturing = false end
        end
        imgui.Separator()
        imgui.BeginChild('##settings_body', imgui.ImVec2(0, math.max(80,imgui.GetContentRegionAvail().y-125)), false)
        imgui.PushItemWidth(-1)
        if page == 1 then
            imgui.Text('Режим подключения')
            local modes = {'Прямое', 'Хост', 'Клиент'}
            local mw = (imgui.GetContentRegionAvail().x-16)/3
            for i=1,3 do
                if i>1 then imgui.SameLine() end
                if ui.mode == i then imgui.PushStyleColor(imgui.Col.Button,imgui.ImVec4(0.30,0.30,0.34,1)) end
                local clicked = imgui.Button(modes[i],imgui.ImVec2(mw,28))
                if ui.mode == i then imgui.PopStyleColor() end
                if clicked then
                    ui.mode = i
                    if i == 3 then ui.ip.v = '127.0.0.1' end
                end
            end
            if ui.mode ~= 2 then
                imgui.Text(ui.mode == 3 and 'Адрес хоста / Porthole' or 'IP друга в Radmin VPN')
                imgui.InputText('##ip',ui.ip)
            end
            imgui.Text(ui.mode == 3 and 'Порт подключения (из Porthole)' or 'UDP-порт')
            imgui.InputInt('##port',ui.port)
            if ui.mode ~= 1 then
                imgui.Text('Пароль комнаты (необязательно)')
                imgui.InputText('##password',ui.password,imgui.InputTextFlags and imgui.InputTextFlags.Password or 0)
            end
            if ui.mode == 2 then
                imgui.TextWrapped('Сохраните настройки, затем откройте этот UDP-порт в Porthole и передайте код друзьям.')
            elseif ui.mode == 3 then
                imgui.TextWrapped('Войдите по коду в Porthole. Укажите 127.0.0.1 и локальный UDP-порт из Porthole. Для Radmin укажите IP хоста.')
            else
                imgui.TextWrapped('Прямой обмен с одним другом. Укажите его IP и одинаковый порт.')
            end
            imgui.Separator()
            if cfg.mode == 2 then
                imgui.Text('Хост | Игроков: '..(activeCount()+1)..'/'..maxPlayers)
                coloredName(ownName()..' (хост)',1,true)
                for _,peer in pairs(peers) do coloredName(peer.name,peer.slot,false) end
            elseif cfg.mode == 3 then
                local connected = socket.gettime()-lastReply <= 12
                imgui.Text(connected and ('Подключено | '..tostring(latency)..' мс') or (netStatus ~= '' and netStatus or 'Ожидание хоста...'))
                if connected then
                    imgui.Text('Игроков: '..#roster..'/'..maxPlayers)
                    for _,member in ipairs(roster) do coloredName(member.name,member.slot,member.slot == ownSlot) end
                end
            else
                imgui.TextWrapped('Прямой режим | IP: '..(cfg.friendIp or 'не указан'))
            end
        elseif page == 2 then
            bindButton('key', 'Установка метки')
            bindButton('clearKey', 'Очистка всех меток')
            imgui.TextWrapped('Одна кнопка на действие. Поддерживаются ЛКМ, ПКМ, СКМ и Mouse 4/5. Backspace: удалить. Esc: отменить. Сохраните изменения.')
            imgui.Text('Время жизни (сек.)')
            imgui.SliderInt('##lifetime', ui.lifetime, 2, 60)
            imgui.Text('Задержка между метками (сек.)')
            imgui.SliderFloat('##cooldown', ui.cooldown, 0, 10, '%.1f')
            imgui.Text('Дальность установки (м)')
            imgui.SliderFloat('##distance', ui.maxDist, 1, 3000, '%.0f')
        else
            imgui.Checkbox('Включить звук', ui.soundEnabled)
            imgui.Checkbox('Звук своих меток', ui.ownSound)
            imgui.Text('Имя или путь к файлу (WAV / MP3)')
            imgui.InputText('##sound', ui.sound)
            imgui.Text('Громкость (%)')
            imgui.SliderInt('##volume', ui.volume, 0, 100)
            if imgui.Button('Проверить звук', imgui.ImVec2(-1,28)) then
                status = playSound(u8:decode(ui.sound.v), ui.volume.v, false) and 'Звук воспроизведён' or 'Не удалось загрузить файл звука'
            end
            imgui.Separator()
            imgui.Text('Как установить свой звук:')
            imgui.TextWrapped('Звук нужно положить рядом с файлом в moonloader.')
            imgui.TextWrapped('Папка: ' .. u8(getWorkingDirectory()))
        end
        imgui.PopItemWidth()
        imgui.EndChild()
        imgui.Separator()
        imgui.PushStyleColor(imgui.Col.Button, imgui.ImVec4(0.40,0.16,0.18,1))
        imgui.PushStyleColor(imgui.Col.ButtonHovered, imgui.ImVec4(0.55,0.23,0.25,1))
        if imgui.Button('Очистить все маркеры (' .. #marks .. ')##clear', imgui.ImVec2(-1,32)) then
            removeAllMarks(); status = 'Все метки удалены'
        end
        imgui.PopStyleColor(2)
        local bw = (imgui.GetContentRegionAvail().x-8)/2
        if imgui.Button('Сохранить', imgui.ImVec2(bw,30)) then capturing = false; applyUI() end
        imgui.SameLine()
        if imgui.Button('Сбросить', imgui.ImVec2(bw,30)) then
            capturing = false; syncUI(defaults); status = 'Настройки сброшены. Нажмите «Сохранить».'
        end
        imgui.TextWrapped(status ~= '' and status or 'Изменения вступают в силу после сохранения.')
    end
    imgui.End()
    if menuFont then imgui.PopFont() end
    imgui.PopStyleVar(vars)
    imgui.PopStyleColor(colors)
end

function main()
    while not isSampLoaded() do wait(100) end
    while not isSampAvailable() do wait(100) end

    if not okSocket then
        msg('Библиотека socket не найдена. Установите LuaSocket для MoonLoader.')
        return
    end

    initMenuFont()
    loadConfig()
    syncUI(cfg)
    local err
    udp, err = bindPort(cfg.port, cfg.mode)
    if not udp then
        msg('Не удалось открыть UDP-порт ' .. cfg.port .. ': ' .. tostring(err) .. '. Измените режим или порт в /pingmenu.')
    end
    saveConfig()
    imgui.Process = false
    sampRegisterChatCommand('pingmenu', function()
        menu.v = not menu.v
        pressedKeys = {}
        capturing = false
        if menu.v then syncUI(cfg); status = '' end
    end)

    sampRegisterChatCommand('pingip', function(arg)
        arg = arg and arg:match('^%s*(%S+)') or nil
        if validIp(arg) then
            peers, roster = {}, {}
            lastHello, lastReply, latency = -math.huge, -math.huge, nil
            cfg.friendIp = arg
            ui.ip.v = arg
            if not saveConfig() then msg('Не удалось сохранить INI') end
            msg('IP друга: ' .. arg)
        else
            msg('Использование: /pingip 26.x.x.x (IP друга в Radmin VPN)')
        end
    end)

    sampRegisterChatCommand('pingclear', function()
        removeAllMarks()
        msg('Метки удалены')
    end)

    msg('Загружен (UDP-порт ' .. cfg.port .. '). IP друга: ' .. (cfg.friendIp or 'не указан') .. '. Настройки: /pingmenu')

    while true do
        wait(0)
        cleanupSounds()

        imgui.Process = menu.v or #screenMarks > 0
        imgui.ShowCursor = menu.v
        imgui.DisableInput = not menu.v
        if not menu.v then capturing = false end
        local frameKeys = pressedKeys
        pressedKeys = {}

        if not menu.v and cfg.clearKey ~= 0 and frameKeys[cfg.clearKey] and not sampIsChatInputActive() and not sampIsDialogActive() and not sampIsCursorActive() then
            removeAllMarks()
        end

        if not menu.v and socket.gettime() - lastSend >= cfg.cooldown and cfg.key ~= 0 and frameKeys[cfg.key] and not sampIsChatInputActive() and not sampIsDialogActive() and not sampIsCursorActive() then
            local x, y, z = getAimPoint()
            if x then
                addMark(x, y, z, false)
                if cfg.soundEnabled == 1 and cfg.ownSound == 1 then playSound(cfg.sound, cfg.volume, true) end
                sendMark(x, y, z)
                lastSend = socket.gettime()
            end
        end

        receiveMarks()

        screenMarks = {}
        local now = socket.gettime()
        local px, py, pz = getCharCoordinates(PLAYER_PED)
        local w,h = getScreenResolution()
        for i = #marks, 1, -1 do
            local m = marks[i]
            if now >= m.expire then
                removeBlip(m.blip)
                table.remove(marks, i)
            elseif isPointOnScreen(m.x, m.y, m.z + 0.35, 0.0) then
                local sx, sy = convert3DCoordsToScreen(m.x, m.y, m.z + 0.35)
                if sx and sy and sx >= 15 and sx <= w-15 and sy >= 15 and sy <= h-40 then
                    screenMarks[#screenMarks+1] = {sx=sx, sy=sy, remote=m.remote, slot=m.slot,
                        dist=getDistanceBetweenCoords3d(px,py,pz,m.x,m.y,m.z),
                        alpha=math.min(1,(now-m.born)/0.15,(m.expire-now)/1.2),
                        pulse=math.max(0,1-(now-m.born)/0.35),
                        progress=(m.expire-now)/m.duration}
                end
            end
        end
        imgui.Process = menu.v or #screenMarks > 0
    end
end

function onScriptTerminate(scr, quit)
    if scr == thisScript() then
        imgui.Process = false
        removeAllMarks()
        if udp then udp:close() end
        releaseSound()
        imgui.ShowCursor = false
        imgui.DisableInput = false
    end
end
