-- Unified 2k24tablo + 2k26tablo with in-game layout and test selectors.
-- Commands:
--   /table      - toggle the script on/off
--   /tablemode 24|26 - select classic 2k24 or modern 2k26 layout
--   /tabletest1 - test the classic 2k24 layout
--   /tabletest2 - test the modern 2k26 layout
--   /tabletest  - toggle test board using the selected layout
--   /tablefont  - change the 2k26 font (0-3)
--   /tabletitle - change the 2k26 title font (0-3)
--   /tabledump  - print the last server textdraws (id/text/x/y/style) to chat + moonloader.log
--                 -> use it to tune CFG.triggers and CFG.region for your server
require 'lib.moonloader'
script_name('Табло капта 2k24/2k26')
local bit = require 'bit'
local sampev = require 'samp.events'

local CFG = {
    -- if ANY of these (case-insensitive, plain text) appears in a server textdraw, it is treated as the war board start
    triggers = {'GHETTO', 'GANG WAR', 'TIME:'}, -- includes 2k24's Gang Wars / TIME: board labels
    -- area where the server's board lives (640x480 coordinates). Textdraws inside it that arrive
    -- right after the trigger are swallowed. Tune with /tabledump.
    region = {x1=0, x2=340, y1=90, y2=340},
    burst = 2.0,          -- seconds after the trigger textdraw during which neighbours count as part of the board
    rowTol = 14,          -- max Y distance between a team name and its number
    useServerTitle = false,-- take the title text from the server (e.g. GHETTO); false -> CFG.title
    title = 'GHETTO',
    classicTitle = 'Gang Wars', -- 2k24 layout title
    titleFont = nil,      -- font of the title only (nil = same as CFG.font). Live switch: /tabletitle <0-3>
    maxRows = 2,          -- a capture is always between two gangs
    pos = {x=22.0, y=230.0}, -- top-left corner of the new board
    width = 140.0,
    testMinutes = 15,
    splitTimer = true,    -- draw the timer as 3 textdraws (MM / : / SS) so other scripts that hide "time-looking" textdraws can't match it
    timerGap = 1.1,       -- half distance between minutes and seconds (textdraw units, scaled). Raise if the colon touches the digits
    font = 1,             -- 1 = clean bold sans (like the reference), 2 = wide techno caps. Live switch: /tablefont <0-3>
    radius = 3.8,         -- corner radius (scaled with `scale`)
    scale = 0.8,          -- overall size of the board (1.0 = big, 0.8 = compact). Everything scales with it
    skull = true,         -- draw a skull icon right of the deaths number
    skullDim = 0.34,      -- 0 = white skull; 0.3-0.4 = grey skull (a see-through board-colored plate is laid over the model)
    skullModel = 1254,    -- object/pickup model shown as the skull (try 1313 or 1254 if you don't see it)
    skullRot = {0.0, 0.0, 0.0}, skullZoom = 1.0, -- model rotation (x,y,z) and zoom
    headerH = 36,         -- header height
    rowH = 31,            -- height of one team row
    gradBottomInset = 0, -- pixels: the last row's tint stops this many px above the board bottom (raise to 1 if a light line shows under the board)
}

-- board colors (ARGB)
local COL = {
    box      = 0xFF141419,
    timerBox = 0xFF202027,
    timerBorder = 0xFF3A3A44,
    title    = 0xFFFFFFFF,
    timer    = 0xFFD2D2D8,
    kills    = 0xFFFFFFFF,
    default  = 0xFFB08A98,
}
-- gang colors (RGB), matched by a part of the gang name (case-insensitive). The first match wins.
-- the color is used for the team name and for the tint of its row; unknown teams fall back to the color the server sent
local GANGS = {
    {'grove',  0x008000}, -- Grove Street: green
    {'ballas', 0x800080}, -- Ballas: purple
    {'vagos',  0xFFD700}, -- Los Santos Vagos: yellow
    {'aztec',  0x00CED1}, -- Varrios Los Aztecas: turquoise
    {'rifa',   0x4169E1}, -- Rifa: blue
}
local function gangColor(name)
    local low = tostring(name or ''):lower()
    for _, g in ipairs(GANGS) do
        if low:find(g[1], 1, true) then return bit.bor(0xFF000000, g[2]) end
    end
    return nil
end

-- row background is a left->right fade made of GS NESTED OPAQUE layers: every layer starts at the left edge and is shorter
-- than the previous one, and its color is pre-blended with the dark board (so no translucent stacking, no rounding drift).
-- 32 layers = steps of ~1 color level, i.e. a smooth fade without visible bands
local GS = 32
local GA = 0.32 -- tint strength at the very left edge (0..1)
local function gradAlpha(k) return math.floor(255 * GA * (k - 0.5) / GS + 0.5) end
local GRAD_EDGE = gradAlpha(GS) -- what the far-left part of a row looks like

local draws, order, ids, alt = {}, {}, {}, {}
local refs = {}
local war = {active=false, ids={}, rec={}, t0=0, label=nil}
local recent = {}
local state = {lastTime=nil, enabled=true, active=false, testing=false, rebuild=false, rows=0, testT0=0, mode=26, testMode=26}

local function now() return os.clock() end

-- ===== debug (/tabledebug) =====
-- logs every server textdraw event + parsed board state to moonloader/ghettotablo_debug.txt (and moonloader.log)
local dbgOn, dbgT, dbgSig = false, 0, ''
local dbgLast = {}
local function dbgPath() return getWorkingDirectory() .. '\\ghettotablo_debug.txt' end
local function dbg(fmt, ...)
    if not dbgOn then return end
    local ok, line = pcall(string.format, fmt, ...)
    if not ok then line = tostring(fmt) end
    line = string.format('[%s] %s', os.date('%H:%M:%S'), line)
    print('[ghettotablo-dbg] ' .. line)
    local f = io.open(dbgPath(), 'a')
    if f then f:write(line .. '\n'); f:close() end
end
local function tl(t) return tostring(t or ''):find('%d+%s*:%s*%d+') and '  <== TIMER-LIKE' or '' end

local function C(c) return bit.tobit(c) end
local function withAlpha(c, a)
    return bit.bor(bit.lshift(a, 24), bit.band(c or 0xFFFFFF, 0xFFFFFF))
end

-- lighten a color towards white so the team name stays readable on its own tinted row
local function lighten(c, t)
    local function ch(v) return math.floor(v + (255 - v) * t) end
    local r = ch(bit.band(bit.rshift(c, 16), 0xFF))
    local g = ch(bit.band(bit.rshift(c, 8), 0xFF))
    local b = ch(bit.band(c, 0xFF))
    return bit.bor(0xFF000000, bit.lshift(r, 16), bit.lshift(g, 8), b)
end

-- opaque color = fg laid over bg with alpha a (0..255). Used for the rounded corner of the last row:
-- opaque boxes can overlap each other freely (translucent ones would stack up into stripes)
local function blend(bg, fg, a)
    local t = a / 255
    local function ch(sh)
        local b = bit.band(bit.rshift(bg, sh), 0xFF)
        local f = bit.band(bit.rshift(fg, sh), 0xFF)
        return math.floor(b + (f - b) * t + 0.5)
    end
    return bit.bor(0xFF000000, bit.lshift(ch(16), 16), bit.lshift(ch(8), 8), ch(0))
end

local function D(t)
    return {
        text = t.text or '_', x = t.x, y = t.y,
        letter = t.letter or {0.33, 1.4}, color = t.color or 0xFFFFFFFF,
        box = t.box or 0, boxColor = t.boxColor or 0, size = t.size or 1280.0,
        align = t.align or 1, font = t.font or CFG.font,
        shadow = t.shadow or 0, outline = t.outline or 0,
        model = t.model, sizeY = t.sizeY, sprite = t.sprite,
    }
end

local function createDraw(index, id)
    local d = draws[index]
    if sampTextdrawIsExists(id) then sampTextdrawDelete(id) end
    if d.sprite then
        sampTextdrawCreate(id, d.text, d.x, d.y)
        sampTextdrawSetLetterSizeAndColor(id, 0.5, 1.0, C(d.color))
        sampTextdrawSetStyle(id, 4)
        sampTextdrawSetBoxColorAndSize(id, 0, C(0x00000000), d.size, d.sizeY)
        return
    end
    if d.model then
        sampTextdrawCreate(id, '_', d.x, d.y)
        sampTextdrawSetLetterSizeAndColor(id, 0.5, 1.0, C(0xFFFFFFFF))
        sampTextdrawSetStyle(id, 5)
        sampTextdrawSetBoxColorAndSize(id, 0, C(0x00000000), d.size, d.sizeY)
        -- the preview background is the textdraw's "background" color (shadow/outline color): make it fully transparent
        sampTextdrawSetShadow(id, 0, C(0x00000000))
        sampTextdrawSetOutlineColor(id, 0, C(0x00000000))
        local r = CFG.skullRot
        local ok = pcall(sampTextdrawSetModelRotationZoomVehColor, id, d.model, r[1], r[2], r[3], CFG.skullZoom, 0, 0)
        if not ok then
            pcall(sampTextdrawSetPreviewModel, id, d.model)
            pcall(sampTextdrawSetPreviewRot, id, r[1], r[2], r[3], CFG.skullZoom)
        end
        return
    end
    sampTextdrawCreate(id, d.text, d.x, d.y)
    sampTextdrawSetLetterSizeAndColor(id, d.letter[1], d.letter[2], C(d.color))
    local sizeX, sizeY = d.size, 0.0
    if type(d.size) == 'table' then sizeX, sizeY = d.size[1], d.size[2] end
    sampTextdrawSetBoxColorAndSize(id, d.box, C(d.boxColor), sizeX, sizeY)
    if d.align > 0 then sampTextdrawSetAlign(id, d.align) end
    sampTextdrawSetProportional(id, 1)
    sampTextdrawSetStyle(id, d.font)
    sampTextdrawSetShadow(id, d.shadow, C(0xFF000000))
    sampTextdrawSetOutlineColor(id, d.outline, C(0xFF000000))
end

local function hideDraws()
    state.active = false
    state.rows = 0
    refs = {}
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

-- double buffering: draw the changed line on the spare slot first, then drop the old one in the same tick (no flicker)
local function update(index, f)
    local textChanged = false
    local id, spare, d = ids[index], alt[index], draws[index]
    if not id or not spare or not d then return end
    local changed = not sampTextdrawIsExists(id)
    local textOnly = true
    if f.text ~= nil and d.text ~= f.text then d.text = f.text; changed = true; textChanged = true end
    if f.color ~= nil and d.color ~= f.color then d.color = f.color; changed = true; textOnly = false end
    if f.boxColor ~= nil and d.boxColor ~= f.boxColor then d.boxColor = f.boxColor; changed = true; textOnly = false end
    if not changed then return end
    -- only the text changed (timer / deaths): rewrite it on the live textdraw, nothing is deleted or recreated -> no blink
    if textOnly and textChanged and sampTextdrawIsExists(id) and not d.model and not d.sprite then
        if pcall(sampTextdrawSetString, id, d.text) then return end
    end
    createDraw(index, spare)
    if sampTextdrawIsExists(id) then sampTextdrawDelete(id) end
    ids[index], alt[index] = spare, id
end

local function slotBusy(id)
    return sampTextdrawIsExists(id) or war.ids[id]
end

-- box height in px -> letter Y size (measured: height ~ 9.04 * letterY + 3)
-- tiny letter width for pure boxes: a box is never narrower than its (blank) glyph, so thin columns need a ~0 glyph width
local BOXLX = 0.02
-- measured on screen: a box is drawn PADX wider on both sides (and PADY above/below) than its coordinates say,
-- so every box is shifted/shrunk by these to make the board exactly the size we ask for
local PADX, PADY = 1.33, 1.4
local function boxLy(h) return math.max(0.1, (h - 3) / 9.04) end


local function add(d) draws[#draws + 1] = d; return #draws end

-- ===== pixel-exact, anti-aliased rounded rectangles (boxes only, no sprites) =====
-- Everything is laid out in WHOLE SCREEN PIXELS relative to the board origin g.ox/g.oy, so every edge sits exactly on the
-- pixel grid (no random rounding => all four corners come out identical). A box given in pixels l,t,r,b (r/b exclusive):
local function pxBox(g, l, t, r, b, color)
    local ux, uy = 640 / g.sw, 448 / g.sh
    local x = (g.ox + l) * ux + PADX
    local size = math.max((g.ox + r) * ux - PADX, x + 0.05) -- a box is never thinner than ~2*PADX; extra width must be hidden
    local y = (g.oy + t) * uy + PADY
    return add(D{text='_', x=x, y=y, letter={BOXLX, boxLy((b - t) * uy)}, box=1, boxColor=color, size=size})
end

-- quarter-disc of radius R px: which pixels are inside (>=50% covered) and how much the border pixels are covered
local function cornerProfile(R)
    local SS = 4
    local cov = {}
    for cy = 0, R - 1 do
        cov[cy] = {}
        for cx = 0, R - 1 do
            local n = 0
            for sy = 0, SS - 1 do
                for sx = 0, SS - 1 do
                    local dx = cx + (sx + 0.5) / SS - R
                    local dy = cy + (sy + 0.5) / SS - R
                    if dx * dx + dy * dy <= R * R then n = n + 1 end
                end
            end
            cov[cy][cx] = n / (SS * SS)
        end
    end
    -- the corner as nested rectangles: a "step" starts at column x and skips t rows at the top (and bottom)
    local steps = {}
    for cx = 0, R - 1 do
        local t = R
        for cy = 0, R - 1 do
            if cov[cy][cx] >= 0.5 then t = cy; break end
        end
        local last = steps[#steps]
        if not last or last.t ~= t then steps[#steps + 1] = {x = cx, t = t} end
    end
    if steps[#steps].t ~= 0 then steps[#steps + 1] = {x = R, t = 0} end
    -- anti-aliasing fringes: partly covered pixels just outside every step
    local fr = {}
    for i, s in ipairs(steps) do
        if s.t > 0 then -- pixel row above the flat run of this step
            local xe = steps[i + 1] and steps[i + 1].x or R
            local sum, n = 0, 0
            for cx = s.x, xe - 1 do sum = sum + cov[s.t - 1][cx]; n = n + 1 end
            local a = math.floor(255 * sum / math.max(1, n) + 0.5)
            if a >= 10 then fr[#fr + 1] = {kind = 'h', x = s.x, t = s.t, a = a} end
        end
        if s.x > 0 then -- pixel column left of the riser of this step
            local sum, n = 0, 0
            for cy = s.t, steps[i - 1].t - 1 do sum = sum + cov[cy][s.x - 1]; n = n + 1 end
            local a = math.floor(255 * sum / math.max(1, n) + 0.5)
            if a >= 10 then fr[#fr + 1] = {kind = 'v', x = s.x, t = s.t, a = a} end
        end
    end
    return steps, fr
end

-- rounded rectangle at pixel l,t of size w x h. Order matters: translucent fringes first (they extend under the opaque body,
-- where they are hidden, so only the 1px border ring stays visible), then the opaque body made of nested rectangles.
-- returns: the bottom-left fringe pieces (so the last team row can tint them), the corner steps, the radius used
local function roundRectPx(g, l, t, w, h, R, color)
    R = math.max(1, math.min(R, math.floor(math.min(w, h) / 2)))
    local steps, fr = cornerProfile(R)
    local bl = {}
    local midX, midY = math.floor(w / 2), math.floor(h / 2)
    for corner = 1, 4 do -- 1 top-left, 2 top-right, 3 bottom-left, 4 bottom-right
        local right = (corner == 2 or corner == 4)
        local bottom = (corner == 3 or corner == 4)
        for _, f in ipairs(fr) do
            local u0, v0
            if f.kind == 'h' then u0, v0 = f.x, f.t - 1 else u0, v0 = f.x - 1, f.t end
            local bx0, bx1 = u0, midX
            local by0, by1 = v0, midY
            if right then bx0, bx1 = w - midX, w - u0 end
            if bottom then by0, by1 = h - midY, h - v0 end
            local idx = pxBox(g, l + bx0, t + by0, l + bx1, t + by1, withAlpha(color, f.a))
            if corner == 3 then bl[#bl + 1] = {idx = idx, a = f.a} end
        end
    end
    for _, s in ipairs(steps) do
        pxBox(g, l + s.x, t + s.t, l + w - s.x, t + h - s.t, color)
    end
    return bl, steps, R
end

local function ensureModernLayout(count)
    if state.active and state.rows == count then return true end
    hideDraws()
    if sampGetGamestate() ~= 3 then return false end
    local S = CFG.scale
    local sw, sh = getScreenResolution()
    local ux, uy = 640 / sw, 448 / sh -- one screen pixel in textdraw units
    local function px_(v) return math.floor(v / ux + 0.5) end -- units -> whole pixels (x)
    local function py_(v) return math.floor(v / uy + 0.5) end -- units -> whole pixels (y)
    local g = {sw = sw, sh = sh, ox = px_(CFG.pos.x), oy = py_(CFG.pos.y)}
    local x0, y0 = g.ox * ux, g.oy * uy
    local Wp = px_(CFG.width * S)
    local hhp, rhp = py_(CFG.headerH * S), py_(CFG.rowH * S)
    local Hp = hhp + count * rhp
    local W, hh, rh = Wp * ux, hhp * uy, rhp * uy
    local R = math.max(3, px_(CFG.radius * S))

    local blf, steps
    blf, steps, R = roundRectPx(g, 0, 0, Wp, Hp, R, COL.box)
    refs.blf = blf

    -- timer plate (border + fill)
    local pwp, php = px_(24 * S), py_(11 * S)
    local pl = Wp - px_(8 * S) - pwp
    local pt = math.floor((hhp - php) / 2)
    local Rp = math.max(2, px_(1.0 * S))
    roundRectPx(g, pl - 1, pt - 1, pwp + 2, php + 2, Rp + 1, COL.timerBorder)
    roundRectPx(g, pl, pt, pwp, php, Rp, COL.timerBox)
    local px, py, pw, ph = x0 + pl * ux, y0 + pt * uy, pwp * ux, php * uy
    refs.title = add(D{text=CFG.title, x=x0 + 8 * S, y=y0 + hh / 2 - 11.4 * S, letter={0.34 * S, 2.0 * S}, color=COL.title, align=1, font=CFG.titleFont})
    local tcx, ty, tl = px + pw / 2, py + ph / 2 - 4.8 * S, {0.19 * S, 0.85 * S}
    if CFG.splitTimer then
        local gap = CFG.timerGap * S
        refs.timerM = add(D{text='--', x=tcx - gap, y=ty, letter=tl, color=COL.timer, align=3})
        refs.timerC = add(D{text=':',  x=tcx,       y=ty, letter=tl, color=COL.timer, align=2})
        refs.timerS = add(D{text='--', x=tcx + gap, y=ty, letter=tl, color=COL.timer, align=1})
    else
        refs.timer = add(D{text='--:--', x=tcx, y=ty, letter=tl, color=COL.timer, align=2})
    end

    local sk = 12 * S
    local skx = x0 + W - 7 * S - sk
    refs.rows = {}
    for i = 1, count do
        local r = {segs={}, corner={}}
        local rowYp = hhp + (i - 1) * rhp
        local rowY = y0 + rowYp * uy
        local last = (i == count)
        local eps = last and math.max(0, math.floor(CFG.gradBottomInset)) or 0
        -- fade layers, widest first (painter's order): each next layer is shorter and a bit stronger
        for k = 1, GS do
            local edgep = math.max(2, math.floor(Wp * 0.5 * (GS - k + 1) / GS + 0.5)) -- from 50% of the width down to ~4%
            local col = blend(COL.box, COL.default, gradAlpha(k))
            if last then
                -- the last row starts after the rounded corner zone; the corner itself is drawn below
                r.segs[k] = pxBox(g, R, rowYp, math.max(edgep, R + 1), Hp - eps, col)
            else
                r.segs[k] = pxBox(g, 0, rowYp, edgep, rowYp + rhp, col)
            end
        end
        if last then
            -- bottom-left corner of the tint: the SAME pixel steps as the board, opaque (pre-blended = all layers together).
            -- Drawn after the layer bodies so any overlap with them is invisible (same color).
            for _, s in ipairs(steps) do
                if s.x < R then
                    r.corner[#r.corner + 1] = pxBox(g, s.x, rowYp, R, Hp - s.t - eps, blend(COL.box, COL.default, GRAD_EDGE))
                end
            end
        end
        r.name = add(D{text='-', x=x0 + 8 * S, y=rowY + rh / 2 - 8.5 * S, letter={0.23 * S, 1.5 * S}, color=COL.default, align=1})
        local right = CFG.skull and (skx - 1.0 * S) or (x0 + W - 8 * S)
        r.kills = add(D{text='0', x=right, y=rowY + rh / 2 - 10.8 * S, letter={0.30 * S, 1.9 * S}, color=COL.kills, align=3})
        if CFG.skull then
            r.skull = add(D{model=CFG.skullModel, x=skx, y=rowY + (rh - sk) / 2, size=sk, sizeY=sk})
            if CFG.skullDim and CFG.skullDim > 0 then
                -- the right part of the board is plain board color (the fade ends at 50%), so a see-through plate of that
                -- color is invisible around the skull and only dims the white model to grey
                local skl = px_(skx - x0)
                local skt = rowYp + py_((rh - sk) / 2)
                r.skullDim = pxBox(g, skl, skt, skl + px_(sk), skt + py_(sk),
                    withAlpha(COL.box, math.floor(255 * math.min(1, CFG.skullDim) + 0.5)))
            end
        end
        refs.rows[i] = r
    end

    local total = #draws
    for k = 1, total do order[k] = k end

    local need = 2 * total
    local base
    for candidate = 2047 - need, 0, -1 do
        local free = true
        for id = candidate, candidate + need - 1 do
            if slotBusy(id) then free = false; break end
        end
        if free then base = candidate; break end
    end
    if not base then draws = {}; order = {}; refs = {}; return false end
    for n, index in ipairs(order) do
        ids[index] = base + 2 * (n - 1)
        alt[index] = base + 2 * (n - 1) + 1
        createDraw(index, ids[index])
    end
    state.rows = count
    state.active = true
    return true
end

local function argb(c)
    c = bit.band(c, 0xFFFFFFFF)
    return bit.tobit(bit.bor(bit.lshift(bit.band(c, 0xFF), 24), bit.rshift(c, 8)))
end

-- Compact layout from 2k24tablo. It uses the same collected war data and textdraw allocator as 2k26.
local function ensureClassicLayout(count)
    if state.active and state.rows == count and state.mode == 24 then return true end
    hideDraws()
    if sampGetGamestate() ~= 3 then return false end

    local templates = {
        [0] = D{text='_', x=21.0, y=230.0, letter={0.7, 6.6}, color=0xFFFFFFFF,
                box=1, boxColor=argb(112), size={130.0, 0.0}, align=1, font=1, shadow=1, outline=0},
        [1] = D{text=CFG.classicTitle, x=77.0, y=228.0, letter={0.35, 1.7}, color=argb(4282006271),
                box=0, size={1280.0, 1280.0}, align=2, font=2, shadow=2, outline=1},
        [2] = D{text='Time: --:--', x=22.0, y=244.0, letter={0.35, 1.4}, color=argb(3503063551),
                box=0, size={1280.0, 1280.0}, align=0, font=2, shadow=2, outline=1},
    }
    local step = math.min(15, 158 / math.max(1, count - 1))
    for i = 0, 2 do draws[i] = templates[i]; order[#order + 1] = i end
    for i = 1, count do
        local d = D{text='-', x=22.0, y=259 + (i - 1) * step, letter={0.35, math.min(1.4, step / 10.5)},
                    color=argb(3503063551), box=0, size={1280.0, 1280.0}, align=0, font=2, shadow=2, outline=1}
        draws[i + 2] = d
        order[#order + 1] = i + 2
    end
    draws[0].letter[2] = 6.6 + math.max(0, 259 + (count - 1) * step + 15 - 289) / 9
    draws[1].text = CFG.classicTitle
    draws[1].letter[1] = math.min(0.35, 11 / math.max(1, #CFG.classicTitle))

    local need = 2 * #order - 1 -- box uses one id; each textdraw gets a spare id for flicker-free updates
    local base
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
    state.rows = count
    state.active = true
    return true
end

local function ensureLayout(count)
    if state.mode == 24 then return ensureClassicLayout(count) end
    return ensureModernLayout(count)
end

-- ===== board detection / parsing =====
local function isTrigger(text)
    local up = tostring(text or ''):upper()
    for _, p in ipairs(CFG.triggers) do
        if up:find(p, 1, true) then return true end
    end
    return false
end

local function clean(t)
    t = tostring(t or ''):gsub('~[%a]~', ''):gsub('^%s+', ''):gsub('%s+$', '')
    return t
end

local function toMMSS(sec)
    sec = math.max(0, sec)
    return string.format('%02d:%02d', math.floor(sec / 60), sec % 60)
end

local function collect()
    if state.testing then
        local el = now() - state.testT0
        if state.testMode == 24 then
            return {title=CFG.classicTitle, time='14:58', teams={
                {name='Grove', kills='15', color=gangColor('Grove')},
                {name='Ballas', kills='9', color=gangColor('Ballas')},
            }}
        end
        local left = CFG.testMinutes * 60 - math.floor(el) % (CFG.testMinutes * 60)
        -- test = one capture between two gangs; the pair changes every 5 s so every gang color can be checked
        local gangs = {'Grove', 'Ballas', 'Vagos', 'Aztec', 'Rifa'}
        local a = math.floor(el / 5) % #gangs + 1
        local b = a % #gangs + 1
        local test = {{gangs[a], 33, 7}, {gangs[b], 24, 11}}
        local teams = {}
        for i, t in ipairs(test) do
            teams[i] = {name=t[1], kills=tostring(t[2] + math.floor(el / t[3])), color=gangColor(t[1])}
        end
        return {title=CFG.title, time=toMMSS(left), teams=teams}
    end
    if not war.active then return nil end

    local names, nums, timer = {}, {}, nil
    for id, r in pairs(war.rec) do
        local t = clean(r.text)
        if r.style == 4 or r.style == 5 then
            -- sprite / model preview (icons), skip
        elseif t == '' or t == '_' or t:upper() == 'BOX' then
            -- empty
        elseif isTrigger(t) then
            -- title (if the server puts the timer in the same string, e.g. "TIME: 12:34", take it)
            local tmm = t:match('(%d+:%d+:%d+)') or t:match('(%d+:%d+)')
            if tmm then timer = tmm end
        elseif t:match('^%d+:%d+$') or t:match('^%d+:%d+:%d+$') then
            timer = t
        elseif t:match('^%d+$') then
            nums[#nums + 1] = {x=r.x, y=r.y, text=t}
        elseif not t:find('%a') then
            -- something like "№103" with no letters: square number, skip
        elseif t:match('^[^%w]*%d+$') then
            -- "№103" style label, skip
        else
            local nm, sc = t:match('^(.-)%s*:%s*(%d+)$')
            if nm and nm ~= '' then
                names[#names + 1] = {y=r.y, text=nm, kills=sc, color=r.color}
            else
                names[#names + 1] = {y=r.y, text=t, color=r.color}
            end
        end
    end
    if #names == 0 then return nil end
    table.sort(names, function(a, b) return a.y < b.y end)
    while #names > CFG.maxRows do table.remove(names) end

    local teams = {}
    for _, n in ipairs(names) do
        local kills = n.kills
        if not kills then
            -- numbers in the same row: deaths is the left-most one (players count is to the right of it)
            local row = {}
            for i, s in ipairs(nums) do
                if math.abs(s.y - n.y) <= CFG.rowTol then row[#row + 1] = i end
            end
            local best
            for _, i in ipairs(row) do
                if not best or nums[i].x < nums[best].x then best = i end
            end
            kills = best and nums[best].text or '0'
            table.sort(row, function(a, b) return a > b end)
            for _, i in ipairs(row) do table.remove(nums, i) end -- also drop the players count of that row
        end
        local nm = (n.text:gsub('_', ' '))
        local col = gangColor(nm) -- known gang -> its own color, otherwise the color the server sent
        if not col and n.color then col = withAlpha(n.color, 0xFF) end
        teams[#teams + 1] = {name=nm, kills=kills, color=col or COL.default}
    end

    local title = CFG.title
    if CFG.useServerTitle and war.label and war.rec[war.label] then
        local st = clean(war.rec[war.label].text)
        if st ~= '' then title = st end
    end
    return {title=title, time=timer, teams=teams}
end

local function render()
    local info = collect()
    if not info then
        if state.active then hideDraws() end
        return
    end
    if not ensureLayout(#info.teams) then return end
    if state.mode == 24 then
        update(1, {text=CFG.classicTitle})
        update(2, {text='Time: '..(info.time or state.lastTime or '--:--')})
        for i, team in ipairs(info.teams) do
            update(i + 2, {text=team.name..': '..tostring(team.kills or '0')})
        end
        for index, id in pairs(ids) do
            if draws[index] and not sampTextdrawIsExists(id) then createDraw(index, id) end
        end
        return
    end
    update(refs.title, {text=info.title})
    if info.time then state.lastTime = info.time end
    local tm = info.time or state.lastTime or '--:--'
    if refs.timerM then
        local m, sec = tm:match('^(.-):(.*)$')
        update(refs.timerM, {text=(m and m ~= '') and m or '--'})
        update(refs.timerS, {text=(sec and sec ~= '') and sec or '--'})
    else
        update(refs.timer, {text=tm})
    end
    for i, team in ipairs(info.teams) do
        local r = refs.rows[i]
        for k = 1, GS do if r.segs[k] then update(r.segs[k], {boxColor=blend(COL.box, team.color, gradAlpha(k))}) end end
        for _, idx in ipairs(r.corner or {}) do update(idx, {boxColor=blend(COL.box, team.color, GRAD_EDGE)}) end
        update(r.name, {text=team.name, color=team.color})
        update(r.kills, {text=team.kills})
    end
    -- anti-aliasing pixels of the bottom-left corner take the tint of the last row
    local lastTeam = info.teams[#info.teams]
    if lastTeam then
        for _, e in ipairs(refs.blf or {}) do
            update(e.idx, {boxColor=withAlpha(blend(COL.box, lastTeam.color, GRAD_EDGE), e.a)})
        end
    end
    for index, id in pairs(ids) do
        if draws[index] and not sampTextdrawIsExists(id) then createDraw(index, id) end
    end
end

-- ===== server textdraw interception =====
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
    state.lastTime = nil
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

function sampev.onShowTextDraw(id, data)
    local pos = data.position or {x=0, y=0}
    local rec = {text=data.text, x=pos.x, y=pos.y, style=data.style, color=data.letterColor}
    dbg('SHOW id=%d text="%s" x=%.1f y=%.1f style=%s color=%s inRegion=%s warActive=%s%s', id, tostring(data.text),
        pos.x or 0, pos.y or 0, tostring(data.style), tostring(data.letterColor), tostring(inRegion(rec)), tostring(war.active), tl(data.text))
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
    recent[#recent + 1] = {id=id, t=now(), rec=rec}
    while #recent > 40 do table.remove(recent, 1) end
    if not state.enabled then return end
    if isTrigger(data.text) then
        startWar(id, rec)
        return false
    end
    if war.active and now() - war.t0 <= CFG.burst and inRegion(rec) then
        addWarId(id, rec)
        return false
    end
    -- the timer may appear later than the burst window: still take it if it is inside the board area
    if war.active and inRegion(rec) and clean(data.text):match('^%d+:%d+') then
        addWarId(id, rec)
        return false
    end
end
function sampev.onTextDrawSetString(id, text)
    if dbgOn and dbgLast[id] ~= text then
        dbgLast[id] = text
        dbg('SETSTR id=%d text="%s" inWar=%s%s', id, tostring(text), tostring(war.active and war.ids[id] and true or false), tl(text))
    end
    if war.active and war.ids[id] and war.rec[id] then
        war.rec[id].text = text
        if state.enabled then return false end
    end
end
function sampev.onDisplayGameText(style, time, text)
    dbg('GAMETEXT style=%s time=%s text="%s"%s', tostring(style), tostring(time), tostring(text), tl(text))
end
function sampev.onServerMessage(color, text)
    if dbgOn and tostring(text):find('%d+:%d+') then dbg('CHAT "%s"', tostring(text)) end
end
function sampev.onTextDrawHide(id)
    dbg('HIDE id=%d inWar=%s', id, tostring(war.active and war.ids[id] and true or false))
    if war.active and war.ids[id] then
        war.ids[id] = nil; war.rec[id] = nil
        if id == war.label or not next(war.ids) then endWar() end
        return false
    end
end

-- war already running when the script loaded (or /table was re-enabled): adopt the board already on screen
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
            local rec = {text=safe('sampTextdrawGetString', id) or '', x=x or 0, y=y or 0,
                         style=safe('sampTextdrawGetStyle', id), color=safe('sampTextdrawGetLetterColor', id)}
            all[#all + 1] = {id=id, rec=rec}
            if not label and isTrigger(rec.text) then label = id end
        end
    end
    if not label then return end
    war.active = true; war.t0 = now(); war.ids = {}; war.rec = {}; war.label = label
    state.testing = false
    local n = 0
    for _, e in ipairs(all) do
        if e.id == label or inRegion(e.rec) then addWarId(e.id, e.rec); n = n + 1 end
    end
    print('[ghettotablo] adopted running war board: ' .. n .. ' textdraws')
end

local function dbgSnapshot(tag)
    dbg('---- SNAPSHOT (%s) war.active=%s ----', tag, tostring(war.active))
    local own = {}
    for _, id in pairs(ids) do own[id] = true end
    for _, id in pairs(alt) do own[id] = true end
    for id = 0, 2047 do
        if not own[id] and sampTextdrawIsExists(id) then
            local x, y = safe('sampTextdrawGetPos', id)
            dbg('  EXISTS id=%d text="%s" x=%.1f y=%.1f style=%s color=%s inWar=%s', id,
                tostring(safe('sampTextdrawGetString', id)), x or 0, y or 0,
                tostring(safe('sampTextdrawGetStyle', id)), tostring(safe('sampTextdrawGetLetterColor', id)),
                tostring(war.ids[id] and true or false))
        end
    end
    local list = {}
    for id in pairs(war.rec) do list[#list + 1] = id end
    table.sort(list)
    for _, id in ipairs(list) do
        local r = war.rec[id]
        dbg('  WARREC id=%d text="%s" x=%.1f y=%.1f style=%s', id, tostring(r.text), r.x or 0, r.y or 0, tostring(r.style))
    end
end

local function dbgState()
    local ok, info = pcall(collect)
    if ok and info then
        local t = {}
        for _, tm in ipairs(info.teams) do t[#t + 1] = tm.name .. '=' .. tostring(tm.kills) end
        dbg('PARSED title="%s" time=%s lastTime=%s teams=[%s]', tostring(info.title), tostring(info.time), tostring(state.lastTime), table.concat(t, ', '))
    else
        dbg('PARSED nil (%s)', tostring(info))
    end
    local list = {}
    for id in pairs(war.rec) do list[#list + 1] = id end
    table.sort(list)
    local parts = {}
    for _, id in ipairs(list) do parts[#parts + 1] = id .. '=' .. tostring(war.rec[id].text) end
    local sig = table.concat(parts, '|')
    if sig ~= dbgSig then
        dbgSig = sig
        dbg('WAR active=%s label=%s ids=%d', tostring(war.active), tostring(war.label), #list)
        for _, id in ipairs(list) do
            local r = war.rec[id]
            dbg('  rec id=%d text="%s" x=%.1f y=%.1f style=%s%s', id, tostring(r.text), r.x or 0, r.y or 0, tostring(r.style), tl(r.text))
        end
    end
end

function main()
    repeat wait(100) until isSampAvailable()
    sampRegisterChatCommand('table', function()
        state.enabled = not state.enabled
        if not state.enabled then state.testing = false; endWar() end
        sampAddChatMessage('[ghettotablo] ' .. (state.enabled and 'ON' or 'OFF'), 0xFFFFFF)
    end)
    sampRegisterChatCommand('tablemode', function(arg)
        local value = tostring(arg or ''):match('^%s*(.-)%s*$')
        if value == '' then
            sampAddChatMessage('[ghettotablo] Current layout: 2k' .. state.mode .. '. Use /tablemode 24 or /tablemode 26', 0xFFFFFF)
            return
        end
        local mode = tonumber(value)
        if mode ~= 24 and mode ~= 26 then
            sampAddChatMessage('[ghettotablo] Use /tablemode 24 or /tablemode 26', 0xFFFFFF)
            return
        end
        state.mode = mode
        if state.testing then state.testMode = mode; state.testT0 = now() end
        hideDraws()
        sampAddChatMessage('[ghettotablo] Layout set to 2k' .. mode, 0xFFFFFF)
    end)
    sampRegisterChatCommand('tabledebug', function()
        dbgOn = not dbgOn
        dbgLast = {}; dbgSig = ''; dbgT = 0
        if dbgOn then
            local f = io.open(dbgPath(), 'w')
            if f then
                f:write('ghettotablo debug log\n'); f:close()
                sampAddChatMessage('[ghettotablo] DEBUG ON, file OK: ' .. dbgPath(), 0xFFFFFF)
            else
                sampAddChatMessage('[ghettotablo] DEBUG ON, but CANNOT write the file. Look in moonloader.log instead', 0xFFAA00)
            end
            dbgSnapshot('start')
        else
            sampAddChatMessage('[ghettotablo] DEBUG OFF', 0xFFFFFF)
        end
    end)
    local function startTest(mode)
        if war.active then
            sampAddChatMessage('[ghettotablo] Test is unavailable during an active war board', 0xFFFFFF)
            return
        end
        state.mode = mode
        state.testMode = mode
        state.testing = true
        state.testT0 = now()
        hideDraws()
        sampAddChatMessage('[ghettotablo] Test board: 2k' .. mode, 0xFFFFFF)
    end
    sampRegisterChatCommand('tabletest1', function() startTest(24) end)
    sampRegisterChatCommand('tabletest2', function() startTest(26) end)
    sampRegisterChatCommand('tabletest', function()
        if war.active then
            sampAddChatMessage('[ghettotablo] Test is unavailable during an active war board', 0xFFFFFF)
            return
        end
        if state.testing then
            state.testing = false
            hideDraws()
            sampAddChatMessage('[ghettotablo] Test board OFF', 0xFFFFFF)
        else
            startTest(state.mode)
        end
    end)
    sampRegisterChatCommand('tablefont', function(arg)
        local n = tonumber(arg)
        if n and n >= 0 and n <= 3 then CFG.font = n; hideDraws() end
        sampAddChatMessage('[ghettotablo] font = ' .. CFG.font, 0xFFFFFF)
    end)
    sampRegisterChatCommand('tabletitle', function(arg)
        local n = tonumber(arg)
        if n and n >= 0 and n <= 3 then CFG.titleFont = n; hideDraws() end
        sampAddChatMessage('[ghettotablo] title font = ' .. tostring(CFG.titleFont or CFG.font), 0xFFFFFF)
    end)
    sampRegisterChatCommand('tabledump', function()
        print('[ghettotablo] ---- last server textdraws ----')
        for _, e in ipairs(recent) do
            local line = string.format('id=%d text="%s" x=%.1f y=%.1f style=%s',
                e.id, tostring(e.rec.text), e.rec.x, e.rec.y, tostring(e.rec.style))
            print('[ghettotablo] ' .. line)
        end
        sampAddChatMessage('[ghettotablo] dumped ' .. #recent .. ' textdraws to moonloader.log', 0xFFFFFF)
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
                if not okA then print('[ghettotablo] ' .. tostring(errA)) end
            end
            if dbgOn and now() - dbgT > 3 then dbgT = now(); pcall(dbgState) end
            local ok, err = pcall(render)
            if not ok then
                print('[ghettotablo] ' .. tostring(err))
                pcall(hideDraws)
            end
        end
    end
end
function onScriptTerminate(script)
    if script == thisScript() and isSampAvailable() then pcall(hideDraws) end
end
