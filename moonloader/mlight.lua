-- mlight | MoonLoader 0.26+ | UTF-8
script_name('mlight')
script_author('mlight')
local VERSION = '1.1.2'
script_version(VERSION)
require 'lib.moonloader'

local root = getWorkingDirectory() .. '\\'
local dir = root .. 'mlight\\'
local ini = dir .. 'settings.ini'
package.path = dir .. 'lib\\?.lua;' .. package.path
package.cpath = package.cpath .. ';' .. dir .. 'lib\\?.dll'
local ui = require 'imgui'
local enc = require 'encoding'
enc.default = 'CP1251'
local utf = enc.UTF8
local fa = require 'faIcons'
local loginEdit
local V, C = ui.ImVec2, ui.ImVec4
local open = ui.ImBool(false)
local group, page = 1, 1
local rows, prefs, color = {}, {}, nil
local dark, dirty, lastChange = true, false, 0
local pending, refresh, popup = {}, false, nil
local alert, expires = '', 0
local login = 'autologin.lua'
local passwordBuffer = ui.ImBuffer(1024)
local passwordState, revealed = nil, false
local function clearPassword()
    passwordBuffer.v = ''
    passwordState, revealed = nil, false
end
local once = '!.chathider.lua'

-- Page, order, display name, help.
local catalog = {
    ['binder.lua'] = {1,1,'Биндер','/bind или /binder'},
    ['keyboard_4.0.lua'] = {1,2,'Клавиатура и мышь','/keyboard'},
    ['gdmlogo.lua'] = {1,3,'Логотип и время','/gdmtime — сдвиг часов в секундах'},
    ['time_logo_hide_2.0.lua'] = {1,4,'Скрыть серверный HUD','Фильтр времени, даты и логотипа сервера.'},
    ['chathide.lua'] = {1,5,'Фильтр сообщений','Скрывает сообщения о смерти. /hidedebug'},
    [once] = {1,6,'Чистый чат при входе','Запуск при старте игры. Завершается после входа.'},
    ['ghettotablo.lua'] = {2,1,'Табло капта 2k24/2k26','/tablemode 24/26 — вид; /tabletest1 и /tabletest2 — проверка'},
    ['dmginformerzv.lua'] = {2,2,'Информер урона','/dmgedit — настройки, /dmgdebug — отладка'},
    ['killcard.lua'] = {2,3,'Карточка убийства','/cardstyle 1 или 2, /killtest — проверка'},
    ['pingmark.lua'] = {2,4,'Метки на карте','/pingmenu, /pingip, /pingclear. Использует UDP.'},
    ['color_map_fix.lua'] = {2,5,'Цвет территорий','Для новых и мигающих зон на карте.'},
    ['autoskate.lua'] = {3,1,'Скейт и сноуборд','/sk — скейт, /sb — сноуборд'},
    ['autobikemotorunswimonmaxspeed.lua'] = {3,2,'Бег, плавание и транспорт','1 — бег и плавание, левый Shift — велосипед и мото.'},
    ['infinite_run.lua'] = {3,3,'Бесконечный бег','При отключении возвращает прежнее значение.'},
    [login] = {3,4,'Автовход','Пароль можно изменить кнопкой справа. Выключен по умолчанию.'},
    ['snow.lua'] = {4,1,'Снег','/snow — настройки, /snow on или /snow off'},
    ['winterdecor.lua'] = {4,2,'Скрыть зимний декор','/venok — венок. Для возврата объектов перезайди в зону.'},
    ['acsremove.lua'] = {4,3,'Скрыть аксессуары','/acsrem — чужие, /delacs — свои.'},
    ['maskhide.lua'] = {4,4,'Скрыть маски','Скрывает новые маски с ID 19801.'}
}

local function note(msg)
    alert, expires = msg, os.clock() + 4
    print('[mlight] ' .. utf:decode(msg))
end

local function changed()
    dirty, lastChange = true, os.clock()
end

