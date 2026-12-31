-- mlight: local dependencies in this script's Lua state.
do
    local dir = getWorkingDirectory() .. '\\mlight\\'
    package.path = package.path .. ';' .. dir .. 'lib\\?.lua;' .. dir .. '?.lua'
    package.cpath = package.cpath .. ';' .. dir .. 'lib\\?.dll'
end
script_author('bary')
script_name('KeyBoard')
script_version('4.0 MAX FPS')
local inicfg = require 'inicfg'
local imgui = require 'imgui'
local encoding = require 'encoding'
encoding.default = 'CP1251'
u8 = encoding.UTF8
local iniFile = 'keyboard.ini'
local ini = inicfg.load({
	config = {
		active = false,
		mode = 0,
		move = true,
		theme = 0,
		lite = false
	},
	mouse = {
		active = false,
		x = 10,
		y = 200,
	},
	pos = {
		x = 10,
		y = 500
	}
}, iniFile)
if not doesFileExist('moonloader/config/'..iniFile) then inicfg.save(ini, iniFile) end

local settings = imgui.ImBool(false)
local keyboard = imgui.ImBool(ini.config.active)
local mouse = imgui.ImBool(ini.mouse.active)
local keyboard_type = imgui.ImInt(ini.config.mode)
local move = imgui.ImBool(ini.config.move)
local keyboard_pos = imgui.ImVec2(ini.pos.x, ini.pos.y)
local mouse_pos = imgui.ImVec2(ini.mouse.x, ini.mouse.y)
local theme = imgui.ImInt(ini.config.theme)
local lite = imgui.ImBool(ini.config.lite)

local wheel = {}

-- ================= MAX FPS BOOST =================
-- Pre-allocate ALL ImVec2/ImVec4 once at load - zero GC pressure per frame
local vec_a, vec_b, vec_t, vec_d = imgui.ImVec2(0,0), imgui.ImVec2(0,0), imgui.ImVec2(0,0), imgui.ImVec2(0,0)
local col_off = imgui.ImVec4(0, 0, 0, 0.4)
local col_zero = imgui.ImVec4(0, 0, 0, 0)
local PAD_X, PAD_Y = 5.0, 2.4
local layout_cache = {}
local mouse_cache = {}

-- Upvalue hot functions - avoids global/table lookup every frame
local isKeyDown = isKeyDown
local os_clock = os.clock
local math_abs = math.abs
local math_floor = math.floor
local string_rep = string.rep
local string_find = string.find
local table_insert = table.insert
local table_remove = table.remove
local ipairs = ipairs

-- Frame-rate limiter: skip rendering if less than N ms since last draw
-- Set to 0 to disable, 0.016 for ~60fps cap on the overlay, 0.033 for ~30fps
local RENDER_INTERVAL = 0 -- seconds between overlay redraws (0 = every game frame)
local last_render_time = 0

-- Pre-allocated style cache per frame - avoid repeated GetStyle() / GetColorU32()
local cached_active_u32 = 0
local cached_off_u32 = 0
local cached_text_u32 = 0
local cached_border_u32 = nil
local cached_rounding = 0
local style_cached_frame = -1

-- Per-theme overrides for the KEY overlay only (keyboard / mouse).
-- Anything not set here falls back to the usual style colours.
-- White theme (index 6): black keys like other themes, pressed keys are white.
local key_theme = {
	[6] = {
		active      = {1.00, 1.00, 1.00, 1.00}, -- pressed key background
		text        = {0.93, 0.93, 0.95, 1.00}, -- label on a normal (black) key
		active_text = {0.08, 0.08, 0.10, 1.00}  -- label on a pressed (white) key
	}
}
local key_active_col, key_text_col, key_active_text_col = nil, nil, nil
local cached_active_text_u32 = 0
local function applyTheme()
	styles[theme.v]()
	local kt = key_theme[theme.v]
	key_active_col      = kt and kt.active      and imgui.ImVec4(kt.active[1], kt.active[2], kt.active[3], kt.active[4]) or nil
	key_text_col        = kt and kt.text        and imgui.ImVec4(kt.text[1], kt.text[2], kt.text[3], kt.text[4]) or nil
	key_active_text_col = kt and kt.active_text and imgui.ImVec4(kt.active_text[1], kt.active_text[2], kt.active_text[3], kt.active_text[4]) or nil
	style_cached_frame = -1
end

local function cacheStyleColors()
	local frame = imgui.GetFrameCount and imgui.GetFrameCount() or -1
	if frame == style_cached_frame then return end
	style_cached_frame = frame
	local style = imgui.GetStyle()
	cached_active_u32 = imgui.GetColorU32(key_active_col or style.Colors[imgui.Col.ButtonActive])
	cached_off_u32 = imgui.GetColorU32(col_off)
	cached_text_u32 = imgui.GetColorU32(key_text_col or style.Colors[imgui.Col.Text])
	cached_active_text_u32 = key_active_text_col and imgui.GetColorU32(key_active_text_col) or cached_text_u32
	local border = style.Colors[imgui.Col.Border]
	cached_border_u32 = (not lite.v and border.w > 0) and imgui.GetColorU32(border) or nil
	cached_rounding = style.ChildWindowRounding
end

function main()
	sampRegisterChatCommand('keyboard', function() settings.v = not settings.v end)
	while true do
		wait(0)
		imgui.Process = settings.v or keyboard.v or mouse.v
		imgui.ShowCursor = settings.v
		local delta = getMousewheelDelta()
		if delta ~= 0 then table_insert(wheel, {delta, os_clock() + 0.05}) end
	end
end

