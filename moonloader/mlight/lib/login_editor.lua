-- Only edits the local AutoLogin.lua; no networking or logging of credentials.
local M = {}
local compile = loadstring or load

-- Read Lua tokens, skipping comments and keeping quoted strings intact.
-- Never execute the personal script to retrieve its password.
local function tokenize(src)
    if type(src) ~= 'string' or #src > 262144 or src:byte(1) == 27 then return end
    local tokens, i = {}, 1
    local function longEnd(pos)
        local eq = src:sub(pos):match('^%[(=*)%[')
        if eq == nil then return end
        local _, last = src:find(']'..eq..']', pos+#eq+2, true)
        return last and last+1 or false
    end
    while i <= #src do
        local start, c = i, src:sub(i,i)
        if c:match('%s') then
            i = i+1
        elseif src:sub(i,i+1) == '--' then
            local finish = longEnd(i+2)
            if finish == false then return end
            i = finish or (src:find('[\r\n]',i+2) or #src+1)
        else
            local kind = 'other'
            if c == '"' or c == "'" then
                kind, i = 'quoted', i+1
                while i <= #src and src:sub(i,i) ~= c do
                    if src:sub(i,i) == '\\' then i=i+2 else i=i+1 end
                end
                if i > #src then return end
                i=i+1
            elseif c == '[' and longEnd(i) ~= nil then
                i=longEnd(i)
                if not i then return end
            elseif c:match('[%w_]') then
                local word=src:sub(i):match('^[%w_]+')
                i=i+#word
            else
                i=i+1
            end
            tokens[#tokens+1]={text=src:sub(start,i-1),first=start,last=i-1,kind=kind}
        end
    end
    return tokens
end

-- The shipped user's format is sampSendDialogResponse(dialogId,1,0,"password").
-- Do not guess if the file has multiple matching responses or uses other logic.
function M.locate(src)
    local tokens=tokenize(src)
    if not tokens then return end
    local match
    local function is(i,value) return tokens[i] and tokens[i].text==value end
    for i,t in ipairs(tokens) do
        if t.text=='sampSendDialogResponse' and is(i+1,'(')
            and tokens[i+2] and tokens[i+2].text:match('^[%a_][%w_]*$')
            and is(i+3,',') and is(i+4,'1') and is(i+5,',')
            and is(i+6,'0') and is(i+7,',') and tokens[i+8]
            and tokens[i+8].kind=='quoted' and is(i+9,')') then
            if match then return end
            match=tokens[i+8]
        end
    end
    if not match then return end
    -- The lexer guarantees this is one string token, not arbitrary Lua code.
    local fn=compile('return '..match.text,'@login-password')
    if not fn then return end
    local ok,value=pcall(fn)
    if not ok or type(value)~='string' then return end
    return {first=match.first,last=match.last,value=value}
end

local function quote(value)
    return '"'..value:gsub('[%z\1-\31\127-\255\\"]',function(c)
        return ('\\%03d'):format(c:byte())
    end)..'"'
end

function M.valid(value)
    return type(value)=='string' and #value>0 and #value<=255
        and not value:find('[%z\1-\31\127]')
end

function M.replace(src,value)
    if not M.valid(value) then return end
    local field=M.locate(src)
    if not field then return end
    local result=src:sub(1,field.first-1)..quote(value)..src:sub(field.last+1)
    if not compile(result,'@AutoLogin.lua') then return end
    return result
end

-- For a previously empty template, create the same login-dialog handler locally.
-- Bind it to the currently selected server so a similarly titled dialog on an
-- unrelated server will not receive the saved password. Existing scripts retain
-- their original logic. No personal file is distributed in the repository.
function M.create(value,host,port,title)
    if not M.valid(value) or type(host)~='string' or #host==0 or #host>255
        or not host:match('^[%w%.:%-]+$') or not tonumber(port)
        or tonumber(port)<1 or tonumber(port)>65535 or tonumber(port)%1~=0
        or type(title)~='string' or title=='' then return end
    local code=table.concat({
        '-- Personal AutoLogin.lua. Never commit this file.',
        'require "lib.moonloader"',
        'local serverHost, serverPort = '..quote(host)..', '..tostring(tonumber(port)),
        '',
        'function onReceiveRpc(id,bitStream)',
        '    if id ~= 61 then return end',
        '    local ok, host, port = pcall(sampGetCurrentServerAddress)',
        '    if not ok or host ~= serverHost or tonumber(port) ~= serverPort then return end',
        '    local dialogId = raknetBitStreamReadInt16(bitStream)',
        '    local style = raknetBitStreamReadInt8(bitStream)',
        '    local len = raknetBitStreamReadInt8(bitStream)',
        '    local title = raknetBitStreamReadString(bitStream, len)',
        '    if title:find('..quote(title)..',1,true) then',
        '        sampSendDialogResponse(dialogId,1,0,'..quote(value)..')',
        '    end',
        'end',
        ''
    },'\r\n')
    if not compile(code,'@AutoLogin.lua') then return end
    return code
end

return M
