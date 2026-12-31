-- mlight | GitHub updater for MoonLoader 0.26.5, Windows 10+
-- Only the public main branch of this repository supplies code.
local repo = 'xxalucard52/mlight'
local api = 'https://api.github.com/repos/'..repo
local raw = 'https://raw.githubusercontent.com/'..repo..'/'
local json = require 'dkjson'
local ffi = require 'ffi'
local ds = require('lib.moonloader').download_status or {}
local root = getWorkingDirectory()..'\\'
local cache = root..'mlight\\.updates\\'
local index = cache..'index.json'
local disabled = cache..'disabled'
local journal = cache..'install.json'
local receipt = cache..'notice.txt'
local interval = 300
local busy, manual, nextCheck, lastError = false, false, 0, nil
local M = {}
local function say(msg)
    sampAddChatMessage('{00D3BF}[mlight] {FFFFFF}'..require('encoding').UTF8:decode(msg), -1)
end
local function read(path)
    local f=io.open(path,'rb')
    if not f then return nil end
    local s=f:read('*a')
    f:close()
    return s
end
local function write(path,s)
    local f=assert(io.open(path,'wb'))
    local ok=f:write(s)
    assert(f:close() and ok,'write failed')
end
local function mkdir(p)
    if not doesDirectoryExist(p) then createDirectory(p) end
    assert(doesDirectoryExist(p),'folder unavailable')
end
local function hex(s)
    return type(s)=='string' and #s==40 and s:match('^%x+$')~=nil
end