-- Build text "runs": merge adjacent keys on same row into batched text draws
local function buildRuns(list)
	local runs, solo, chunks, cur, prev = {}, {}, {}, nil, nil
	local bar_w = imgui.CalcTextSize('|').x
	local space_w = (imgui.CalcTextSize(string_rep(' ', 40) .. '|').x - bar_w) / 40
	if space_w < 1 then space_w = 4 end
	local function textw(str) return imgui.CalcTextSize(str .. '|').x - bar_w end
	for n = 1, #list do
		local k = list[n]
		if not prev or math_abs(k.y - prev.y) > 0.5 or math_abs(k.h - prev.h) > 0.5 or k.x < prev.x or k.x - (prev.x + prev.w) > 4.5 then
			cur = {x = k.x, y = k.y, w = k.w, h = k.h, keys = {}}
			runs[#runs + 1] = cur
		else
			cur.w = (k.x + k.w) - cur.x
		end
		cur.keys[#cur.keys + 1] = k
		prev = k
	end
	for _, r in ipairs(runs) do
		local c = nil
		for _, k in ipairs(r.keys) do
			if string_find(k.label, '\n', 1, true) then
				solo[#solo + 1] = k
			elseif string_find(k.label, '%S') then
				local tx = k.x + PAD_X
				local pad = c and math_floor((tx - (c.x + textw(c.t))) / space_w + 0.5) or 0
				if not c or pad > 6 then
					c = {x = tx, y = r.y + PAD_Y, t = k.label}
					chunks[#chunks + 1] = c
				else
					if pad < 0 then pad = 0 end
					c.t = c.t .. string_rep(' ', pad) .. k.label
				end
			end
		end
		r.keys = nil
	end
	return runs, solo, chunks
end

-- Build layout once per keyboard type - all coords cached permanently
local function buildKeyboardLayout(kt)
	local o = imgui.GetCursorScreenPos()
	local ox, oy = o.x, o.y
	local list, maxX, maxY = {}, 0, 0
	for i, line in ipairs(keyboards[kt + 1]) do
		if (kt == 0 or kt == 1) and i == 4 then
			imgui.SetCursorPosY(68)
		elseif (kt == 0 or kt == 1) and i == 6 then
			imgui.SetCursorPosY(112)
		end
		for key, v in ipairs(line) do
			local size = imgui.CalcTextSize(v[1])
			local w = size.x + 11
			local h = (v[1] == '\n+' or v[1] == '\nE') and size.y + 14 or size.y + 5
			local p = imgui.GetCursorScreenPos()
			local rx, ry = p.x - ox, p.y - oy
			list[#list + 1] = {label = v[1], vk = v[2], x = rx, y = ry, w = w, h = h}
			if rx + w > maxX then maxX = rx + w end
			if ry + h > maxY then maxY = ry + h end
			vec_d.x, vec_d.y = w, h
			imgui.Dummy(vec_d)
			if key ~= #line then
				imgui.SameLine()
				if v[3] then imgui.SameLine(imgui.GetCursorPosX() + v[3]) end
			end
		end
	end
	local runs, solo, chunks = buildRuns(list)
	-- Pre-allocate ImVec2 for every key/run/chunk - never again during drawing
	for n = 1, #list do
		local k = list[n]
		k.a = imgui.ImVec2(0, 0)
		k.b = imgui.ImVec2(0, 0)
		k.t = imgui.ImVec2(0, 0)
	end
	for n = 1, #runs do
		local r = runs[n]
		r.a = imgui.ImVec2(0, 0)
		r.b = imgui.ImVec2(0, 0)
	end
	for n = 1, #chunks do
		local c = chunks[n]
		c.ta = imgui.ImVec2(0, 0)
	end
	return {keys = list, w = maxX, h = maxY, runs = runs, solo = solo, chunks = chunks, ox = -1, oy = -1}
end

local function drawKeyboard()
	local kt = keyboard_type.v
	imgui.PushStyleVar(imgui.StyleVar.WindowPadding, imgui.ImVec2(5.0, 2.4))
	imgui.PushStyleColor(imgui.Col.WindowBg, imgui.ImVec4(0, 0, 0, 0))
	imgui.SetNextWindowPos(keyboard_pos, imgui.Cond.FirstUseEver, imgui.ImVec2(0, 0))
	imgui.Begin('##keyboard', _, imgui.WindowFlags.NoResize + imgui.WindowFlags.NoTitleBar + imgui.WindowFlags.AlwaysAutoResize + (move.v and 0 or imgui.WindowFlags.NoMove))
		keyboard_pos = imgui.GetWindowPos()
		local o = imgui.GetCursorScreenPos()
		local ox, oy = o.x, o.y
		local layout = layout_cache[kt]
		if not layout then
			layout = buildKeyboardLayout(kt)
			layout_cache[kt] = layout
		else
			vec_d.x, vec_d.y = layout.w, layout.h
			imgui.Dummy(vec_d)
		end

		-- Cache style once per frame
		cacheStyleColors()
		local dl = imgui.GetWindowDrawList()
		local active_u32 = cached_active_u32
		local off_u32 = cached_off_u32
		local text_u32 = cached_text_u32
		local active_text_u32 = cached_active_text_u32
		local border_u32 = cached_border_u32
		local rounding = cached_rounding
		local keys = layout.keys

		-- Recalc absolute positions only when window moves
		if layout.ox ~= ox or layout.oy ~= oy then
			layout.ox, layout.oy = ox, oy
			for n = 1, #keys do
				local k = keys[n]
				k.a.x, k.a.y = ox + k.x, oy + k.y
				k.b.x, k.b.y = k.a.x + k.w, k.a.y + k.h
				k.t.x, k.t.y = k.a.x + PAD_X, k.a.y + PAD_Y
			end
			local runs = layout.runs
			for n = 1, #runs do
				local r = runs[n]
				r.a.x, r.a.y = ox + r.x, oy + r.y
				r.b.x, r.b.y = r.a.x + r.w, r.a.y + r.h
			end
			local chunks = layout.chunks
			for n = 1, #chunks do
				local c = chunks[n]
				c.ta.x, c.ta.y = ox + c.x, oy + c.y
			end
		end

		-- Direct function refs - skips metatable __index per call
		local AddRectFilled, AddRect, AddText = dl.AddRectFilled, dl.AddRect, dl.AddText
		if lite.v then
			-- ULTRA LITE: merged background rects + only pressed keys highlighted + batched text
			local runs, solo = layout.runs, layout.solo
			for n = 1, #runs do
				local r = runs[n]
				AddRectFilled(dl, r.a, r.b, off_u32, rounding)
			end
			-- Only draw active-key highlights (skip inactive = huge save)
			for n = 1, #keys do
				local k = keys[n]
				if isKeyDown(k.vk) then AddRectFilled(dl, k.a, k.b, active_u32, rounding) end
			end
			-- Batched text - one AddText per chunk of merged labels
			local chunks = layout.chunks
			for n = 1, #chunks do
				local c = chunks[n]
				AddText(dl, c.ta, text_u32, c.t)
			end
			for n = 1, #solo do
				local k = solo[n]
				AddText(dl, k.t, text_u32, k.label)
			end
			if active_text_u32 ~= text_u32 then
				for n = 1, #keys do
					local k = keys[n]
					if isKeyDown(k.vk) then AddText(dl, k.t, active_text_u32, k.label) end
				end
			end
		else
			-- Normal mode - still optimized via direct dl method refs & pre-alloc'd vecs
			for n = 1, #keys do
				local k = keys[n]
				local down = isKeyDown(k.vk)
				AddRectFilled(dl, k.a, k.b, down and active_u32 or off_u32, rounding)
				if border_u32 then AddRect(dl, k.a, k.b, border_u32, rounding) end
				AddText(dl, k.t, down and active_text_u32 or text_u32, k.label)
			end
		end
	imgui.End()
	imgui.PopStyleColor()
	imgui.PopStyleVar()
end

local function drawMouse()
	imgui.PushStyleVar(imgui.StyleVar.WindowPadding, imgui.ImVec2(5.0, 2.4))
	imgui.PushStyleColor(imgui.Col.WindowBg, imgui.ImVec4(0, 0, 0, 0))
	imgui.SetNextWindowPos(mouse_pos, imgui.Cond.FirstUseEver, imgui.ImVec2(0, 0))
	imgui.Begin('##mouse', _, imgui.WindowFlags.NoResize + imgui.WindowFlags.NoTitleBar + imgui.WindowFlags.AlwaysAutoResize + (move.v and 0 or imgui.WindowFlags.NoMove))
		mouse_pos = imgui.GetWindowPos()
		local dl = imgui.GetWindowDrawList()
		cacheStyleColors()
		local active_u32 = cached_active_u32
		local off_u32 = cached_off_u32
		local text_u32 = cached_text_u32
		local active_text_u32 = cached_active_text_u32
		local border_u32 = cached_border_u32
		local rounding = cached_rounding
		local AddRectFilled, AddRect, AddText = dl.AddRectFilled, dl.AddRect, dl.AddText
		for key, v in ipairs(mouse_keys) do
			if key == 2 then renderWheel() imgui.SetCursorPosY(18) elseif key == 3 then imgui.SetCursorPosY(2) end
			local m = mouse_cache[key]
			if not m then
				local size = imgui.CalcTextSize(v[1])
				local w = v[4] and v[4] or size.x + 11
				local h = v[3] and v[3] or size.y + 5
				m = {w = w, h = h, tx = (w - size.x) / 2, ty = v[3] and (h - size.y) / 2 or PAD_Y}
				mouse_cache[key] = m
			end
			local p = imgui.GetCursorScreenPos()
			vec_a.x, vec_a.y = p.x, p.y
			vec_b.x, vec_b.y = p.x + m.w, p.y + m.h
			local down = isKeyDown(v[2])
			AddRectFilled(dl, vec_a, vec_b, down and active_u32 or off_u32, rounding)
			if border_u32 then AddRect(dl, vec_a, vec_b, border_u32, rounding) end
			vec_t.x, vec_t.y = p.x + m.tx, p.y + m.ty
			AddText(dl, vec_t, down and active_text_u32 or text_u32, v[1])
			vec_d.x, vec_d.y = m.w, m.h
			imgui.Dummy(vec_d)
			if key ~= 3 then imgui.SameLine() end
		end
	imgui.End()
	imgui.PopStyleColor()
	imgui.PopStyleVar()
end

function imgui.OnDrawFrame()
	-- Optional frame-rate limiter for the overlay
	if RENDER_INTERVAL > 0 then
		local now = os_clock()
		if now - last_render_time < RENDER_INTERVAL then
			if settings.v then
				local X, Y = getScreenResolution()
				imgui.SetNextWindowSize(imgui.ImVec2(194, 120), imgui.Cond.FirstUseEver)
				imgui.SetNextWindowPos(imgui.ImVec2(X / 2, Y / 2), imgui.Cond.FirstUseEver, imgui.ImVec2(0.5, 0.5))
				imgui.Begin(u8'Settings', settings, imgui.WindowFlags.NoResize + imgui.WindowFlags.AlwaysAutoResize)
				imgui.End()
			end
			return
		end
		last_render_time = now
	end

	local X, Y = getScreenResolution()
	if settings.v then
		imgui.SetNextWindowSize(imgui.ImVec2(194, 120), imgui.Cond.FirstUseEver)
		imgui.SetNextWindowPos(imgui.ImVec2(X / 2, Y / 2), imgui.Cond.FirstUseEver, imgui.ImVec2(0.5, 0.5))
		imgui.Begin(u8'KeyBoard Settings', settings, imgui.WindowFlags.NoResize + imgui.WindowFlags.AlwaysAutoResize)
			imgui.PushItemWidth(140)
			imgui.Combo(u8'Keyboard type', keyboard_type, {u8'Full', u8'No NumPad', u8'Numbers', u8'Phone', u8'Gaming'})
			imgui.PopItemWidth()
			imgui.Checkbox(u8'Show keyboard', keyboard)
			imgui.Checkbox(u8'Show mouse', mouse)
			imgui.Checkbox(u8'Allow moving', move)
			imgui.Checkbox(u8'FPS Mode (lite)', lite)
			imgui.PushItemWidth(140)
			if imgui.Combo(u8'Theme', theme, {u8'Green', u8'Red', u8'Pink', u8'Purple', u8'Crimson', u8'Yellow', u8'White'}) then applyTheme() layout_cache = {} mouse_cache = {} end
			imgui.PopItemWidth()
			imgui.SetCursorPosX((imgui.GetWindowWidth()-imgui.CalcTextSize('by CaJlaT').x)/2)
			imgui.TextDisabled('by CaJlaT')
		imgui.End()
	end
	if keyboard.v then drawKeyboard() end
	if mouse.v then drawMouse() end
end

function renderWheel()
	if #wheel > 0 then
		local p = imgui.GetCursorScreenPos()
		local dl = imgui.GetWindowDrawList()
		local active_col = cached_active_u32
		local zero_u32 = imgui.GetColorU32(col_zero)
		vec_a.x, vec_a.y = p.x, p.y
		vec_b.x, vec_b.y = p.x + 36, p.y + 34
		dl:AddRectFilled(vec_a, vec_b, wheel[1][1] > 0 and active_col or zero_u32, 10)
		vec_a.x, vec_a.y = p.x, p.y + 16
		vec_b.x, vec_b.y = p.x + 36, p.y + 49
		dl:AddRectFilled(vec_a, vec_b, wheel[1][1] < 0 and active_col or zero_u32, 10)
		if wheel[1][2] < os_clock() then
			table_remove(wheel, 1)
		end
	end
end

function onScriptTerminate(s)
	if s == thisScript() then
		ini.config.active = keyboard.v
		ini.mouse.active = mouse.v
		ini.config.mode = keyboard_type.v
		ini.config.move = move.v
		ini.config.theme = theme.v
		ini.config.lite = lite.v
		ini.pos.x, ini.pos.y = keyboard_pos.x, keyboard_pos.y
		ini.mouse.x, ini.mouse.y = mouse_pos.x, mouse_pos.y
		inicfg.save(ini, iniFile)
	end
end

keyboards = {
	{
		{
			{'Esc', 0x1B},
			{'F1', 0x70},
			{'F2', 0x71},
			{'F3', 0x72},
			{'F4', 0x73},
			{'F5', 0x74},
			{'F6', 0x75},
			{'F7', 0x76},
			{'F8', 0x77},
			{'F9', 0x78},
			{'F10', 0x79},
			{'F11', 0x7A},
			{'F12', 0x7B, 23},
			{'PS', 0x2C},
			{'SL', 0x91},
			{'P', 0x13},
		},
		{
			{'`', 0xC0},
			{'1', 0x31},
			{'2', 0x32},
			{'3', 0x33},
			{'4', 0x34},
			{'5', 0x35},
			{'6', 0x36},
			{'7', 0x37},
			{'8', 0x38},
			{'9', 0x39},
			{'0', 0x30},
			{'-', 0xBD},
			{'+', 0xBB},
			{'<-', 0x08},
			{'Ins', 0x2D},
			{'Home', 0x24},
			{'PgUp', 0x21},
			{'NL', 0x90},
			{'/', 0x6F},
			{'*', 0x6A},
			{'-', 0x6D},
		},
		{
			{'Tab', 0x09},
			{'Q', 0x51},
			{'W', 0x57},
			{'E', 0x45},
			{'R', 0x52},
			{'T', 0x54},
			{'Y', 0x59},
			{'U', 0x55},
			{'I', 0x49},
			{'O', 0x4F},
			{'P', 0x50},
			{'[', 0xDB},
			{']', 0xDD},
			{'\\', 0xDC},
			{'Del', 0x2E},
			{'End', 0x23},
			{'PgDn', 0x22, 6},
			{'7', 0x67},
			{'8', 0x68},
			{'9', 0x69},
			{'\n+', 0x6B},
		},
		{
			{'Caps ', 0x14},
			{'A', 0x41},
			{'S', 0x53},
			{'D', 0x44},
			{'F', 0x46},
			{'G', 0x47},
			{'H', 0x48},
			{'J', 0x4A},
			{'K', 0x4B},
			{'L', 0x4C},
			{';', 0xBA},
			{'\'', 0xDE},
			{' Enter ', 0x0D, 96},
			{'4', 0x64},
			{'5', 0x65},
			{'6', 0x66},
		},
		{
			{' LShift  ', 0xA0},
			{'Z', 0x5A},
			{'X', 0x58},
			{'C', 0x43},
			{'V', 0x56},
			{'B', 0x42},
			{'N', 0x4E},
			{'M', 0x4D},
			{',', 0xBC},
			{'.', 0xBE},
			{'/', 0xBF},
			{' RShift  ', 0xA1, 37},
			{'/\\', 0x26, 37},
			{'1', 0x61},
			{'2', 0x62},
			{'3', 0x63},
			{'\nE', 0x0D},
		},
		{
			{'Ctrl', 0xA2},
			{'Win', 0x5B},
			{'Alt', 0xA4},
			{'                             ', 0x20},
			{'Alt', 0xA5},
			{'Win', 0x5C},
			{'Ctrl', 0xA3, 17},
			{'<', 0x25},
			{'\\/', 0x28},
			{'>', 0x27, 16},
			{'0      ', 0x60},
			{'.', 0x6E},
		}
	},
	{
		{
			{'Esc', 0x1B},
			{'F1', 0x70},
			{'F2', 0x71},
			{'F3', 0x72},
			{'F4', 0x73},
			{'F5', 0x74},
			{'F6', 0x75},
			{'F7', 0x76},
			{'F8', 0x77},
			{'F9', 0x78},
			{'F10', 0x79},
			{'F11', 0x7A},
			{'F12', 0x7B},
		},
		{
			{'`', 0xC0},
			{'1', 0x31},
			{'2', 0x32},
			{'3', 0x33},
			{'4', 0x34},
			{'5', 0x35},
			{'6', 0x36},
			{'7', 0x37},
			{'8', 0x38},
			{'9', 0x39},
			{'0', 0x30},
			{'-', 0xBD},
			{'+', 0xBB},
			{'<-', 0x08},
			{'Ins', 0x2D},
			{'Home', 0x24},
			{'PU', 0x21},
		},
		{
			{'Tab', 0x09},
			{'Q', 0x51},
			{'W', 0x57},
			{'E', 0x45},
			{'R', 0x52},
			{'T', 0x54},
			{'Y', 0x59},
			{'U', 0x55},
			{'I', 0x49},
			{'O', 0x4F},
			{'P', 0x50},
			{'[', 0xDB},
			{']', 0xDD},
			{'\\', 0xDC},
			{'Del', 0x2E},
			{'End', 0x23},
			{'PD', 0x22},
		},
		{
			{'Caps ', 0x14},
			{'A', 0x41},
			{'S', 0x53},
			{'D', 0x44},
			{'F', 0x46},
			{'G', 0x47},
			{'H', 0x48},
			{'J', 0x4A},
			{'K', 0x4B},
			{'L', 0x4C},
			{';', 0xBA},
			{'\'', 0xDE},
			{' Enter ', 0x0D},
		},
		{
			{' LShift  ', 0xA0},
			{'Z', 0x5A},
			{'X', 0x58},
			{'C', 0x43},
			{'V', 0x56},
			{'B', 0x42},
			{'N', 0x4E},
			{'M', 0x4D},
			{',', 0xBC},
			{'.', 0xBE},
			{'/', 0xBF},
			{' RShift  ', 0xA1, 33},
			{'/\\', 0x26},
		},
		{
			{'Ctrl', 0xA2},
			{'Win', 0x5B},
			{'Alt', 0xA4},
			{'                              ', 0x20},
			{'Alt', 0xA5},
			{'Win', 0x5C},
			{'Ctrl', 0xA3, 10},
			{'<', 0x25},
			{'\\/', 0x28},
			{'>', 0x27},
		}
	},
	{
		{
			{'1', 0x31},
			{'2', 0x32},
			{'3', 0x33},
			{'4', 0x34},
			{'5', 0x35},
			{'6', 0x36},
			{'7', 0x37},
			{'8', 0x38},
			{'9', 0x39},
			{'0', 0x30},
		},
		{
			{'N', 0x4E},
			{' Enter ', 0x0D},
		}
	},
	{
		{
			{'1', 0x31},
			{'2', 0x32},
			{'3', 0x33},
		},
		{
			{'4', 0x34},
			{'5', 0x35},
			{'6', 0x36},
		},
		{
			{'7', 0x37},
			{'8', 0x38},
			{'9', 0x39},
		},
		{
			{'0', 0x30},
			{'N', 0x4E},
		},
		{
			{' Enter ', 0x0D},
		}
	},
	{
		{
			{'Tab', 0x09},
			{'Q', 0x51},
			{'W', 0x57},
			{'E', 0x45},
			{'R', 0x52},
		},
		{
			{'Shift', 0x10},
			{'A', 0x41},
			{'S', 0x53},
			{'D', 0x44},
			{'C', 0x43},
		},
		{
			{'Ctrl', 0xA2},
			{'Alt', 0xA4},
			{'             ', 0x20},
		}
	}
}

mouse_keys = {
	{'LMB', 0x01, 50},
	{'MMB', 0x04},
	{'RMB', 0x02, 50},
	{'FWD', 0x06, _, 53},
	{'BWD', 0x05, _, 53},
}

styles = {
	[0] = function()
		imgui.SwitchContext()
		local style = imgui.GetStyle()
		local colors = style.Colors
		local clr = imgui.Col
		local ImVec4 = imgui.ImVec4
		style.WindowRounding = 10
		style.ChildWindowRounding = 10
		style.FrameRounding = 6.0
		style.ItemSpacing = imgui.ImVec2(3.0, 3.0)
		style.ItemInnerSpacing = imgui.ImVec2(3.0, 3.0)
		style.IndentSpacing = 21
		style.ScrollbarSize = 10.0
		style.ScrollbarRounding = 13
		style.GrabMinSize = 17.0
		style.GrabRounding = 16.0
		style.WindowTitleAlign = imgui.ImVec2(0.5, 0.5)
		style.ButtonTextAlign = imgui.ImVec2(0.5, 0.5)
		colors[clr.Text]                   = ImVec4(0.90, 0.90, 0.90, 1.00)
		colors[clr.TextDisabled]           = ImVec4(0.00, 0.69, 0.33, 1.00)
		colors[clr.WindowBg]               = ImVec4(0.08, 0.08, 0.08, 1.00)
		colors[clr.ChildWindowBg]          = ImVec4(0.10, 0.10, 0.10, 1.00)
		colors[clr.PopupBg]                = ImVec4(0.08, 0.08, 0.08, 1.00)
		colors[clr.Border]                 = ImVec4(0.70, 0.70, 0.70, 0.40)
		colors[clr.BorderShadow]           = ImVec4(0.00, 0.00, 0.00, 0.00)
		colors[clr.FrameBg]                = ImVec4(0.15, 0.15, 0.15, 1.00)
		colors[clr.FrameBgHovered]         = ImVec4(0.19, 0.19, 0.19, 0.71)
		colors[clr.FrameBgActive]          = ImVec4(0.34, 0.34, 0.34, 0.79)
		colors[clr.TitleBg]                = ImVec4(0.00, 0.69, 0.33, 0.80)
		colors[clr.TitleBgActive]          = ImVec4(0.00, 0.74, 0.36, 1.00)
		colors[clr.TitleBgCollapsed]       = ImVec4(0.00, 0.69, 0.33, 0.50)
		colors[clr.MenuBarBg]              = ImVec4(0.00, 0.80, 0.38, 1.00)
		colors[clr.ScrollbarBg]            = ImVec4(0.16, 0.16, 0.16, 1.00)
		colors[clr.ScrollbarGrab]          = ImVec4(0.00, 0.69, 0.33, 1.00)
		colors[clr.ScrollbarGrabHovered]   = ImVec4(0.00, 0.82, 0.39, 1.00)
		colors[clr.ScrollbarGrabActive]    = ImVec4(0.00, 1.00, 0.48, 1.00)
		colors[clr.ComboBg]                = ImVec4(0.20, 0.20, 0.20, 0.99)
		colors[clr.CheckMark]              = ImVec4(0.00, 0.69, 0.33, 1.00)
		colors[clr.SliderGrab]             = ImVec4(0.00, 0.69, 0.33, 1.00)
		colors[clr.SliderGrabActive]       = ImVec4(0.00, 0.77, 0.37, 1.00)
		colors[clr.Button]                 = ImVec4(0.00, 0.69, 0.33, 1.00)
		colors[clr.ButtonHovered]          = ImVec4(0.00, 0.82, 0.39, 1.00)
		colors[clr.ButtonActive]           = ImVec4(0.00, 0.87, 0.42, 1.00)
		colors[clr.Header]                 = ImVec4(0.00, 0.69, 0.33, 1.00)
		colors[clr.HeaderHovered]          = ImVec4(0.00, 0.76, 0.37, 0.57)
		colors[clr.HeaderActive]           = ImVec4(0.00, 0.88, 0.42, 0.89)
		colors[clr.Separator]              = ImVec4(1.00, 1.00, 1.00, 0.40)
		colors[clr.SeparatorHovered]       = ImVec4(1.00, 1.00, 1.00, 0.60)
		colors[clr.SeparatorActive]        = ImVec4(1.00, 1.00, 1.00, 0.80)
		colors[clr.ResizeGrip]             = ImVec4(0.00, 0.69, 0.33, 1.00)
		colors[clr.ResizeGripHovered]      = ImVec4(0.00, 0.76, 0.37, 1.00)
		colors[clr.ResizeGripActive]       = ImVec4(0.00, 0.86, 0.41, 1.00)
		colors[clr.CloseButton]            = ImVec4(0.00, 0.82, 0.39, 1.00)
		colors[clr.CloseButtonHovered]     = ImVec4(0.00, 0.88, 0.42, 1.00)
		colors[clr.CloseButtonActive]      = ImVec4(0.00, 1.00, 0.48, 1.00)
		colors[clr.PlotLines]              = ImVec4(0.00, 0.69, 0.33, 1.00)
		colors[clr.PlotLinesHovered]       = ImVec4(0.00, 0.74, 0.36, 1.00)
		colors[clr.PlotHistogram]          = ImVec4(0.00, 0.69, 0.33, 1.00)
		colors[clr.PlotHistogramHovered]   = ImVec4(0.00, 0.80, 0.38, 1.00)
		colors[clr.TextSelectedBg]         = ImVec4(0.00, 0.69, 0.33, 0.72)
		colors[clr.ModalWindowDarkening]   = ImVec4(0.17, 0.17, 0.17, 0.48)
	end,
	function()
		imgui.SwitchContext()
		local style = imgui.GetStyle()
		local colors = style.Colors
		local clr = imgui.Col
		local ImVec4 = imgui.ImVec4
		style.WindowRounding = 10
		style.ChildWindowRounding = 10
		style.FrameRounding = 6.0
		style.ItemSpacing = imgui.ImVec2(3.0, 3.0)
		style.ItemInnerSpacing = imgui.ImVec2(3.0, 3.0)
		style.IndentSpacing = 21
		style.ScrollbarSize = 10.0
		style.ScrollbarRounding = 13
		style.GrabMinSize = 17.0
		style.GrabRounding = 16.0
		style.WindowTitleAlign = imgui.ImVec2(0.5, 0.5)
		style.ButtonTextAlign = imgui.ImVec2(0.5, 0.5)
		colors[clr.Text]                   = ImVec4(0.95, 0.96, 0.98, 1.00)
		colors[clr.TextDisabled]           = ImVec4(1.00, 0.28, 0.28, 1.00)
		colors[clr.WindowBg]               = ImVec4(0.14, 0.14, 0.14, 1.00)
		colors[clr.ChildWindowBg]          = ImVec4(0.12, 0.12, 0.12, 1.00)
		colors[clr.PopupBg]                = ImVec4(0.08, 0.08, 0.08, 0.94)
		colors[clr.Border]                 = ImVec4(0.14, 0.14, 0.14, 1.00)
		colors[clr.BorderShadow]           = ImVec4(1.00, 1.00, 1.00, 0.00)
		colors[clr.FrameBg]                = ImVec4(0.22, 0.22, 0.22, 1.00)
		colors[clr.FrameBgHovered]         = ImVec4(0.18, 0.18, 0.18, 1.00)
		colors[clr.FrameBgActive]          = ImVec4(0.09, 0.12, 0.14, 1.00)
		colors[clr.TitleBg]                = ImVec4(0.14, 0.14, 0.14, 0.81)
		colors[clr.TitleBgActive]          = ImVec4(0.14, 0.14, 0.14, 1.00)
		colors[clr.TitleBgCollapsed]       = ImVec4(0.00, 0.00, 0.00, 0.51)
		colors[clr.MenuBarBg]              = ImVec4(0.20, 0.20, 0.20, 1.00)
		colors[clr.ScrollbarBg]            = ImVec4(0.02, 0.02, 0.02, 0.39)
		colors[clr.ScrollbarGrab]          = ImVec4(0.36, 0.36, 0.36, 1.00)
		colors[clr.ScrollbarGrabHovered]   = ImVec4(0.18, 0.22, 0.25, 1.00)
		colors[clr.ScrollbarGrabActive]    = ImVec4(0.24, 0.24, 0.24, 1.00)
		colors[clr.ComboBg]                = ImVec4(0.24, 0.24, 0.24, 1.00)
		colors[clr.CheckMark]              = ImVec4(1.00, 0.28, 0.28, 1.00)
		colors[clr.SliderGrab]             = ImVec4(1.00, 0.28, 0.28, 1.00)
		colors[clr.SliderGrabActive]       = ImVec4(1.00, 0.28, 0.28, 1.00)
		colors[clr.Button]                 = ImVec4(1.00, 0.28, 0.28, 1.00)
		colors[clr.ButtonHovered]          = ImVec4(1.00, 0.39, 0.39, 1.00)
		colors[clr.ButtonActive]           = ImVec4(1.00, 0.21, 0.21, 1.00)
		colors[clr.Header]                 = ImVec4(1.00, 0.28, 0.28, 1.00)
		colors[clr.HeaderHovered]          = ImVec4(1.00, 0.39, 0.39, 1.00)
		colors[clr.HeaderActive]           = ImVec4(1.00, 0.21, 0.21, 1.00)
		colors[clr.ResizeGrip]             = ImVec4(1.00, 0.28, 0.28, 1.00)
		colors[clr.ResizeGripHovered]      = ImVec4(1.00, 0.39, 0.39, 1.00)
		colors[clr.ResizeGripActive]       = ImVec4(1.00, 0.19, 0.19, 1.00)
		colors[clr.CloseButton]            = ImVec4(0.40, 0.39, 0.38, 0.16)
		colors[clr.CloseButtonHovered]     = ImVec4(0.40, 0.39, 0.38, 0.39)
		colors[clr.CloseButtonActive]      = ImVec4(0.40, 0.39, 0.38, 1.00)
		colors[clr.PlotLines]              = ImVec4(0.61, 0.61, 0.61, 1.00)
		colors[clr.PlotLinesHovered]       = ImVec4(1.00, 0.43, 0.35, 1.00)
		colors[clr.PlotHistogram]          = ImVec4(1.00, 0.21, 0.21, 1.00)
		colors[clr.PlotHistogramHovered]   = ImVec4(1.00, 0.18, 0.18, 1.00)
		colors[clr.TextSelectedBg]         = ImVec4(1.00, 0.32, 0.32, 1.00)
		colors[clr.ModalWindowDarkening]   = ImVec4(0.26, 0.26, 0.26, 0.60)
	end,
	function()
		imgui.SwitchContext()
		local style = imgui.GetStyle()
		local colors = style.Colors
		local clr = imgui.Col
		local ImVec4 = imgui.ImVec4
		style.WindowRounding = 10
		style.ChildWindowRounding = 10
		style.FrameRounding = 6.0
		style.ItemSpacing = imgui.ImVec2(3.0, 3.0)
		style.ItemInnerSpacing = imgui.ImVec2(3.0, 3.0)
		style.IndentSpacing = 21
		style.ScrollbarSize = 10.0
		style.ScrollbarRounding = 13
		style.GrabMinSize = 17.0
		style.GrabRounding = 16.0
		style.WindowTitleAlign = imgui.ImVec2(0.5, 0.5)
		style.ButtonTextAlign = imgui.ImVec2(0.5, 0.5)
		colors[clr.FrameBg]                = ImVec4(0.46, 0.11, 0.29, 1.00)
		colors[clr.FrameBgHovered]         = ImVec4(0.69, 0.16, 0.43, 1.00)
		colors[clr.FrameBgActive]          = ImVec4(0.58, 0.10, 0.35, 1.00)
		colors[clr.TitleBg]                = ImVec4(0.00, 0.00, 0.00, 1.00)
		colors[clr.TitleBgActive]          = ImVec4(0.61, 0.16, 0.39, 1.00)
		colors[clr.TitleBgCollapsed]       = ImVec4(0.00, 0.00, 0.00, 0.51)
		colors[clr.CheckMark]              = ImVec4(0.94, 0.30, 0.63, 1.00)
		colors[clr.SliderGrab]             = ImVec4(0.85, 0.11, 0.49, 1.00)
		colors[clr.SliderGrabActive]       = ImVec4(0.89, 0.24, 0.58, 1.00)
		colors[clr.Button]                 = ImVec4(0.46, 0.11, 0.29, 1.00)
		colors[clr.ButtonHovered]          = ImVec4(0.69, 0.17, 0.43, 1.00)
		colors[clr.ButtonActive]           = ImVec4(0.59, 0.10, 0.35, 1.00)
		colors[clr.Header]                 = ImVec4(0.46, 0.11, 0.29, 1.00)
		colors[clr.HeaderHovered]          = ImVec4(0.69, 0.16, 0.43, 1.00)
		colors[clr.HeaderActive]           = ImVec4(0.58, 0.10, 0.35, 1.00)
		colors[clr.Separator]              = ImVec4(0.69, 0.16, 0.43, 1.00)
		colors[clr.SeparatorHovered]       = ImVec4(0.58, 0.10, 0.35, 1.00)
		colors[clr.SeparatorActive]        = ImVec4(0.58, 0.10, 0.35, 1.00)
		colors[clr.ResizeGrip]             = ImVec4(0.46, 0.11, 0.29, 0.70)
		colors[clr.ResizeGripHovered]      = ImVec4(0.69, 0.16, 0.43, 0.67)
		colors[clr.ResizeGripActive]       = ImVec4(0.70, 0.13, 0.42, 1.00)
		colors[clr.TextSelectedBg]         = ImVec4(1.00, 0.78, 0.90, 0.35)
		colors[clr.Text]                   = ImVec4(1.00, 1.00, 1.00, 1.00)
		colors[clr.TextDisabled]           = ImVec4(0.60, 0.19, 0.40, 1.00)
		colors[clr.WindowBg]               = ImVec4(0.06, 0.06, 0.06, 0.94)
		colors[clr.ChildWindowBg]          = ImVec4(1.00, 1.00, 1.00, 0.00)
		colors[clr.PopupBg]                = ImVec4(0.08, 0.08, 0.08, 0.94)
		colors[clr.ComboBg]                = ImVec4(0.08, 0.08, 0.08, 0.94)
		colors[clr.Border]                 = ImVec4(0.49, 0.14, 0.31, 1.00)
		colors[clr.BorderShadow]           = ImVec4(0.49, 0.14, 0.31, 0.00)
		colors[clr.MenuBarBg]              = ImVec4(0.15, 0.15, 0.15, 1.00)
		colors[clr.ScrollbarBg]            = ImVec4(0.02, 0.02, 0.02, 0.53)
		colors[clr.ScrollbarGrab]          = ImVec4(0.31, 0.31, 0.31, 1.00)
		colors[clr.ScrollbarGrabHovered]   = ImVec4(0.41, 0.41, 0.41, 1.00)
		colors[clr.ScrollbarGrabActive]    = ImVec4(0.51, 0.51, 0.51, 1.00)
		colors[clr.CloseButton]            = ImVec4(0.20, 0.20, 0.20, 0.50)
		colors[clr.CloseButtonHovered]     = ImVec4(0.98, 0.39, 0.36, 1.00)
		colors[clr.CloseButtonActive]      = ImVec4(0.98, 0.39, 0.36, 1.00)
		colors[clr.ModalWindowDarkening]   = ImVec4(0.80, 0.80, 0.80, 0.35)
	end,
	function()
		imgui.SwitchContext()
		local style = imgui.GetStyle()
		local colors = style.Colors
		local clr = imgui.Col
		local ImVec4 = imgui.ImVec4
		style.WindowRounding = 10
		style.ChildWindowRounding = 10
		style.FrameRounding = 6.0
		style.ItemSpacing = imgui.ImVec2(3.0, 3.0)
		style.ItemInnerSpacing = imgui.ImVec2(3.0, 3.0)
		style.IndentSpacing = 21
		style.ScrollbarSize = 10.0
		style.ScrollbarRounding = 13
		style.GrabMinSize = 17.0
		style.GrabRounding = 16.0
		style.WindowTitleAlign = imgui.ImVec2(0.5, 0.5)
		style.ButtonTextAlign = imgui.ImVec2(0.5, 0.5)
		colors[clr.WindowBg]              = ImVec4(0.14, 0.12, 0.16, 1.00)
		colors[clr.ChildWindowBg]         = ImVec4(0.30, 0.20, 0.39, 0.00)
		colors[clr.PopupBg]               = ImVec4(0.05, 0.05, 0.10, 0.90)
		colors[clr.Border]                = ImVec4(0.89, 0.85, 0.92, 0.30)
		colors[clr.BorderShadow]          = ImVec4(0.00, 0.00, 0.00, 0.00)
		colors[clr.FrameBg]               = ImVec4(0.30, 0.20, 0.39, 1.00)
		colors[clr.FrameBgHovered]        = ImVec4(0.41, 0.19, 0.63, 0.68)
		colors[clr.FrameBgActive]         = ImVec4(0.41, 0.19, 0.63, 1.00)
		colors[clr.TitleBg]               = ImVec4(0.41, 0.19, 0.63, 0.45)
		colors[clr.TitleBgCollapsed]      = ImVec4(0.41, 0.19, 0.63, 0.35)
		colors[clr.TitleBgActive]         = ImVec4(0.41, 0.19, 0.63, 0.78)
		colors[clr.MenuBarBg]             = ImVec4(0.30, 0.20, 0.39, 0.57)
		colors[clr.ScrollbarBg]           = ImVec4(0.30, 0.20, 0.39, 1.00)
		colors[clr.ScrollbarGrab]         = ImVec4(0.41, 0.19, 0.63, 0.31)
		colors[clr.ScrollbarGrabHovered]  = ImVec4(0.41, 0.19, 0.63, 0.78)
		colors[clr.ScrollbarGrabActive]   = ImVec4(0.41, 0.19, 0.63, 1.00)
		colors[clr.ComboBg]               = ImVec4(0.30, 0.20, 0.39, 1.00)
		colors[clr.CheckMark]             = ImVec4(0.56, 0.61, 1.00, 1.00)
		colors[clr.SliderGrab]            = ImVec4(0.41, 0.19, 0.63, 0.24)
		colors[clr.SliderGrabActive]      = ImVec4(0.41, 0.19, 0.63, 1.00)
		colors[clr.Button]                = ImVec4(0.41, 0.19, 0.63, 0.44)
		colors[clr.ButtonHovered]         = ImVec4(0.41, 0.19, 0.63, 0.86)
		colors[clr.ButtonActive]          = ImVec4(0.64, 0.33, 0.94, 1.00)
		colors[clr.Header]                = ImVec4(0.41, 0.19, 0.63, 0.76)
		colors[clr.HeaderHovered]         = ImVec4(0.41, 0.19, 0.63, 0.86)
		colors[clr.HeaderActive]          = ImVec4(0.41, 0.19, 0.63, 1.00)
		colors[clr.ResizeGrip]            = ImVec4(0.41, 0.19, 0.63, 0.20)
		colors[clr.ResizeGripHovered]     = ImVec4(0.41, 0.19, 0.63, 0.78)
		colors[clr.ResizeGripActive]      = ImVec4(0.41, 0.19, 0.63, 1.00)
		colors[clr.CloseButton]           = ImVec4(1.00, 1.00, 1.00, 0.75)
		colors[clr.CloseButtonHovered]    = ImVec4(0.88, 0.74, 1.00, 0.59)
		colors[clr.CloseButtonActive]     = ImVec4(0.88, 0.85, 0.92, 1.00)
		colors[clr.PlotLines]             = ImVec4(0.89, 0.85, 0.92, 0.63)
		colors[clr.PlotLinesHovered]      = ImVec4(0.41, 0.19, 0.63, 1.00)
		colors[clr.PlotHistogram]         = ImVec4(0.89, 0.85, 0.92, 0.63)
		colors[clr.PlotHistogramHovered]  = ImVec4(0.41, 0.19, 0.63, 1.00)
		colors[clr.TextSelectedBg]        = ImVec4(0.41, 0.19, 0.63, 0.43)
		colors[clr.TextDisabled]          = ImVec4(0.41, 0.19, 0.63, 1.00)
		colors[clr.ModalWindowDarkening]  = ImVec4(0.20, 0.20, 0.20, 0.35)
	end,
	function()
		imgui.SwitchContext()
		local style = imgui.GetStyle()
		local colors = style.Colors
		local clr = imgui.Col
		local ImVec4 = imgui.ImVec4
		style.WindowRounding = 10
		style.ChildWindowRounding = 10
		style.FrameRounding = 6.0
		style.ItemSpacing = imgui.ImVec2(3.0, 3.0)
		style.ItemInnerSpacing = imgui.ImVec2(3.0, 3.0)
		style.IndentSpacing = 21
		style.ScrollbarSize = 10.0
		style.ScrollbarRounding = 13
		style.GrabMinSize = 17.0
		style.GrabRounding = 16.0
		style.WindowTitleAlign = imgui.ImVec2(0.5, 0.5)
		style.ButtonTextAlign = imgui.ImVec2(0.5, 0.5)
		colors[clr.Text]                  = ImVec4(0.86, 0.93, 0.89, 0.78)
		colors[clr.TextDisabled]          = ImVec4(0.71, 0.22, 0.27, 1.00)
		colors[clr.WindowBg]              = ImVec4(0.13, 0.14, 0.17, 1.00)
		colors[clr.ChildWindowBg]         = ImVec4(0.20, 0.22, 0.27, 0.58)
		colors[clr.PopupBg]               = ImVec4(0.20, 0.22, 0.27, 0.90)
		colors[clr.Border]                = ImVec4(0.31, 0.31, 1.00, 0.00)
		colors[clr.BorderShadow]          = ImVec4(0.00, 0.00, 0.00, 0.00)
		colors[clr.FrameBg]               = ImVec4(0.20, 0.22, 0.27, 1.00)
		colors[clr.FrameBgHovered]        = ImVec4(0.46, 0.20, 0.30, 0.78)
		colors[clr.FrameBgActive]         = ImVec4(0.46, 0.20, 0.30, 1.00)
		colors[clr.TitleBg]               = ImVec4(0.23, 0.20, 0.27, 1.00)
		colors[clr.TitleBgActive]         = ImVec4(0.50, 0.08, 0.26, 1.00)
		colors[clr.TitleBgCollapsed]      = ImVec4(0.20, 0.20, 0.27, 0.75)
		colors[clr.MenuBarBg]             = ImVec4(0.20, 0.22, 0.27, 0.47)
		colors[clr.ScrollbarBg]           = ImVec4(0.20, 0.22, 0.27, 1.00)
		colors[clr.ScrollbarGrab]         = ImVec4(0.09, 0.15, 0.10, 1.00)
		colors[clr.ScrollbarGrabHovered]  = ImVec4(0.46, 0.20, 0.30, 0.78)
		colors[clr.ScrollbarGrabActive]   = ImVec4(0.46, 0.20, 0.30, 1.00)
		colors[clr.CheckMark]             = ImVec4(0.71, 0.22, 0.27, 1.00)
		colors[clr.SliderGrab]            = ImVec4(0.47, 0.77, 0.83, 0.14)
		colors[clr.SliderGrabActive]      = ImVec4(0.71, 0.22, 0.27, 1.00)
		colors[clr.Button]                = ImVec4(0.47, 0.77, 0.83, 0.14)
		colors[clr.ButtonHovered]         = ImVec4(0.46, 0.20, 0.30, 0.86)
		colors[clr.ButtonActive]          = ImVec4(0.46, 0.20, 0.30, 1.00)
		colors[clr.Header]                = ImVec4(0.46, 0.20, 0.30, 0.76)
		colors[clr.HeaderHovered]         = ImVec4(0.46, 0.20, 0.30, 0.86)
		colors[clr.HeaderActive]          = ImVec4(0.50, 0.08, 0.26, 1.00)
		colors[clr.ResizeGrip]            = ImVec4(0.47, 0.77, 0.83, 0.04)
		colors[clr.ResizeGripHovered]     = ImVec4(0.46, 0.20, 0.30, 0.78)
		colors[clr.ResizeGripActive]      = ImVec4(0.46, 0.20, 0.30, 1.00)
		colors[clr.PlotLines]             = ImVec4(0.86, 0.93, 0.89, 0.63)
		colors[clr.PlotLinesHovered]      = ImVec4(0.46, 0.20, 0.30, 1.00)
		colors[clr.PlotHistogram]         = ImVec4(0.86, 0.93, 0.89, 0.63)
		colors[clr.PlotHistogramHovered]  = ImVec4(0.46, 0.20, 0.30, 1.00)
		colors[clr.TextSelectedBg]        = ImVec4(0.46, 0.20, 0.30, 0.43)
		colors[clr.ModalWindowDarkening]  = ImVec4(0.20, 0.22, 0.27, 0.73)
		colors[clr.CloseButton]           = ImVec4(0.20, 0.22, 0.27, 1.00)
		colors[clr.CloseButtonHovered]    = ImVec4(0.46, 0.20, 0.30, 0.78)
		colors[clr.CloseButtonActive]     = ImVec4(0.46, 0.20, 0.30, 1.00)
	end,
	function()
		imgui.SwitchContext()
		local style = imgui.GetStyle()
		local colors = style.Colors
		local clr = imgui.Col
		local ImVec4 = imgui.ImVec4
		style.WindowRounding = 10
		style.ChildWindowRounding = 10
		style.FrameRounding = 6.0
		style.ItemSpacing = imgui.ImVec2(3.0, 3.0)
		style.ItemInnerSpacing = imgui.ImVec2(3.0, 3.0)
		style.IndentSpacing = 21
		style.ScrollbarSize = 10.0
		style.ScrollbarRounding = 13
		style.GrabMinSize = 17.0
		style.GrabRounding = 16.0
		style.WindowTitleAlign = imgui.ImVec2(0.5, 0.5)
		style.ButtonTextAlign = imgui.ImVec2(0.5, 0.5)
		colors[clr.Text]                 = ImVec4(0.92, 0.92, 0.92, 1.00)
		colors[clr.TextDisabled]         = ImVec4(0.78, 0.55, 0.21, 1.00)
		colors[clr.WindowBg]             = ImVec4(0.06, 0.06, 0.06, 1.00)
		colors[clr.ChildWindowBg]        = ImVec4(0.00, 0.00, 0.00, 0.00)
		colors[clr.PopupBg]              = ImVec4(0.08, 0.08, 0.08, 0.94)
		colors[clr.ComboBg]              = ImVec4(0.08, 0.08, 0.08, 0.94)
		colors[clr.Border]               = ImVec4(0.51, 0.36, 0.15, 1.00)
		colors[clr.BorderShadow]         = ImVec4(0.00, 0.00, 0.00, 0.00)
		colors[clr.FrameBg]              = ImVec4(0.11, 0.11, 0.11, 1.00)
		colors[clr.FrameBgHovered]       = ImVec4(0.51, 0.36, 0.15, 1.00)
		colors[clr.FrameBgActive]        = ImVec4(0.78, 0.55, 0.21, 1.00)
		colors[clr.TitleBg]              = ImVec4(0.51, 0.36, 0.15, 1.00)
		colors[clr.TitleBgActive]        = ImVec4(0.91, 0.64, 0.13, 1.00)
		colors[clr.TitleBgCollapsed]     = ImVec4(0.00, 0.00, 0.00, 0.51)
		colors[clr.MenuBarBg]            = ImVec4(0.11, 0.11, 0.11, 1.00)
		colors[clr.ScrollbarBg]          = ImVec4(0.06, 0.06, 0.06, 0.53)
		colors[clr.ScrollbarGrab]        = ImVec4(0.21, 0.21, 0.21, 1.00)
		colors[clr.ScrollbarGrabHovered] = ImVec4(0.47, 0.47, 0.47, 1.00)
		colors[clr.ScrollbarGrabActive]  = ImVec4(0.81, 0.83, 0.81, 1.00)
		colors[clr.CheckMark]            = ImVec4(0.78, 0.55, 0.21, 1.00)
		colors[clr.SliderGrab]           = ImVec4(0.91, 0.64, 0.13, 1.00)
		colors[clr.SliderGrabActive]     = ImVec4(0.91, 0.64, 0.13, 1.00)
		colors[clr.Button]               = ImVec4(0.51, 0.36, 0.15, 1.00)
		colors[clr.ButtonHovered]        = ImVec4(0.91, 0.64, 0.13, 1.00)
		colors[clr.ButtonActive]         = ImVec4(0.78, 0.55, 0.21, 1.00)
		colors[clr.Header]               = ImVec4(0.51, 0.36, 0.15, 1.00)
		colors[clr.HeaderHovered]        = ImVec4(0.91, 0.64, 0.13, 1.00)
		colors[clr.HeaderActive]         = ImVec4(0.93, 0.65, 0.14, 1.00)
		colors[clr.Separator]            = ImVec4(0.21, 0.21, 0.21, 1.00)
		colors[clr.SeparatorHovered]     = ImVec4(0.91, 0.64, 0.13, 1.00)
		colors[clr.SeparatorActive]      = ImVec4(0.78, 0.55, 0.21, 1.00)
		colors[clr.ResizeGrip]           = ImVec4(0.21, 0.21, 0.21, 1.00)
		colors[clr.ResizeGripHovered]    = ImVec4(0.91, 0.64, 0.13, 1.00)
		colors[clr.ResizeGripActive]     = ImVec4(0.78, 0.55, 0.21, 1.00)
		colors[clr.CloseButton]          = ImVec4(0.47, 0.47, 0.47, 1.00)
		colors[clr.CloseButtonHovered]   = ImVec4(0.98, 0.39, 0.36, 1.00)
		colors[clr.CloseButtonActive]    = ImVec4(0.98, 0.39, 0.36, 1.00)
		colors[clr.PlotLines]            = ImVec4(0.61, 0.61, 0.61, 1.00)
		colors[clr.PlotLinesHovered]     = ImVec4(1.00, 0.43, 0.35, 1.00)
		colors[clr.PlotHistogram]        = ImVec4(0.90, 0.70, 0.00, 1.00)
		colors[clr.PlotHistogramHovered] = ImVec4(1.00, 0.60, 0.00, 1.00)
		colors[clr.TextSelectedBg]       = ImVec4(0.26, 0.59, 0.98, 0.35)
		colors[clr.ModalWindowDarkening] = ImVec4(0.80, 0.80, 0.80, 0.35)
	end,
	function()
		imgui.SwitchContext()
		local style = imgui.GetStyle()
		local colors = style.Colors
		local clr = imgui.Col
		local ImVec4 = imgui.ImVec4
		style.WindowRounding = 10
		style.ChildWindowRounding = 10
		style.FrameRounding = 6.0
		style.ItemSpacing = imgui.ImVec2(3.0, 3.0)
		style.ItemInnerSpacing = imgui.ImVec2(3.0, 3.0)
		style.IndentSpacing = 21
		style.ScrollbarSize = 10.0
		style.ScrollbarRounding = 13
		style.GrabMinSize = 17.0
		style.GrabRounding = 16.0
		style.WindowTitleAlign = imgui.ImVec2(0.5, 0.5)
		style.ButtonTextAlign = imgui.ImVec2(0.5, 0.5)
		colors[clr.Text]                  = ImVec4(0.10, 0.10, 0.12, 1.00)
		colors[clr.TextDisabled]          = ImVec4(0.45, 0.45, 0.50, 1.00)
		colors[clr.WindowBg]              = ImVec4(0.96, 0.96, 0.97, 1.00)
		colors[clr.ChildWindowBg]         = ImVec4(1.00, 1.00, 1.00, 0.00)
		colors[clr.PopupBg]               = ImVec4(1.00, 1.00, 1.00, 0.98)
		colors[clr.ComboBg]               = ImVec4(0.98, 0.98, 0.99, 1.00)
		colors[clr.Border]                = ImVec4(0.45, 0.45, 0.50, 0.45)
		colors[clr.BorderShadow]          = ImVec4(0.00, 0.00, 0.00, 0.00)
		colors[clr.FrameBg]               = ImVec4(0.88, 0.89, 0.92, 1.00)
		colors[clr.FrameBgHovered]        = ImVec4(0.80, 0.84, 0.92, 1.00)
		colors[clr.FrameBgActive]         = ImVec4(0.72, 0.78, 0.90, 1.00)
		colors[clr.TitleBg]               = ImVec4(0.84, 0.85, 0.89, 1.00)
		colors[clr.TitleBgActive]         = ImVec4(0.72, 0.80, 0.94, 1.00)
		colors[clr.TitleBgCollapsed]      = ImVec4(0.84, 0.85, 0.89, 0.75)
		colors[clr.MenuBarBg]             = ImVec4(0.90, 0.91, 0.94, 1.00)
		colors[clr.ScrollbarBg]           = ImVec4(0.90, 0.91, 0.94, 1.00)
		colors[clr.ScrollbarGrab]         = ImVec4(0.68, 0.70, 0.76, 1.00)
		colors[clr.ScrollbarGrabHovered]  = ImVec4(0.55, 0.60, 0.70, 1.00)
		colors[clr.ScrollbarGrabActive]   = ImVec4(0.40, 0.50, 0.68, 1.00)
		colors[clr.CheckMark]             = ImVec4(0.15, 0.40, 0.85, 1.00)
		colors[clr.SliderGrab]            = ImVec4(0.35, 0.58, 0.95, 1.00)
		colors[clr.SliderGrabActive]      = ImVec4(0.20, 0.45, 0.88, 1.00)
		colors[clr.Button]                = ImVec4(0.82, 0.86, 0.94, 1.00)
		colors[clr.ButtonHovered]         = ImVec4(0.70, 0.78, 0.94, 1.00)
		colors[clr.ButtonActive]          = ImVec4(0.45, 0.68, 1.00, 1.00)
		colors[clr.Header]                = ImVec4(0.76, 0.82, 0.94, 1.00)
		colors[clr.HeaderHovered]         = ImVec4(0.68, 0.76, 0.94, 1.00)
		colors[clr.HeaderActive]          = ImVec4(0.55, 0.68, 0.95, 1.00)
		colors[clr.Separator]             = ImVec4(0.45, 0.45, 0.50, 0.40)
		colors[clr.SeparatorHovered]      = ImVec4(0.30, 0.50, 0.90, 0.70)
		colors[clr.SeparatorActive]       = ImVec4(0.20, 0.45, 0.88, 1.00)
		colors[clr.ResizeGrip]            = ImVec4(0.68, 0.70, 0.76, 0.60)
		colors[clr.ResizeGripHovered]     = ImVec4(0.45, 0.60, 0.90, 0.80)
		colors[clr.ResizeGripActive]      = ImVec4(0.20, 0.45, 0.88, 1.00)
		colors[clr.CloseButton]           = ImVec4(0.55, 0.55, 0.60, 1.00)
		colors[clr.CloseButtonHovered]    = ImVec4(0.90, 0.30, 0.30, 1.00)
		colors[clr.CloseButtonActive]     = ImVec4(0.80, 0.20, 0.20, 1.00)
		colors[clr.PlotLines]             = ImVec4(0.35, 0.35, 0.40, 1.00)
		colors[clr.PlotLinesHovered]      = ImVec4(0.90, 0.40, 0.20, 1.00)
		colors[clr.PlotHistogram]         = ImVec4(0.30, 0.55, 0.90, 1.00)
		colors[clr.PlotHistogramHovered]  = ImVec4(0.90, 0.50, 0.10, 1.00)
		colors[clr.TextSelectedBg]        = ImVec4(0.26, 0.59, 0.98, 0.35)
		colors[clr.ModalWindowDarkening]  = ImVec4(0.80, 0.80, 0.80, 0.35)
	end,
}
applyTheme()