local function readPrefs()
    local rgb = {0, 211, 191}
    local f = io.open(ini,'r') or io.open(ini..'.bak','r')
    if f then
        for line in f:lines() do
            local k,v = line:match('^([^=]+)=(.*)$')
            if k == 'dark' then dark = v ~= '0'
            elseif k == 'rgb' then
                local r,g,b = v:match('^(%d+),(%d+),(%d+)$')
                if r and math.max(tonumber(r),tonumber(g),tonumber(b)) <= 255 then rgb = {r,g,b} end
            elseif k and k:sub(-4) == '.lua' and (v=='0' or v=='1') then prefs[k] = v=='1' end
        end
        f:close()
    end
    -- Keep the previous scoreboard's enabled/disabled preference when its file is renamed.
    if prefs['ghettotablo.lua'] == nil and prefs['2k24tablo.lua'] ~= nil then
        prefs['ghettotablo.lua'] = prefs['2k24tablo.lua']
        prefs['2k24tablo.lua'] = nil
        dirty = true
    end
    color = ui.ImFloat3(rgb[1]/255,rgb[2]/255,rgb[3]/255)
end

local function replace(path, data)
    local f = io.open(path..'.tmp','wb')
    if not f then return false end
    local ok = f:write(data)
    if not f:close() or not ok then return false end
    if doesFileExist(path) then
        os.remove(path..'.bak')
        if not os.rename(path,path..'.bak') then return false end
    end
    if not os.rename(path..'.tmp',path) then
        os.rename(path..'.bak',path)
        return false
    end
    os.remove(path..'.bak')
    return true
end

