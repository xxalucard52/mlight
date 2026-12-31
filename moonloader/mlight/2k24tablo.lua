-- 2k24tablo v2: replaces the SERVER-SIDE textdraw war scoreboard (ids ~58-67: boxes, LD_BEAT:chit, team names, scores, TIME:, timer)
-- with a compact classic board. No CEF involved.
-- Commands: /table (toggle), /tabletest (toggle test board)
require 'lib.moonloader'
local bit = require 'bit'
local sampev = require 'samp.events'

local CFG = {
    region = {x1=40, x2=130, y1=240, y2=320}, -- area where the server's war board lives
    burst = 2.0,         -- seconds after the 'TIME:' textdraw during which neighbouring textdraws are treated as part of the board
    title = 'Gang Wars',
}
local templates = {[0]={letter={0.7,6.6},size={130.0,0.0},align=1,color=4294967295,box=1,boxColor=112,shadow=1,outline=0,background=255,font=1,proportional=1,selectable=0,x=21.0,y=230.0,text="_",label="capture_td[4]"},[1]={letter={0.35,1.7},size={1280.0,1280.0},align=2,color=4282006271,box=0,boxColor=2155905152,shadow=2,outline=1,background=64,font=2,proportional=1,selectable=0,x=77.0,y=228.0,text="Gang Wars",label="capture_td[3]"},[2]={letter={0.35,1.4},size={1280.0,1280.0},align=0,color=3503063551,box=0,boxColor=2155905152,shadow=2,outline=1,background=64,font=2,proportional=1,selectable=0,x=22.0,y=244.0,text="Time: 14:58",label="capture_td[2]"},[3]={letter={0.35,1.4},size={1280.0,1280.0},align=0,color=3503063551,box=0,boxColor=2155905152,shadow=2,outline=1,background=64,font=2,proportional=1,selectable=0,x=22.0,y=259.0,text="Grove: 0",label="capture_td[1]"},[4]={letter={0.35,1.4},size={1280.0,1280.0},align=0,color=3503063551,box=0,boxColor=2155905152,shadow=2,outline=1,background=64,font=2,proportional=1,selectable=0,x=22.0,y=274.0,text="Vagos: 3",label="capture_td[0]"}}
local draws, order, ids, alt = {}, {}, {}, {}
local war = {active=false, ids={}, rec={}, t0=0, label=nil}
local recent = {}
local state = {enabled=true, active=false, testing=false, rebuild=false}

local function now() return os.clock() end

-- template colors are RGBA, the native API wants ARGB
local function argb(c)
    c = bit.band(c, 0xFFFFFFFF)
    return bit.tobit(bit.bor(bit.lshift(bit.band(c, 0xFF), 24), bit.rshift(c, 8)))
end
local function copyDraw(d)
    local r = {}
    for k, v in pairs(d) do r[k] = type(v) == 'table' and {unpack(v)} or v end
    return r
end

local function createDraw(index, id)
    local d = draws[index]
    if sampTextdrawIsExists(id) then sampTextdrawDelete(id) end
    sampTextdrawCreate(id, d.text or '_', d.x, d.y)
    sampTextdrawSetLetterSizeAndColor(id, d.letter[1], d.letter[2], d.colorARGB or argb(d.color))
    sampTextdrawSetBoxColorAndSize(id, d.box, argb(d.boxColor), d.size[1], d.size[2])
    if d.align and d.align > 0 then sampTextdrawSetAlign(id, d.align) end
    sampTextdrawSetProportional(id, d.proportional)
    sampTextdrawSetStyle(id, d.font)
    sampTextdrawSetShadow(id, d.shadow, argb(d.background))
    sampTextdrawSetOutlineColor(id, d.outline, argb(d.background))
end

local function hideDraws()
    state.active = false
    local old, oldAlt = ids, alt
    ids = {}; alt = {}; draws = {}; order = {}
    if not isSampAvailable() then return end
    for _, id in pairs(old) do
        if sampTextdrawIsExists(id) then sampTextdrawDelete(id) end
    end
    for _, id in pairs(oldAlt) do
        if sampTextdrawIsExists(id) then sampTextdrawDelete(id) end
    end
end

-- double buffering: draw the new text on the spare slot first, then drop the old one in the same tick,
-- so there is never a frame without the line (no flicker when the timer ticks)
local function setText(index, text)
    local id, spare, d = ids[index], alt[index], draws[index]
    if not id or not spare or not d then return end
    if d.text == text and sampTextdrawIsExists(id) then return end
    d.text = text
    createDraw(index, spare)
    if sampTextdrawIsExists(id) then sampTextdrawDelete(id) end
    ids[index], alt[index] = spare, id
