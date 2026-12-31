-- Run from repository root with Lua 5.1/LuaJIT (or texlua).
local editor = dofile('moonloader/mlight/lib/login_editor.lua')
local compile = loadstring or load
local src = [[
require "lib.moonloader"
function onReceiveRpc(id,bitStream)
    if id == 61 then
        dialogId=raknetBitStreamReadInt16(bitStream)
        style=raknetBitStreamReadInt8(bitStream)
        str=raknetBitStreamReadInt8(bitStream)
        title=raknetBitStreamReadString(bitStream,str)
        if title:find("login") then sampSendDialogResponse(dialogId,1,0,"FAKE_PASSWORD") end
    end
end
]]
local f = assert(editor.locate(src))
assert(f.value=='FAKE_PASSWORD')
local pass = 'new "quote" \\ slash % '..string.char(192,255)
local updated = assert(editor.replace(src,pass))
local after = assert(editor.locate(updated))
assert(after.value==pass)
assert(src:sub(1,f.first-1)==updated:sub(1,after.first-1))
assert(src:sub(f.last+1)==updated:sub(after.last+1))
assert(compile(updated))
assert(editor.replace(src,'')==nil)
assert(editor.replace(src,'line\nbreak')==nil)
assert(editor.replace(src,string.rep('a',256))==nil)
assert(editor.replace(src..src,pass)==nil)
assert(editor.locate('-- sampSendDialogResponse(dialogId,1,0,"fake")\n'..src).value=='FAKE_PASSWORD')
assert(editor.locate('--[=[ sampSendDialogResponse(dialogId,1,0,"fake") ]=]\n'..src).value=='FAKE_PASSWORD')
assert(not editor.locate('sampSendDialogResponse(dialogId,1,0,password)'))
assert(not editor.locate('sampSendDialogResponse(dialogId,1,0,"x" .. password)'))
assert(editor.locate('sampSendDialogResponse(dialogId, 1, 0, \'a\\\'b\')').value=="a'b")
local generated = assert(editor.create(pass,'127.0.0.1',7777,'login'))
assert(editor.locate(generated).value==pass)
assert(not editor.create(pass,'',7777,'login'))
assert(not editor.create(pass,'127.0.0.1',0,'login'))
-- Execute only a synthetic generated script with mocked game functions.
local calls, host, port, dialog = 0,'127.0.0.2',7777,'login'
package.preload['lib.moonloader']=function() return {} end
function sampGetCurrentServerAddress() return host,port end
function raknetBitStreamReadInt16() return 15 end
function raknetBitStreamReadInt8() return 5 end
function raknetBitStreamReadString() return dialog end
function sampSendDialogResponse(id,button,list,value)
    assert(id==15 and button==1 and list==0 and value==pass)
    calls=calls+1
end
assert(compile(generated))()
onReceiveRpc(61,0)
assert(calls==0,'wrong server')
host='127.0.0.1'
port=7778
onReceiveRpc(61,0)
assert(calls==0,'wrong port')
port=7777
dialog='different'
onReceiveRpc(61,0)
assert(calls==0,'wrong dialog')
dialog='login'
onReceiveRpc(61,0)
assert(calls==1,'correct dialog')
print('Synthetic login editor tests passed.')