local function save()
    if not dirty then return end
    local function byte(i) return math.floor(color.v[i]*255+0.5) end
    local lines = {'[mlight]', 'dark='..(dark and 1 or 0),
        ('rgb=%d,%d,%d'):format(byte(1),byte(2),byte(3)), '[scripts]'}
    local names = {}
    for k in pairs(prefs) do names[#names+1]=k end
    table.sort(names)
    for _,k in ipairs(names) do lines[#lines+1]=k..'='..(prefs[k] and '1' or '0') end
    dirty = not replace(ini,table.concat(lines,'\r\n')..'\r\n')
    if dirty then
        lastChange = os.clock()+4
        note('Не удалось сохранить settings.ini')
    end
end

local function read(path, mode)
    local f = io.open(path,'rb')
    if not f then return end
    local s=f:read(mode or '*a')
    f:close()
    return s
end

local function ensureLoginTemplate()
    local file=dir..'AutoLogin.lua'
    if not doesFileExist(file) and doesFileExist(file..'.bak') then
        if not os.rename(file..'.bak',file) then return end
    end
    if not doesFileExist(file) then
        local f=io.open(file,'wb')
        if f then
            f:write('-- MLIGHT_EMPTY_LOGIN -- Personal file, never commit this.\r\n')
            f:close()
        end
    end
end
local function emptyLogin(path)
    return (read(path,21) or ''):find('MLIGHT_EMPTY_LOGIN',1,true) ~= nil
end

local function desktopLogin()
    local ok, path = pcall(getFolderPath,0x10)
    if ok and path then
        local src = path..'\\'..utf:decode('Новая папка')..'\\AutoLogin.lua'
        if doesFileExist(src) then return src end
    end
end

-- Local import is available only through the explicit confirmation in the menu.
local function importLogin(r)
    local path = desktopLogin()
    local src = path and read(path)
    if not src or #src==0 or not emptyLogin(r.path) or not replace(r.path,src) then
        note('Замени шаблон AutoLogin.lua вручную')
        return
    end
    r.template = false
    note('Файл скопирован. Включи автовход галочкой.')
end

local function norm(s)
    return (s or ''):gsub('/','\\'):lower()
end
local function active()
    local found = {}
    for _,s in pairs(script.list()) do
        if not s.dead and s.path then found[norm(s.path)] = s end
    end
    return found
end
local function sync()
    local list = active()
    for _,r in ipairs(rows) do
        r.live = list[norm(r.path)] ~= nil
        local elsewhere = list[norm(root..r.file)] ~= nil
        r.duplicate = not r.live and (elsewhere or doesFileExist(root..r.file))
        if r.live then r.error = nil end
    end
end

local function loadOne(r)
    if r.duplicate or r.template then return end
    if active()[norm(r.path)] then return end
    r.error = nil
    if r.key == once and isSampAvailable() and sampGetGamestate()==3 then return end
    local ok, child = pcall(script.load,r.path)
    if not ok or not child then
        r.error = 'Ошибка загрузки. Открой moonloader.log'
        print('[mlight] '..r.file..': '..(r.key==login and 'load failed' or tostring(child)))
    end
end

local function scan(startup)
    local old, seen, list = {}, {}, {}
    for _,r in ipairs(rows) do old[r.key]=r end
    local h, name = findFirstFile(dir..'*.lua')
    if h and h ~= -1 then
        while name and name ~= '' do
            local file = name:match('[^\\/]+$')
            local k = file and file:lower()
            if k and k:sub(-4)=='.lua' and k~='mlight.lua' and not seen[k] and doesFileExist(dir..file) then
                seen[k]=true
                local meta = catalog[k] or {5,0,utf(file:sub(1,-5)),'Добавленный скрипт'}
                local r = old[k] or {key=k,box=ui.ImBool(false)}
                r.file,r.path,r.meta,r.missing = file,dir..file,meta,false
                r.template = k==login and emptyLogin(r.path)
                if prefs[k]==nil then prefs[k] = catalog[k]~=nil and k~=login end
                if r.template then prefs[k]=false end
                list[#list+1]=r
            end
            name=findNextFile(h)
        end
        findClose(h)
    end
    local running = active()
    for k,r in pairs(old) do
        if not seen[k] and running[norm(r.path)] then
            r.missing=true
            list[#list+1]=r
        end
    end
    table.sort(list,function(a,b)
        if a.meta[1]~=b.meta[1] then return a.meta[1]<b.meta[1] end
        if a.meta[2]~=b.meta[2] then return a.meta[2]<b.meta[2] end
        return a.key<b.key
    end)
    rows = list
    sync()
    for _,r in ipairs(rows) do
        if (startup or not old[r.key]) and prefs[r.key] and not r.live then loadOne(r) end
    end
    sync()
end

local function queue(r,action,data)
    if not r.busy then
        r.busy=true
        pending[#pending+1]={row=r,action=action,data=data}
    end
end
local function perform(job)
    local r,action=job.row,job.action
    if action=='import' then return importLogin(r) end
    sync()
    if action=='password' then
        if not loginEdit then return note('Редактор недоступен. /mlupdate') end
        local data=job.data
        job.data=nil
        if r.duplicate or r.missing or read(r.path)~=data.source then
            return note('Файл автологина изменился. Открой настройки заново.')
        end
        local body
        if emptyLogin(r.path) then
            local ok,host,port=pcall(sampGetCurrentServerAddress)
            if ok then body=loginEdit.create(data.value,host,port,utf:decode('Авторизация')) end
            if not body then return note('Не удалось определить текущий сервер. Подключись к нему.') end
        else
            body=loginEdit.replace(data.source,data.value)
            if not body then return note('Не удалось изменить пароль: формат файла не подходит.') end
        end
        if not replace(r.path,body) then
            os.remove(r.path..'.tmp')
            return note('Не удалось сохранить AutoLogin.lua')
        end
        r.template=false
        note('Пароль сохранён на этом ПК.')
        if not r.live then return end
        action='restart' -- Apply immediately, without enabling a previously disabled script.
    end
    if r.duplicate or r.template then return end
    local s=active()[norm(r.path)]
    if s and action~='on' then
        local ok = pcall(function() s:unload() end)
        if ok then
            for i=1,12 do
                wait(0)
                if not active()[norm(r.path)] then break end
            end
        end
        if active()[norm(r.path)] then return note('Не удалось выключить '..r.meta[3]) end
    end
    prefs[r.key]=action~='off'
    r.error=nil
    if prefs[r.key] then
        loadOne(r)
        if r.error then prefs[r.key]=false end
    end
    changed()
    save()
    sync()
end

local function status(r)
    if r.busy then return 'Применяю...',true end
    if r.duplicate then return 'Копия в корне moonloader. Убери её и обнови список.',true end
    if r.template then return 'Задай пароль в настройках автовхода.',true end
    if r.missing then return 'Файл удалён. Можно остановить оставшийся скрипт.',true end
    if r.error then return r.error,true end
    if r.live then return 'Запущен',false end
    if prefs[r.key] then
        if r.key==once then return 'Включён для следующего запуска игры',false end
        return 'Скрипт завершился. Проверь moonloader.log',true
    end
    return 'Выключен',false
end

local dim, muted, bright
local icons = false
local glyphs
local function icon(name, fallback) return icons and fa(name) or fallback end
function ui.BeforeDrawFrame()
    if glyphs then return end
    glyphs = false
    local ok, err=pcall(function()
        local path=dir..'resource\\fonts\\fontawesome-webfont.ttf'
        if not doesFileExist(path) then return end
        local builder = ui.ImFontAtlasGlyphRangesBuilder()
        builder:AddText(fa('moon_o')..fa('sun_o')..fa('sliders')..fa('refresh')..fa('eye')..fa('eye_slash')..fa('pencil'))
        glyphs=builder:BuildRanges()
        local cfg=ui.ImFontConfig()
        cfg.MergeMode=true
        cfg.PixelSnapH=true
        local loaded=ui.GetIO().Fonts:AddFontFromFileTTF(path,14,cfg,glyphs)
        icons=loaded~=nil
    end)
    if not ok then print('[mlight] icons: '..tostring(err)) end
    ui.BeforeDrawFrame=nil
end

local function gray(v) return C(v/255,v/255,v/255,1) end
local function style()
    local st=ui.GetStyle()
    st.WindowTitleAlign=V(0.5,0.5)
    st.WindowRounding=5
    st.FrameRounding=9
    st.WindowPadding=V(4,4)
    st.FramePadding=V(2,2)
    st.ItemInnerSpacing=V(5,3)
    st.ItemSpacing=V(5,5)
    local co, id=st.Colors,ui.Col
    local function tone(a,b) return gray(dark and a or b) end
    co[id.Text]=tone(242,25)
    co[id.TextDisabled]=tone(168,98)
    co[id.WindowBg]=tone(16,246)
    co[id.TitleBg]=tone(11,223)
    co[id.TitleBgActive]=tone(11,223)
    co[id.PopupBg]=tone(23,250)
    co[id.Border]=tone(46,195)
    co[id.FrameBg]=tone(25,226)
    co[id.FrameBgHovered]=tone(49,203)
    co[id.FrameBgActive]=tone(62,183)
    co[id.Button]=tone(22,228)
    co[id.ButtonHovered]=tone(42,210)
    co[id.ButtonActive]=tone(58,198)
    co[id.CloseButton]=tone(36,193)
    co[id.CloseButtonHovered]=tone(75,159)
    co[id.CloseButtonActive]=tone(114,120)
    co[id.CheckMark]=C(color.v[1],color.v[2],color.v[3],1)
    return tone(78,123),tone(182,65),tone(242,13)
end

local function tip(s)
    ui.BeginTooltip()
    ui.TextUnformatted(s)
    ui.EndTooltip()
end
local function at(x,y) ui.SetCursorPos(V(x,y)) end
local function section(id,txt,x,y)
    at(x,y)
    local size=ui.CalcTextSize(txt)
    local p=ui.GetCursorScreenPos()
    local pressed=ui.InvisibleButton('##nav'..x..'_'..id,V(size.x+2,20))
    local hovered=ui.IsItemHovered()
    local c=hovered and bright or (group==id and dim or muted)
    local dl=ui.GetWindowDrawList()
    dl:AddText(V(p.x,p.y+2),ui.GetColorU32(c),txt)
    if group==id then
        dl:AddLine(V(p.x,p.y+18),V(p.x+size.x,p.y+18),ui.GetColorU32(c),2.6)
    end
    if pressed then group,page=id,1 end
end

local function help(r)
    local msg,bad=status(r)
    ui.BeginTooltip()
    ui.TextUnformatted(utf(r.file))
    ui.TextColored(bad and C(1,0.58,0.27,1) or muted,msg)
    ui.TextUnformatted(r.meta[4])
    if r.key~=once and not r.template and not r.duplicate then
        ui.TextDisabled('Правая кнопка — управление запуском')
    end
    ui.EndTooltip()
end

local function options(r)
    clearPassword()
    if loginEdit and r.key==login and not r.duplicate and not r.missing then
        local src=read(r.path)
        if src then
            if emptyLogin(r.path) then
                passwordState={source=src}
            else
                local field=loginEdit.locate(src)
                if field and (#field.value==0 or loginEdit.valid(field.value)) then
                    local ok,value=pcall(function() return utf(field.value) end)
                    if ok and #value<1024 then
                        passwordBuffer.v=value
                        passwordState={source=src}
                    end
                end
            end
        end
    end
    popup=r
    ui.OpenPopup('##script')
end
local function details()
    if not popup then return end
    if not ui.BeginPopup('##script') then
        clearPassword()
        popup=nil
        return
    end
    local r=popup
    ui.TextUnformatted(utf(r.file))
    ui.TextDisabled(r.meta[4])
    ui.Separator()
    local msg,bad=status(r)
    ui.TextColored(bad and C(1,0.58,0.27,1) or muted,msg)
    if r.key==login and not r.duplicate and not r.missing then
        ui.Separator()
        if passwordState then
            ui.TextUnformatted('Пароль')
            ui.PushItemWidth(220)
            ui.InputText('##login_password',passwordBuffer,revealed and 0 or ui.InputTextFlags.Password)
            ui.PopItemWidth()
            ui.SameLine()
            if ui.Button(icon(revealed and 'eye_slash' or 'eye',revealed and 'Скрыть' or 'Показать')..'##login_eye') then
                revealed=not revealed
            end
            if ui.IsItemHovered() then tip(revealed and 'Скрыть пароль' or 'Показать пароль') end
            if r.template then ui.TextDisabled('Новый автовход — для текущего сервера.') end
            if not r.busy and ui.Button(' Сохранить пароль ') then
                local ok,value=pcall(function()
                    local raw=utf:decode(passwordBuffer.v)
                    return utf(raw)==passwordBuffer.v and raw or nil
                end)
                if not ok or not loginEdit.valid(value) then
                    passwordState.error='Пароль: 1–255 байт, без управляющих символов (CP1251).'
                else
                    queue(r,'password',{source=passwordState.source,value=value})
                    clearPassword()
                    ui.CloseCurrentPopup()
                end
            end
            if passwordState and passwordState.error then
                ui.TextColored(C(1,0.58,0.27,1),passwordState.error)
            end
        elseif not loginEdit then
            ui.TextDisabled('Редактор недоступен. Проверь обновления: /mlupdate')
        else
            ui.TextDisabled('Не удалось найти пароль в личном AutoLogin.lua.')
        end
        ui.TextDisabled('Пароль хранится в локальном AutoLogin.lua.')
    end
    if r.template then
        ui.Separator()
        if desktopLogin() then
            ui.TextUnformatted('Источник: Рабочий стол\\Новая папка\\AutoLogin.lua')
            if ui.Button(' Скопировать в mlight ') then queue(r,'import'); ui.CloseCurrentPopup() end
        end
    elseif not r.duplicate and not r.busy then
        if not r.missing and r.key~=once then
            if ui.Button(r.live and ' Перезапустить ' or ' Запустить ') then
                queue(r,r.live and 'restart' or 'on')
                ui.CloseCurrentPopup()
            end
        end
        if prefs[r.key] or r.live then
            if ui.Button(' Отключить и убрать из автозапуска ') then
                queue(r,'off')
                ui.CloseCurrentPopup()
            end
        end
    end
    if ui.Button(' Закрыть ') then clearPassword(); ui.CloseCurrentPopup() end
    ui.EndPopup()
end

local function row(r,index,y)
    local _,bad=status(r)
    local checked=r.live or (r.key==once and prefs[r.key] and not r.duplicate and not r.error)
    r.box.v=checked
    local label=r.meta[3]
    if ui.CalcTextSize(label).x>194 then
        repeat label=label:gsub('[%z\1-\127\194-\244][\128-\191]*$','')
        until label=='' or ui.CalcTextSize(label..'...').x<=190
        label=label..'...'
    end
    at(86,y)
    if ui.Checkbox(label..'##row'..index,r.box) then
        if r.duplicate or r.template then options(r)
        else queue(r, r.box.v and 'on' or 'off') end
    end
    if ui.IsItemHovered() then
        if ui.IsMouseClicked(1) then options(r) else help(r) end
    end
    ui.SameLine(0,6)
    ui.TextColored(bad and C(1,0.58,0.27,1) or muted,bad and '(!)' or '(?)')
    if ui.IsItemHovered() then
        if ui.IsMouseClicked(0) then options(r) else help(r) end
    end
    if r.key==login then
        at(307,y)
        if ui.Button(icon('pencil','...')..'##login_edit',V(25,18)) then options(r) end
        if ui.IsItemHovered() then tip('Изменить пароль автовхода') end
    end
end

function ui.OnDrawFrame()
    if not open.v then return end
    dim,muted,bright=style()
    local list,extra={},false
    for _,r in ipairs(rows) do
        if r.meta[1]==5 then extra=true end
        if r.meta[1]==group then list[#list+1]=r end
    end
    if not extra and group==5 then group,page=1,1; return end
    local shownGroup=group
    local nPages=math.max(1,math.ceil(#list/7))
    page=math.min(page,nPages)
    local start=(page-1)*7
    local count=math.min(7,#list-start)
    local top=group<=3 and 53 or 43
    local h=math.max(extra and 156 or 138,top+23*count+17+(group==1 and 23 or 0)+(nPages>1 and 23 or 0))
    local sw,sh=getScreenResolution()
    ui.SetNextWindowPos(V(sw/2,sh/2),ui.Cond.FirstUseEver,V(0.5,0.5))
    ui.SetNextWindowSize(V(340,h),ui.Cond.Always)
    local fl=ui.WindowFlags
    if ui.Begin('mlight | Version '..VERSION,open,fl.NoResize+fl.NoCollapse+fl.NoScrollbar+fl.NoSavedSettings) then
        at(10,21)
        if ui.Button(icon(dark and 'moon_o' or 'sun_o',dark and 'D' or 'L')..'##theme',V(25,19)) then
            dark=not dark; changed()
        end
        if ui.IsItemHovered() then tip('Сменить тему') end
        local sliders=icon('sliders','>')..' '
        section(shownGroup<=3 and shownGroup or 1,sliders..'Скрипты',3,49)
        section(4,sliders..'Объекты',3,88)
        if extra then section(5,sliders..'Другие',3,125) end
        if shownGroup<=3 then
            section(1,'Основное',83,20)
            section(2,'Капты',170,20)
            section(3,'Игрок',249,20)
        end
        if count==0 then at(86,top); ui.TextDisabled('Нет скриптов в этой группе') end
        for i=1,count do row(list[start+i],start+i,top+23*(i-1)) end
        local footer=top+count*23
        if shownGroup==1 then
            at(86,footer)
            ui.PushItemWidth(216)
            if ui.ColorEdit3('##accent',color,ui.ColorEditFlags.NoLabel) then changed() end
            ui.PopItemWidth()
            at(307,footer)
            if ui.Button(icon('refresh','R')..'##scan',V(21,18)) then refresh=true end
            if ui.IsItemHovered() then tip('Обновить список скриптов') end
        elseif nPages>1 then
            at(86,footer)
            if ui.Button(' < ') then page=math.max(1,page-1) end
            ui.SameLine(); ui.Text(('%d / %d'):format(page,nPages)); ui.SameLine()
            if ui.Button(' > ') then page=math.min(nPages,page+1) end
        end
        details()
        if os.clock()<expires and not ui.IsAnyItemHovered() then tip(alert) end
    end
    ui.End()
end

local function toggle()
    open.v = not open.v
    if open.v then refresh=true else clearPassword(); popup=nil; save() end
    ui.Process=open.v
end
function onWindowMessage(msg,key)
    if open.v and key==27 and msg==0x100 then
        toggle()
        consumeWindowMessage(true,true)
    end
end
function onExitScript(quit)
    ui.Process=false
    clearPassword()
    save()
    if not quit then
        local list=active()
        for _,r in ipairs(rows) do
            local s=list[norm(r.path)]
            if s then pcall(function() s:unload() end) end
        end
    end
end

function main()
    if not isSampLoaded() or not isSampfuncsLoaded() then
        print('[mlight] SA-MP and SAMPFUNCS required')
        return
    end
    if not doesDirectoryExist(dir) then createDirectory(dir) end
    readPrefs()
    local iniDir=root..'config\\'
    if not doesDirectoryExist(iniDir) then createDirectory(iniDir) end
    local dmg=iniDir..'DamageInformer.ini'
    if not doesFileExist(dmg) then
        local src=read(dir..'defaults\\DamageInformer.ini')
        if src then replace(dmg,src) end
    end
    ensureLoginTemplate()
    local ok, updater=pcall(require,'updates')
    if ok then
        local restored,reason=pcall(updater.prepare)
        if not restored then ok,updater=false,reason end
    end
    local editorOk,editor=pcall(require,'login_editor')
    if editorOk then loginEdit=editor else print('[mlight] login editor unavailable') end
    scan(true)
    while not isSampAvailable() do wait(50) end
    if ok then
        local sections={'Основное','Капты','Игрок','Объекты','Другие'}
        local started,reason=pcall(updater.start,function(key)
            for _,r in ipairs(rows) do
                if r.key==key then return r.meta[3],sections[r.meta[1]] end
            end
        end)
        if not started then ok,updater=false,reason end
    end
    if not ok then
        print('[mlight] updater: '..tostring(updater))
        sampAddChatMessage('[mlight] Updater unavailable. See moonloader.log',-1)
        updater=nil
    end
    sampRegisterChatCommand('mlight',toggle)
    sampAddChatMessage('{00D3BF}[mlight] {FFFFFF}/mlight',-1)
    local nextSync=0
    while true do
        wait(0)
        if updater then
            if updater.reload and #pending==0 then
                save()
                open.v=false
                ui.Process=false
                thisScript():reload()
                wait(-1)
            end
            updater.tick()
        end
        if refresh then refresh=false; scan(false) end
        if #pending>0 then
            local job=table.remove(pending,1)
            local ok,err=pcall(perform,job)
            job.row.busy=false
            if not ok then
                print('[mlight] '..(job.action=='password' and 'password save failed' or tostring(err)))
                note('Ошибка. Открой moonloader.log')
            end
        end
        if open.v and os.clock()>=nextSync then sync(); nextSync=os.clock()+0.35 end
        if dirty and os.clock()-lastChange>0.4 then save() end
        if not open.v and popup then clearPassword(); popup=nil end
        ui.Process=open.v
    end
end