end

local function slotBusy(id)
    return sampTextdrawIsExists(id) or war.ids[id]
end

local function ensureLayout(count)
    if state.active and #order == 3 + count then return true end
    hideDraws()
    if sampGetGamestate() ~= 3 then return false end
    local step = math.min(15, 158 / math.max(1, count - 1))
    for i = 0, 2 do draws[i] = copyDraw(templates[i]); order[#order+1] = i end
    for i = 1, count do
        local d = copyDraw(templates[3])
        d.y = 259 + (i-1) * step
        d.letter[2] = math.min(1.4, step / 10.5)
        draws[i+2] = d; order[#order+1] = i + 2
    end
    draws[0].letter[2] = 6.6 + math.max(0, 259 + (count-1) * step + 15 - 289) / 9
    draws[1].text = CFG.title
    draws[1].letter[1] = math.min(0.35, 11 / math.max(1, #CFG.title))
    local base
    local need = 2 * #order - 1 -- box takes 1 slot, every text line takes 2 (current + spare)
    for candidate = 2047 - need, 0, -1 do
        local free = true
        for id = candidate, candidate + need - 1 do
            if slotBusy(id) then free = false; break end
        end
        if free then base = candidate; break end
    end
    if not base then draws = {}; order = {}; return false end
    for n, index in ipairs(order) do
        if index == 0 then
            ids[index] = base
        else
            ids[index] = base + 2 * n - 3
            alt[index] = base + 2 * n - 2
        end
        createDraw(index, ids[index])
    end
    state.active = true
    return true
end

local function isTimeLabel(t)
    return tostring(t or ''):upper():match('^%s*TIME') ~= nil
end

-- build {time=..., teams={{name,score}}} from the server's textdraws we are holding back
local function collect()
    if state.testing then
        return {time='14:58', teams={{name='Grove', score='15'}, {name='Ballas', score='9'}}}
    end
    if not war.active then return nil end
    local names, scores, timer = {}, {}, nil
    -- classify by text only (font style read from an already shown textdraw is not reliable)
    for id, r in pairs(war.rec) do
        local t = tostring(r.text or ''):gsub('^%s+', ''):gsub('%s+$', '')
        if r.style == 4 or r.style == 5 then
            -- sprite / model preview, not text
        elseif isTimeLabel(t) then
            local tm = t:match('%d+:%d+:%d+') or t:match('%d+:%d+')
            if tm then timer = tm end
        elseif t:match('^%d+:%d+$') or t:match('^%d+:%d+:%d+$') then
            timer = t
        elseif t:match('^%d+$') then
            scores[#scores+1] = {y=r.y, text=t}
        else
            local nm, sc = t:match('^(.-)%s*:%s*(%d+)$') -- "Team: 12" in a single textdraw
            if nm and nm ~= '' then
                names[#names+1] = {y=r.y, text=nm, score=sc}
            elseif t ~= '' and t ~= '_' and t ~= 'Box' and not t:find(':', 1, true) and t:upper() ~= 'GANG WARS' then
                names[#names+1] = {y=r.y, text=t}
            end
        end
    end
    if #names == 0 then return nil end
    table.sort(names, function(a, b) return a.y < b.y end)
    local teams = {}
    for _, n in ipairs(names) do
        local score = n.score
        if not score then
            local bestI, bestD
            for i, s in ipairs(scores) do
                local dist = math.abs(s.y - n.y)
                if dist <= 15 and (not bestD or dist < bestD) then bestI, bestD = i, dist end
            end
            score = '0'
            if bestI then score = scores[bestI].text; table.remove(scores, bestI) end
        end
        teams[#teams+1] = {name=(n.text:gsub('_', ' ')), score=score}
    end
    return {time=timer, teams=teams}
end

local function render()
    local info = collect()
    if not info then
        if state.active then hideDraws() end
        return
    end
    if not ensureLayout(#info.teams) then return end
    for index, id in pairs(ids) do
        if draws[index] and not sampTextdrawIsExists(id) then createDraw(index, id) end
    end
    setText(1, CFG.title)
    setText(2, 'Time: '..(info.time or '--:--'))
    for i, team in ipairs(info.teams) do
        setText(i+2, team.name..': '..team.score)
    end
end

local function inRegion(r)
    local g = CFG.region
    return r.x >= g.x1 and r.x <= g.x2 and r.y >= g.y1 and r.y <= g.y2
end
local function addWarId(id, rec)
    war.ids[id] = true
    war.rec[id] = rec
    if sampTextdrawIsExists(id) then sampTextdrawDelete(id) end
end
local function endWar()
    war.active = false; war.ids = {}; war.rec = {}; war.label = nil
    hideDraws()
end
local function startWar(labelId, rec)
    war.active = true; war.t0 = now(); war.ids = {}; war.rec = {}; war.label = labelId
    state.testing = false
    addWarId(labelId, rec)
    for _, e in ipairs(recent) do
        if e.id ~= labelId and now() - e.t <= CFG.burst and inRegion(e.rec) then addWarId(e.id, e.rec) end
    end
end

-- ===== server textdraw hooks =====
function sampev.onShowTextDraw(id, data)
    local pos = data.position or {x=0, y=0}
    local rec = {text=data.text, x=pos.x, y=pos.y, style=data.style, color=data.letterColor}
    -- the server wants one of our slots: give it up and rebuild elsewhere
    for index, owned in pairs(ids) do
        if owned == id then ids[index] = nil; state.rebuild = true end
    end
    for index, owned in pairs(alt) do
        if owned == id then alt[index] = nil; state.rebuild = true end
    end
    if war.active and war.ids[id] then
        war.rec[id] = rec
        if state.enabled then return false end
    end
    recent[#recent+1] = {id=id, t=now(), rec=rec}
    while #recent > 40 do table.remove(recent, 1) end
    if not state.enabled then return end
    if data.text == 'TIME:' or (isTimeLabel(data.text) and inRegion(rec)) then
        startWar(id, rec)
        return false
    end
    if war.active and now() - war.t0 <= CFG.burst and inRegion(rec) then
        addWarId(id, rec)
        return false
    end
end
function sampev.onTextDrawSetString(id, text)
    if war.active and war.ids[id] and war.rec[id] then
        war.rec[id].text = text
        if state.enabled then return false end
    end
end
function sampev.onTextDrawHide(id)
    if war.active and war.ids[id] then
        war.ids[id] = nil; war.rec[id] = nil
        if id == war.label or not next(war.ids) then endWar() end
        return false
    end
end

-- war already running when the script loaded (or /table was re-enabled): adopt the board that already exists on screen
local lastAdopt = 0
local function safe(name, id)
    local fn = _G[name]
    if type(fn) ~= 'function' then return nil end
    local ok, a, b = pcall(fn, id)
    if ok then return a, b end
end
local function adoptExisting()
    if war.active or not state.enabled or sampGetGamestate() ~= 3 then return end
    local own = {}
    for _, id in pairs(ids) do own[id] = true end
    for _, id in pairs(alt) do own[id] = true end
    local all, label = {}, nil
    for id = 0, 2047 do
        if not own[id] and sampTextdrawIsExists(id) then
            local x, y = safe('sampTextdrawGetPos', id)
            local rec = {text=safe('sampTextdrawGetString', id) or '', x=x or 0, y=y or 0, style=safe('sampTextdrawGetStyle', id)}
            all[#all+1] = {id=id, rec=rec}
            if not label and (rec.text == 'TIME:' or (isTimeLabel(rec.text) and inRegion(rec))) then label = id end
        end
    end
    if not label then return end
    war.active = true; war.t0 = now(); war.ids = {}; war.rec = {}; war.label = label
    state.testing = false
    local n = 0
    for _, e in ipairs(all) do
        if e.id == label or inRegion(e.rec) then addWarId(e.id, e.rec); n = n + 1 end
    end
    print('[2k24tablo] adopted running war board: '..n..' textdraws')
end

function main()
    repeat wait(100) until isSampAvailable()
    sampRegisterChatCommand('table', function()
        state.enabled = not state.enabled
        if not state.enabled then state.testing = false; endWar() end
    end)
    sampRegisterChatCommand('tabletest', function()
        if war.active then return end
        state.testing = not state.testing
        if not state.testing then hideDraws() end
    end)
    while true do
        wait(state.active and 30 or 150)
        if not isSampAvailable() or sampGetGamestate() ~= 3 then
            if state.active then hideDraws() end
            war.active = false; war.ids = {}; war.rec = {}; state.testing = false
        else
            if state.rebuild then state.rebuild = false; hideDraws() end
            if not war.active and state.enabled and now() - lastAdopt > 1 then
                lastAdopt = now()
                local okA, errA = pcall(adoptExisting)
                if not okA then print('[2k24tablo] '..tostring(errA)) end
            end
            local ok, err = pcall(render)
            if not ok then
                print('[2k24tablo] '..tostring(err))
                pcall(hideDraws)
            end
        end
    end
end
function onScriptTerminate(script)
    if script == thisScript() and isSampAvailable() then pcall(hideDraws) end
end