-- Compare the exact Git blob identity returned over HTTPS, including CRLF.
ffi.cdef[[
long __stdcall BCryptOpenAlgorithmProvider(void **,const unsigned short*,const unsigned short*,unsigned long);
long __stdcall BCryptHash(void *,const unsigned char*,unsigned long,const unsigned char*,unsigned long,unsigned char*,unsigned long);
long __stdcall BCryptCloseAlgorithmProvider(void *,unsigned long);
]]
local function blob(s)
    local cng=ffi.load('bcrypt')
    local alg=ffi.new('void*[1]')
    local name=ffi.new('unsigned short[5]',83,72,65,49,0)
    local out=ffi.new('unsigned char[20]')
    local bytes='blob '..#s..'\0'..s
    assert(cng.BCryptOpenAlgorithmProvider(alg,name,nil,0)==0,'CNG provider')
    local rc=cng.BCryptHash(alg[0],nil,0,bytes,#bytes,out,20)
    cng.BCryptCloseAlgorithmProvider(alg[0],0)
    assert(rc==0,'CNG hash')
    return (ffi.string(out,20):gsub('.',function(c) return ('%02x'):format(c:byte()) end))
end

local function allowed(p)
    if type(p)~='string' or #p>128 or p:find('..',1,true) or p:find('[^%w_%.!%-%/]') then return false end
    if p=='mlight.lua' then return true end
    local name=p:match('^mlight/([^/]+)%.lua$') or p:match('^mlight/lib/([^/]+)%.lua$')
        or p:match('^mlight/resource/([^/]+)%.png$') or p:match('^mlight/resource/fonts/([^/]+)%.ttf$')
    if not name or name:sub(1,1)=='.' then return false end
    local key=name:lower():match('^[^.]+')
    return key~='autologin' and key~='con' and key~='aux' and key~='prn' and key~='nul'
        and not key:match('^com%d$') and not key:match('^lpt%d$')
end
local function path(p)
    assert(allowed(p),'invalid path')
    return root..p:gsub('/','\\')
end
local function decode(s)
    local data,_,err=json.decode(s or '')
    assert(type(data)=='table' and not err,'invalid GitHub response')
    return data
end

-- MoonLoader handles network I/O off the game thread. No code runs from the callback.
local serial=0
local function get(url,limit)
    assert(not doesFileExist(disabled),'off')
    serial=serial+1
    local fn=cache..('net-%d-%d-%d.part'):format(os.time(),math.floor(os.clock()*1000),serial)
    local done=false
    local started=os.time()
    downloadUrlToFile(url,fn,function(_,status)
        if status==(ds.STATUSEX_ENDDOWNLOAD or 58) or status==(ds.STATUS_ENDDOWNLOADDATA or 6) then done=true end
    end)
    while not done and os.time()-started<40 do wait(75) end
    wait(100)
    local f=io.open(fn,'rb')
    local s=f and done and f:read(limit+1)
    if f then f:close() end
    os.remove(fn)
    assert(s and #s>0 and #s<=limit,'download unavailable')
    return s
end

-- A journal and per-file backups allow rollback on failed writes or interruption.
local function recover()
    if not doesFileExist(journal) then return end
    local log=decode(read(journal))
    assert(hex(log.rev),'invalid journal')
    local dir=cache..log.rev..'\\'
    for i=#log.paths,1,-1 do
        local p=log.paths[i]
        local target=p=='index' and index or path(p)
        local old=dir..i..'.bak'
        if doesFileExist(old) then
            if doesFileExist(target) then assert(os.remove(target)) end
            assert(os.rename(old,target))
        elseif log.created[i] and doesFileExist(target) then
            assert(os.remove(target))
        end
    end
    assert(os.remove(journal))
end

local function install(rev,changes,data)
    local dir=cache..rev..'\\'
    mkdir(dir)
    local log={rev=rev,paths={},created={}}
    changes[#changes+1]={name='index',body=json.encode(data)}
    for i,entry in ipairs(changes) do
        local target=entry.name=='index' and index or path(entry.name)
        log.paths[i]=entry.name
        log.created[i]=not doesFileExist(target)
        if entry.body then write(dir..i..'.part',entry.body) end
        if doesFileExist(dir..i..'.bak') then assert(os.remove(dir..i..'.bak')) end
    end
    write(journal..'.tmp',json.encode(log))
    assert(os.rename(journal..'.tmp',journal))
    for i,entry in ipairs(changes) do
        local target=entry.name=='index' and index or path(entry.name)
        if not log.created[i] then assert(os.rename(target,dir..i..'.bak')) end
        if entry.body then assert(os.rename(dir..i..'.part',target)) end
    end
    assert(os.remove(journal))
end

local function update(requested)
    local head=decode(get(api..'/git/ref/heads/main?mlight='..os.time(),65536))
    local rev=head.object and head.object.sha
    assert(hex(rev) and head.ref=='refs/heads/main','GitHub main unavailable')
    local prev=doesFileExist(index) and decode(read(index)) or {}
    if prev.rev==rev and not requested then return end
    local tree=decode(get(api..'/git/trees/'..rev..'?recursive=1',1024*1024))
    assert(tree.truncated==false and type(tree.tree)=='table','incomplete tree')
    local files,seen,changes={}, {},{}
    local added,known={},{}
    for p in pairs(prev.files or {}) do known[p:lower()]=true end
    local total=0
    for _,obj in ipairs(tree.tree) do
        local p=obj.path and obj.path:match('^moonloader/(.+)$')
        if allowed(p) and obj.type=='blob' then
            assert(obj.mode=='100644' or obj.mode=='100755','unsupported file')
            assert(not seen[p:lower()] and hex(obj.sha) and obj.size>0 and obj.size<=4194304,'bad file metadata')
            seen[p:lower()]=true
            files[p]=obj.sha
            local current=read(path(p))
            local file=p:match('^mlight/([^/]+%.lua)$')
            if file and file:lower()~='mlight.lua' and not current and not known[p:lower()] then
                added[#added+1]=file
            end
            if not current or blob(current)~=obj.sha then
                total=total+obj.size
                assert(total<=16777216 and #changes<128,'update too large')
                changes[#changes+1]={name=p,size=obj.size}
            end
        end
    end
    assert(files['mlight.lua'] and files['mlight/lib/updates.lua'],'incomplete project')
    for p,sha in pairs(prev.files or {}) do
        if allowed(p) and not seen[p:lower()] then
            local current=read(path(p))
            if current and blob(current)==sha then changes[#changes+1]={name=p,remove=true} end
        end
    end
    local count=#changes
    if count==0 and prev.rev==rev then
        if requested then say('Установлена актуальная версия '..rev:sub(1,7)..'.') end
        return
    end
    if count>0 then say(('Найдено обновление %s. Файлов: %d.'):format(rev:sub(1,7),count)) end
    for _,entry in ipairs(changes) do
        if not entry.remove then
            local p=entry.name
            local s=get(raw..rev..'/moonloader/'..p,entry.size)
            assert(#s==entry.size and blob(s)==files[p],'content mismatch: '..p)
            if p:sub(-4)=='.lua' then
                assert(s:byte(1)~=27 and loadstring(s,'@'..p),'Lua syntax error: '..p)
            end
            entry.body=s
        end
    end
    assert(not doesFileExist(disabled),'off')
    install(rev,changes,{rev=rev,files=files})
    if count==0 then
        if requested then say('Все файлы актуальны. '..rev:sub(1,7)) end
        return
    end
    local summary=('Обновлено файлов: %d. Версия %s.'):format(count,rev:sub(1,7))
    write(receipt,table.concat({summary,unpack(added)},'\n'))
    return true
end

function M.prepare()
    mkdir(cache)
    recover()
end

function M.start(describe)
    local message=read(receipt)
    if message then
        os.remove(receipt)
        -- The first line is also compatible with receipts from 1.1.0.
        say(message:match('^[^\r\n]*'))
        for file in message:gmatch('\n([^\r\n]+)') do
            local name,section
            if describe then name,section=describe(file:lower()) end
            name=name or file:gsub('%.lua$','')
            if #name>60 then name=name:sub(1,60):gsub('[\194-\244]$','')..'...' end
            say(('Добавлен скрипт «%s». Раздел «%s» — /mlight'):format(name,section or 'Другие'))
        end
    end
    nextCheck=os.time()+(message and interval or 5)
    sampRegisterChatCommand('mlupdate',function(arg)
        local s=(arg or ''):lower():match('^%s*(.-)%s*$')
        if s=='off' then
            write(disabled,'off')
            manual=false
            return say('Автообновление выключено. Включить: /mlupdate on')
        elseif s=='on' then
            if doesFileExist(disabled) then os.remove(disabled) end
            say('Автообновление включено.')
        elseif s~='' then return say('/mlupdate | /mlupdate on | /mlupdate off') end
        if doesFileExist(disabled) then return say('Сначала введи /mlupdate on') end
        if busy then return say('Проверка уже идёт.') end
        manual=true
        say('Проверяю GitHub...')
    end)
end

function M.tick()
    if busy or (not manual and os.time()<nextCheck) then return end
    nextCheck=os.time()+interval
    if doesFileExist(disabled) then return end
    local requested=manual
    busy,manual=true,false
    lua_thread.create(function()
        local ok,result=pcall(update,requested)
        if not ok then
            print('[mlight] '..tostring(result))
            local restored=pcall(recover)
            if not restored then
                say('Ошибка восстановления. Проверь moonloader.log и резервные копии.')
                return
            end
            if not doesFileExist(disabled) and (requested or not lastError) then
                say('Не удалось обновить файлы. Повтор через 5 минут. Подробности в moonloader.log.')
            end
            lastError=true
        else
            lastError=false
            if result then M.reload=true end
        end
        busy=false
        nextCheck=os.time()+interval
    end)
end
return M
