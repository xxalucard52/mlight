-- mlight: local dependencies in this script's Lua state.
do
    local dir = getWorkingDirectory() .. '\\mlight\\'
    package.path = package.path .. ';' .. dir .. 'lib\\?.lua;' .. dir .. '?.lua'
    package.cpath = package.cpath .. ';' .. dir .. 'lib\\?.dll'
end
script_name('Snow')
script_version('1.0')
script_description('Падающий снег в мире игры. Меню: /snow')
-- Движок снега основан на SnowFall by n3sh

local imgui  = require 'mimgui'
local ffi    = require 'ffi'
local inicfg = require 'inicfg'

local resX, resY = getScreenResolution()

local function num(v, d) return tonumber(v) or d end
local function clamp(v, a, b)
    if v < a then return a elseif v > b then return b else return v end
end
local function lerp(a, b, t) return a + (b - a) * t end
local function easeOutCubic(t) return 1 - (1 - t) ^ 3 end

local okEnc, enc = pcall(require, 'encoding')
if okEnc then enc.default = 'cp1251' end

local function cp(text)
    if okEnc then
        local ok, out = pcall(enc.UTF8.decode, enc.UTF8, text)
        if ok and out then return out end
    end
    return text
end

local function log(text) print(cp(text)) end
local function msg(text) sampAddChatMessage('[Snow] ' .. cp(text), -1) end

local INI_FILE = 'Snow.ini'
local DEFAULTS = {
    main = {
        enabled   = true,
        count     = 10000,
        size      = 5,
        alpha     = 90,
        speed     = 3,
        dir       = 1,
        slant     = 2,
        roof      = true,
        interiors = true,
        storm     = false,
        range     = 30,
    },
}

local LIM = {
    count   = { 5000, 30000, 5000 },
    size    = { 1, 10, 1 },
    alpha   = { 10, 100, 10 },
    speed   = { 1, 10, 1 },
    dir     = { 1, 3, 1 },
    slant   = { 1, 5, 1 },
    range   = { 15, 45, 1 },
}

local function snap(key, v)
    local lim = LIM[key]
    v = clamp(num(v, DEFAULTS.main[key]), lim[1], lim[2])
    v = math.floor(v / lim[3] + 0.5) * lim[3]
    return math.floor(v * 100 + 0.5) / 100
end

local okIni, loadedIni = pcall(inicfg.load, DEFAULTS, INI_FILE)
local ini = (okIni and type(loadedIni) == 'table') and loadedIni or DEFAULTS
if type(ini.main) ~= 'table' then ini.main = {} end
local cfg = {}
for k, v in pairs(DEFAULTS.main) do cfg[k] = v end
for k, v in pairs(ini.main) do cfg[k] = v end
ini.main.gusts = nil

cfg.enabled   = cfg.enabled ~= false
cfg.roof      = cfg.roof ~= false
cfg.interiors = cfg.interiors ~= false
cfg.storm     = cfg.storm == true
for key in pairs(LIM) do cfg[key] = snap(key, cfg[key]) end

local function saveCfg()
    if type(ini.main) ~= 'table' then return end
    for k in pairs(DEFAULTS.main) do ini.main[k] = cfg[k] end
    pcall(inicfg.save, ini, INI_FILE)
end

for _, decl in ipairs({
    'int VirtualProtect(void* lpAddress, unsigned long dwSize, unsigned long flNewProtect, unsigned long* lpflOldProtect);',
    'void* VirtualAlloc(void* lpAddress, unsigned long dwSize, unsigned long flAllocationType, unsigned long flProtect);',
    'int QueryPerformanceCounter(int64_t* lpPerformanceCount);',
    'int QueryPerformanceFrequency(int64_t* lpFrequency);',
}) do pcall(ffi.cdef, decl) end

local ADDR = {
    hookSite   = 0x53E218,
    camera     = 0xC1703C,
    area       = 0xA4ACE8,
    underwater = 0xC8132C,
    clock      = 0xB70152,
}

local fn = {
    rasterCreate  = ffi.cast('uint8_t* (__cdecl*)(int, int, int, int)', 0x7FB230),
    rasterLock    = ffi.cast('uint8_t* (__cdecl*)(void*, int, int)', 0x7FB2D0),
    rasterUnlock  = ffi.cast('void* (__cdecl*)(void*)', 0x7FAEC0),
    rasterDestroy = ffi.cast('int (__cdecl*)(void*)', 0x7FB020),

    vertLine      = ffi.cast('bool (__cdecl*)(float*, float, float*, void**, bool, bool, bool, bool, bool, bool, void*)', 0x5674E0),

    waterLevel    = ffi.cast('bool (__cdecl*)(float, float, float, float*, float*, float*)', 0x6E8580),
}

local STUB = {
    code = '53e8000000005b81c3fa010000ff13837b04000f84e70000005657558b2d247bc90085ed0f84d3000000a13c70c10085c074228b'
        .. '400485c0741b8b8880000000894b188b8884000000894b1c8b8888000000894b20ff43248b430885c00f849a0000004889430883'
        .. '7b0c000f848c0000008db3000100008b7b1085ff741d8d460850ff36ff552483c408ff7604ff36ff552083c40883c60c4febdf8d'
        .. '73408b7b0c85ff74366a016a00ff7604ff36b850f47e00ffd083c41085c07419ff7608ff73146a03b850f57e00ffd083c40cb820'
        .. 'f57e00ffd083c60c4febc68b7b108d347f8db4b30001000085ff741183ee0cff7608ff36ff552083c4084febeb5d5f5e5bc3',
    data = 0x200,
    orig = 0, enable = 1, ttl = 2, nbatch = 3, nstates = 4, index = 5, cam = 6, frames = 9,
    batches = 16,
    states  = 64,
}

local MAXN, MAXVIS, BATCH, GRID = 30000, 12288, 1024, 64
local UNKNOWN = 0x7FFFFFFF

local B = {

    bx = ffi.new('float[?]', MAXN), by = ffi.new('float[?]', MAXN), bz = ffi.new('float[?]', MAXN),
    kw = ffi.new('float[?]', MAXN), kf = ffi.new('float[?]', MAXN),
    sz = ffi.new('float[?]', MAXN), al = ffi.new('float[?]', MAXN), am = ffi.new('float[?]', MAXN),
    ph1 = ffi.new('float[?]', MAXN), ph2 = ffi.new('float[?]', MAXN),
    fq1 = ffi.new('float[?]', MAXN), fq2 = ffi.new('float[?]', MAXN),

    wy = ffi.new('float[?]', MAXN), wp = ffi.new('float[?]', MAXN), wr = ffi.new('float[?]', MAXN),
    py = ffi.new('float[?]', MAXN), pp = ffi.new('float[?]', MAXN), pr = ffi.new('float[?]', MAXN),

    vx = ffi.new('float[?]', MAXVIS), vy = ffi.new('float[?]', MAXVIS), vz = ffi.new('float[?]', MAXVIS),
    vi = ffi.new('int32_t[?]', MAXVIS),

    vf    = ffi.new('float[?]', MAXVIS * 36),
    index = ffi.new('uint16_t[?]', BATCH * 6),

    keyX  = ffi.new('int32_t[?]', GRID * GRID), keyY = ffi.new('int32_t[?]', GRID * GRID),
    topZ  = ffi.new('float[?]', GRID * GRID),   due  = ffi.new('double[?]', GRID * GRID),
    qa    = ffi.new('int32_t[?]', 640),         qb   = ffi.new('int32_t[?]', 16),
    org = ffi.new('float[3]'), col = ffi.new('float[16]'), ent = ffi.new('void*[1]'),
    wl  = ffi.new('float[3]'),
    qpc = ffi.new('int64_t[1]'),
}
B.vu  = ffi.cast('uint32_t*', B.vf)
B.wl1 = B.wl + 1
B.wl2 = B.wl + 2

local S = {
    vis = 0, t = 0, last = nil,
    ox = 0, oy = 0, oz = 0,
    px = nil, py = 0, pz = 0, cvx = 0, cvy = 0, cvz = 0,
    frames = 0, tcx = nil, tcy = 0, tcz = 0, fpx = nil, fpy = 0, fpz = 0,
    L = nil, wcx = 0, wcy = 0, camz = 0,
    cs = 1.0, cursor = 0, boost = 0, ix0 = nil, iy0 = 0, w = 0,
    failed = false,
    wdx = 1, wdy = 0,
    raster = nil, ownRaster = false, flakeScale = 1.0, vfAddr = 0, freq = 1,
}
local HOOK = { d = nil, f = nil, base = 0, saved = nil }
local P = {}

local function addrOf(ptr)
    return tonumber(ffi.cast('uintptr_t', ptr)) % 0x100000000
end

local function seedFlakes()
    math.randomseed(os.time())
    local r = math.random
    for i = 0, MAXN - 1 do
        B.bx[i], B.by[i], B.bz[i] = r(), r(), r()
        local u = r()
        B.sz[i]  = 0.6 + 0.9 * u * u
        B.kf[i]  = 0.75 + 0.5 * u
        B.kw[i]  = 0.8 + 0.4 * r()
        B.al[i]  = 0.55 + 0.45 * r()
        B.am[i]  = 0.25 + 0.75 * r()
        B.ph1[i], B.ph2[i] = r(), r()
        B.fq1[i] = 0.15 + 0.45 * r()
        B.fq2[i] = 0.15 + 0.45 * r()
        B.wy[i] = (0.05 + 0.25 * r()) * (r() < 0.5 and -1 or 1)
        B.wp[i] = (0.05 + 0.25 * r()) * (r() < 0.5 and -1 or 1)
        B.wr[i] = (0.05 + 0.25 * r()) * (r() < 0.5 and -1 or 1)
        B.py[i], B.pp[i], B.pr[i] = r(), r(), r()
    end
    for q = 0, MAXVIS - 1 do
        local o = q * 36
        B.vf[o + 7],  B.vf[o + 8]  = 0, 0
        B.vf[o + 16], B.vf[o + 17] = 1, 0
        B.vf[o + 25], B.vf[o + 26] = 1, 1
        B.vf[o + 34], B.vf[o + 35] = 0, 1
    end
    for q = 0, BATCH - 1 do
        local o, v = q * 6, q * 4
        B.index[o], B.index[o + 1], B.index[o + 2] = v, v + 1, v + 2
        B.index[o + 3], B.index[o + 4], B.index[o + 5] = v, v + 2, v + 3
    end
    for i = 0, GRID * GRID - 1 do B.keyX[i] = UNKNOWN end
end

local game = {}

function game.now()
    ffi.C.QueryPerformanceCounter(B.qpc)
    return tonumber(B.qpc[0]) / S.freq
end

function game.readCamera(p)
    local cam = ffi.cast('uint32_t*', ADDR.camera)[0]
    if cam == 0 then return false end
    local frame = ffi.cast('uint32_t*', cam + 4)[0]
    if frame == 0 then return false end
    local m  = ffi.cast('float*', frame + 0x50)
    local vw = ffi.cast('float*', cam + 0x68)
    p.rx, p.ry, p.rz = m[0], m[1], m[2]
    p.ux, p.uy, p.uz = m[4], m[5], m[6]
    p.fx, p.fy, p.fz = m[8], m[9], m[10]
    p.camx, p.camy, p.camz = m[12], m[13], m[14]
    p.tanH, p.tanV = vw[0], vw[1]
    local fb = ffi.cast('uint32_t*', cam + 0x60)[0]
    p.screenH = fb ~= 0 and ffi.cast('int32_t*', fb + 0x10)[0] or resY
    return p.tanH > 0.01 and p.tanV > 0.01 and p.screenH > 0
end

function game.env()
    local clock = ffi.cast('uint8_t*', ADDR.clock)
    return ffi.cast('int32_t*', ADDR.area)[0],
           ffi.cast('float*', ADDR.underwater)[0],
           clock[1] + clock[0] / 60
end

function game.makeTexture()
    local SZ = 32
    local raster = fn.rasterCreate(SZ, SZ, 32, 0x0504)
    if raster == nil then return nil end
    if ffi.cast('int32_t*', raster + 0x14)[0] ~= 32 then
        fn.rasterDestroy(raster)
        return nil
    end
    local px = fn.rasterLock(raster, 0, 1)
    if px == nil then
        fn.rasterDestroy(raster)
        return nil
    end
    local stride = ffi.cast('int32_t*', raster + 0x18)[0]
    local mid = (SZ - 1) / 2
    for y = 0, SZ - 1 do
        local row = px + y * stride
        for x = 0, SZ - 1 do
            local d = math.sqrt((x - mid) ^ 2 + (y - mid) ^ 2) / (SZ / 2)
            local a = 1 - clamp((d - 0.18) / 0.76, 0, 1)
            a = a * a * (3 - 2 * a)
            row[x * 4], row[x * 4 + 1], row[x * 4 + 2] = 255, 255, 255
            row[x * 4 + 3] = math.floor(a * 255 + 0.5)
        end
    end
    fn.rasterUnlock(raster)
    return raster
end

local TXD_FILE = 'moonloader\\resource\\Snow\\snow.txd'
function game.loadFlake()
    if not doesFileExist(getGameDirectory() .. '\\' .. TXD_FILE) then return nil end
    local FindTxdSlot    = ffi.cast('int  (__cdecl*)(const char*)',      0x731850)
    local AddTxdSlot     = ffi.cast('int  (__cdecl*)(const char*)',      0x731C80)
    local LoadTxd        = ffi.cast('bool (__cdecl*)(int, const char*)', 0x7320B0)
    local AddRefTxd      = ffi.cast('void (__cdecl*)(int)',              0x731A00)
    local PushCurrentTxd = ffi.cast('void (__cdecl*)(void)',             0x7316A0)
    local PopCurrentTxd  = ffi.cast('void (__cdecl*)(void)',             0x7316B0)
    local SetCurrentTxd  = ffi.cast('void (__cdecl*)(int)',              0x7319C0)
    local RwTextureRead  = ffi.cast('void** (__cdecl*)(const char*, const char*)', 0x7F3AC0)

    local slot = FindTxdSlot('snowflk')
    if slot == -1 then
        slot = AddTxdSlot('snowflk')
        if not LoadTxd(slot, TXD_FILE) then return nil end
        AddRefTxd(slot)
    end
    PushCurrentTxd()
    SetCurrentTxd(slot)
    local tex = RwTextureRead('flake', nil)
    PopCurrentTxd()
    if tex == nil or tex[0] == nil then return nil end
    return ffi.cast('uint8_t*', tex[0])
end

function game.freeTexture(raster)
    fn.rasterDestroy(raster)
end

local STATES = {
    { 1,  0, 0 },
    { 3,  3, 1 },
    { 4,  3, 1 },
    { 9,  2, 2 },
    { 6,  1, 1 },
    { 8,  0, 1 },
    { 12, 1, 0 },
    { 10, 5, 5 },
    { 11, 6, 6 },
    { 14, 0, 0 },
    { 20, 1, 1 },
    { 30, 0, 2 },
}

local function rel32(target, from)
    return (target - from) % 0x100000000
end

function game.hook()
    local site = ffi.cast('uint8_t*', ADDR.hookSite)
    if site[0] ~= 0xE8 then return false end
    local orig = (ADDR.hookSite + 5 + ffi.cast('int32_t*', site + 1)[0]) % 0x100000000

    local page = ffi.C.VirtualAlloc(nil, 4096, 0x3000, 0x40)
    if page == nil then return false end
    local code = ffi.cast('uint8_t*', page)
    for i = 0, #STUB.code / 2 - 1 do
        code[i] = tonumber(STUB.code:sub(i * 2 + 1, i * 2 + 2), 16)
    end

    local d = ffi.cast('uint32_t*', code + STUB.data)
    d[STUB.orig]    = orig
    d[STUB.index]   = addrOf(B.index)
    d[STUB.nstates] = #STATES
    for i, st in ipairs(STATES) do
        local e = STUB.states + (i - 1) * 3
        d[e], d[e + 1], d[e + 2] = st[1], st[2], st[3]
    end

    local old = ffi.new('unsigned long[1]')
    if ffi.C.VirtualProtect(site, 5, 0x40, old) == 0 then return false end
    HOOK.saved = ffi.new('uint8_t[5]')
    ffi.copy(HOOK.saved, site, 5)
    HOOK.base = addrOf(page)
    ffi.cast('uint32_t*', site + 1)[0] = rel32(HOOK.base, ADDR.hookSite + 5)
    ffi.C.VirtualProtect(site, 5, old[0], old)

    HOOK.d, HOOK.f = d, ffi.cast('float*', d)
    return true
end

function game.unhook()
    if not HOOK.d then return end
    HOOK.d[STUB.enable] = 0
    local site = ffi.cast('uint8_t*', ADDR.hookSite)
    local cur = (ADDR.hookSite + 5 + ffi.cast('int32_t*', site + 1)[0]) % 0x100000000

    if site[0] == 0xE8 and cur == HOOK.base then
        local old = ffi.new('unsigned long[1]')
        if ffi.C.VirtualProtect(site, 5, 0x40, old) ~= 0 then
            ffi.copy(site, HOOK.saved, 5)
            ffi.C.VirtualProtect(site, 5, old[0], old)
        end
    end
    HOOK.d, HOOK.f = nil, nil
end

function game.setActive(on)
    HOOK.d[STUB.enable] = on and 1 or 0
end

function game.present(quads)
    local d = HOOK.d
    local n, done = 0, 0
    while done < quads do
        local c = math.min(BATCH, quads - done)
        local e = STUB.batches + n * 3
        d[e], d[e + 1], d[e + 2] = (S.vfAddr + done * 144) % 0x100000000, c * 4, c * 6
        n, done = n + 1, done + c
    end
    d[STUB.nbatch] = n
    d[STUB.ttl] = 2
end

function game.rendered()
    return HOOK.d[STUB.frames], HOOK.f[STUB.cam], HOOK.f[STUB.cam + 1], HOOK.f[STUB.cam + 2]
end

function game.probe(x, y, zTop, zBot)
    local o = B.org
    o[0], o[1], o[2] = x, y, zTop
    local top = -1e9
    if fn.vertLine(o, zBot, B.col, B.ent, true, false, false, true, false, false, nil) then
        top = B.col[2]
    end
    if fn.waterLevel(x, y, zTop, B.wl, B.wl1, B.wl2) and B.wl[0] > top then top = B.wl[0] end
    return top
end

local floor, min, max, abs, sqrt, band = math.floor, math.min, math.max, math.abs, math.sqrt, bit.band

local function cullFlakes(p)
    local bx, by, bz, kw, kf = B.bx, B.by, B.bz, B.kw, B.kf
    local vx, vy, vz, vi = B.vx, B.vy, B.vz, B.vi
    local L, inv = p.L, 1 / p.L
    local ox, oy, oz = p.ox, p.oy, p.oz
    local cx, cy, cz = p.cx, p.cy, p.cz
    local sx, sy, sz = p.sx, p.sy, p.sz
    local fx, fy, fz = p.fx, p.fy, p.fz
    local rx, ry, rz = p.rx, p.ry, p.rz
    local ux, uy, uz = p.ux, p.uy, p.uz
    local th, tv, far, pad = p.cullH, p.cullV, p.R, p.pad
    local cap = MAXVIS - 1
    local k = 0
    for i = 0, p.n - 1 do
        local x = bx[i] * L + ox * kw[i] - cx
        local y = by[i] * L + oy * kw[i] - cy
        local z = bz[i] * L - oz * kf[i] - cz
        x = x - L * floor(x * inv + 0.5) + sx
        y = y - L * floor(y * inv + 0.5) + sy
        z = z - L * floor(z * inv + 0.5) + sz
        local d = x * fx + y * fy + z * fz
        local m = min(d - 0.35, far - d,
                      d * th + pad - abs(x * rx + y * ry + z * rz),
                      d * tv + pad - abs(x * ux + y * uy + z * uz))
        vx[k], vy[k], vz[k], vi[k] = x, y, z, i
        k = min(k + min(max(m, 0) * 1e300, 1), cap)
    end
    return k
end

local function buildQuads(p, count)
    local vx, vy, vz, vi = B.vx, B.vy, B.vz, B.vi
    local kw, kf, szA, alA, am = B.kw, B.kf, B.sz, B.al, B.am
    local ph1, ph2, fq1, fq2 = B.ph1, B.ph2, B.fq1, B.fq2
    local wyA, wpA, wrA, pyA, ppA, prA = B.wy, B.wp, B.wr, B.py, B.pp, B.pr
    local vf, vu, topZ = B.vf, B.vu, B.topZ
    local camx, camy, camz = p.camx, p.camy, p.camz
    local fx, fy, fz = p.fx, p.fy, p.fz
    local rx, ry, rz = p.rx, p.ry, p.rz
    local ux, uy, uz = p.ux, p.uy, p.uz
    local t, swayA, R, invFar = p.t, p.swayA, p.R, p.invFar
    local half0, focal, invMinPx, maxLen = p.half, p.focal, 1 / p.minPx, p.maxLen
    local alpha0, rgb, noRoof, invCS = p.alpha, p.rgb, p.roof and 0 or 1, p.invCS
    local wvx, wvy, fallv = p.wvx, p.wvy, p.fallv
    local cvx, cvy, cvz = p.cvx, p.cvy, p.cvz
    local cap = MAXVIS - 1
    local q = 0
    for j = 0, count - 1 do
        local i = vi[j]

        local p1 = t * fq1[i] + ph1[i]
        local p2 = t * fq2[i] + ph2[i]
        local s1 = 4 * abs(p1 - floor(p1) - 0.5) - 1
        local s2 = 4 * abs(p2 - floor(p2) - 0.5) - 1
        local a = am[i] * swayA
        local x = vx[j] + s1 * (1.5 - 0.5 * s1 * s1) * a
        local y = vy[j] + s2 * (1.5 - 0.5 * s2 * s2) * a
        local z = vz[j] + s1 * s2 * a * 0.4
        local dist = sqrt(x * x + y * y + z * z)
        local depth = x * fx + y * fy + z * fz
        local d = max(depth, 0.3)
        local wx, wy, wz = camx + x, camy + y, camz + z

        local s = band(floor(wy * invCS), 63) * 64 + band(floor(wx * invCS), 63)
        local al = alpha0 * alA[i]
                 * max(min((R - dist) * invFar, dist - 0.5, 1), 0)
                 * min(max((depth - 0.3) * 1e6, 0), 1)
                 * min(max((wz - topZ[s]) * 1e6, noRoof), 1)

        local half = half0 * szA[i]
        local sp = min(half * focal / d * invMinPx, 1)
        al = al * sp * sp
        half = half / sp

        local mx = wvx * kw[i] - cvx
        local my = wvy * kw[i] - cvy
        local mz = -fallv * kf[i] - cvz
        local mf = (mx * fx + my * fy + mz * fz) / d
        local sr = mx * rx + my * ry + mz * rz - (x * rx + y * ry + z * rz) * mf + 1e-6
        local su = mx * ux + my * uy + mz * uz - (x * ux + y * uy + z * uz) * mf
        local len = sqrt(sr * sr + su * su + 1e-18)
        local ar, au = sr / len, su / len
        local ext = half + min(len, maxLen) * 0.5
        local ab = min(floor(al * sqrt(half / ext) * 255 + 0.5), 255)
        local col = ab * 16777216 + rgb

        local sax, say, saz = (rx * ar + ux * au) * ext, (ry * ar + uy * au) * ext, (rz * ar + uz * au) * ext
        local sex, sey, sez = (ux * ar - rx * au) * half, (uy * ar - ry * au) * half, (uz * ar - rz * au) * half

        local g1 = t * wyA[i] + pyA[i]
        local g2 = g1 + 0.75
        local g3 = t * wpA[i] + ppA[i]
        local g4 = g3 + 0.75
        local g5 = t * wrA[i] + prA[i]
        local g6 = g5 + 0.75
        local cy_ = 4 * abs(g1 - floor(g1) - 0.5) - 1
        local sy_ = 4 * abs(g2 - floor(g2) - 0.5) - 1
        local cp_ = 4 * abs(g3 - floor(g3) - 0.5) - 1
        local sp_ = 4 * abs(g4 - floor(g4) - 0.5) - 1
        local cr_ = 4 * abs(g5 - floor(g5) - 0.5) - 1
        local sr_ = 4 * abs(g6 - floor(g6) - 0.5) - 1
        cy_ = cy_ * (1.5 - 0.5 * cy_ * cy_); sy_ = sy_ * (1.5 - 0.5 * sy_ * sy_)
        cp_ = cp_ * (1.5 - 0.5 * cp_ * cp_); sp_ = sp_ * (1.5 - 0.5 * sp_ * sp_)
        cr_ = cr_ * (1.5 - 0.5 * cr_ * cr_); sr_ = sr_ * (1.5 - 0.5 * sr_ * sr_)

        local tax = (cy_ * cr_ - sy_ * sp_ * sr_) * half
        local tay = (sy_ * cr_ + cy_ * sp_ * sr_) * half
        local taz = -cp_ * sr_ * half
        local tex_ = -sy_ * cp_ * half
        local tey = cy_ * cp_ * half
        local tez = sp_ * half

        local k = min(len / (half + half), 1)
        local ax, ay, az = tax + (sax - tax) * k, tay + (say - tay) * k, taz + (saz - taz) * k
        local ex, ey, ez = tex_ + (sex - tex_) * k, tey + (sey - tey) * k, tez + (sez - tez) * k
        local o = q * 36
        vf[o],      vf[o + 1],  vf[o + 2]  = wx - ax - ex, wy - ay - ey, wz - az - ez
        vf[o + 9],  vf[o + 10], vf[o + 11] = wx + ax - ex, wy + ay - ey, wz + az - ez
        vf[o + 18], vf[o + 19], vf[o + 20] = wx + ax + ex, wy + ay + ey, wz + az + ez
        vf[o + 27], vf[o + 28], vf[o + 29] = wx - ax + ex, wy - ay + ey, wz - az + ez
        vu[o + 6], vu[o + 15], vu[o + 24], vu[o + 33] = col, col, col, col
        q = min(q + min(ab, 1), cap)
    end
    return q
end

local NIGHT = 0.6

local FALL  = { 0.5, 0.8, 1.1, 1.5, 2.0, 2.7, 3.6, 4.8, 6.3, 8.0 }

local SLANT = { 0.35, 0.7, 1.1, 1.7, 2.7 }
local DRIFT = 0.25

local function tint(hour)
    local day
    if hour < 5 then day = 0
    elseif hour < 7 then day = (hour - 5) / 2
    elseif hour < 20 then day = 1
    elseif hour < 22 then day = 1 - (hour - 20) / 2
    else day = 0 end
    local n = NIGHT
    return floor(lerp(0.80 * n, 1, day) * 255 + 0.5) * 65536
         + floor(lerp(0.86 * n, 1, day) * 255 + 0.5) * 256
         + floor(lerp(n, 1, day) * 255 + 0.5)
end

local function scanCells(ix0, iy0, w, first, count, tnow, capA)
    local keyX, keyY, topZ, due, qa, qb = B.keyX, B.keyY, B.topZ, B.due, B.qa, B.qb
    local total, invW, invT = w * w, 1 / w, 1 / (w * w)
    local nA, nB = 0, 0
    for i = first, first + count - 1 do
        local c = i - total * floor((i + 0.5) * invT)
        local row = floor((c + 0.5) * invW)
        local ix, iy = ix0 + c - row * w, iy0 + row
        local s = band(iy, 63) * 64 + band(ix, 63)
        local miss = min(abs(keyX[s] - ix) + abs(keyY[s] - iy), 1)
        local tz, du = topZ[s], due[s]
        tz = tz + miss * (1e9 - tz)
        du = du + miss * (-1e9 - du)
        keyX[s], keyY[s], topZ[s], due[s] = ix, iy, tz, du
        local late = tnow - du
        local urgent = min(max(late - 1e6, 0) * 1e300, 1)
        qa[nA], qb[nB] = c, c
        nA = min(nA + urgent, capA)
        nB = min(nB + min(max(late, 0) * 1e300, 1) - urgent, 12)
    end
    return nA, nB
end

local function probeCell(c, ix0, iy0, w, cs, zTop, zBot, tnow)
    local row = floor((c + 0.5) / w)
    local ix, iy = ix0 + c - row * w, iy0 + row
    local s = band(iy, 63) * 64 + band(ix, 63)
    B.topZ[s] = game.probe((ix + 0.5) * cs, (iy + 0.5) * cs, zTop, zBot)
    B.due[s] = tnow + 3.0
end

local function sampleRoofs()
    local L = S.L
    local cs = math.max(1.0, L / 60)
    if cs ~= S.cs then
        S.cs, S.ix0 = cs, nil
        for i = 0, GRID * GRID - 1 do B.keyX[i] = UNKNOWN end
    end
    local inv = 1 / cs
    local w = floor(L * inv) + 3
    local ix0 = floor((S.wcx - L * 0.5) * inv) - 1
    local iy0 = floor((S.wcy - L * 0.5) * inv) - 1

    local total = w * w
    local first, count, capA = S.cursor, min(700, total), 64
    if ix0 ~= S.ix0 or iy0 ~= S.iy0 or w ~= S.w or S.boost > 0 then
        first, count = 0, total
        if S.boost > 0 then
            S.boost = S.boost - 1
            capA = 600
        end
    end
    S.ix0, S.iy0, S.w = ix0, iy0, w
    S.cursor = (first + count) % total

    local tnow = game.now()
    local nA, nB = scanCells(ix0, iy0, w, first, count, tnow, capA)

    if nA >= capA then S.boost = math.max(S.boost, 3) end

    local zTop, zBot = S.camz + 300, S.camz - L - 20
    for i = 0, nA - 1 do probeCell(B.qa[i], ix0, iy0, w, cs, zTop, zBot, tnow) end
    for i = 0, nB - 1 do probeCell(B.qb[i], ix0, iy0, w, cs, zTop, zBot, tnow) end
end

local function frame()
    local t0 = game.now()
    local dt = S.last and (t0 - S.last) or 0
    S.last = t0
    if dt < 0 or dt > 0.1 then dt = 0 end

    local p = P
    if not game.readCamera(p) then
        game.present(0)
        return
    end
    local area, underwater, hour = game.env()

    local want = (cfg.enabled and not (cfg.interiors and area ~= 0) and underwater <= 0) and 1 or 0
    if S.vis < want then S.vis = math.min(1, S.vis + dt / 1.2)
    elseif S.vis > want then S.vis = math.max(0, S.vis - dt / 0.6) end
    if S.vis <= 0 then
        game.present(0)
        return
    end

    S.t = S.t + dt
    local t = S.t
    local g = 0.5
    local gust = 1 + g * (0.55 * math.sin(t * 0.37) + 0.30 * math.sin(t * 0.83 + 1.3) + 0.15 * math.sin(t * 1.9 + 4.1))
    if gust < 0.15 then gust = 0.15 end
    local fall = FALL[cfg.speed]
    local tdx, tdy, wind
    if cfg.dir == 1 then
        local a = t * 0.05 + 1.3
        tdx, tdy, wind = math.cos(a), math.sin(a), DRIFT
    else

        local hx = p.fy * p.uz - p.fz * p.uy
        local hy = p.fz * p.ux - p.fx * p.uz
        local hl = sqrt(hx * hx + hy * hy) + 1e-6
        local side = cfg.dir == 2 and 1 or -1
        tdx, tdy, wind = hx / hl * side, hy / hl * side, fall * SLANT[cfg.slant]
    end

    local kd = min(dt * 2.5, 1)
    S.wdx, S.wdy = S.wdx + (tdx - S.wdx) * kd, S.wdy + (tdy - S.wdy) * kd
    local wl = sqrt(S.wdx * S.wdx + S.wdy * S.wdy) + 1e-6
    local wob = g * 0.3 * math.sin(t * 0.21 + 2.0)
    local ddx = S.wdx / wl * math.cos(wob) - S.wdy / wl * math.sin(wob)
    local ddy = S.wdx / wl * math.sin(wob) + S.wdy / wl * math.cos(wob)
    wind = wind * gust
    local wvx, wvy = ddx * wind, ddy * wind
    S.ox = S.ox + wvx * dt
    S.oy = S.oy + wvy * dt
    S.oz = S.oz + fall * dt

    local qx, qy, qz = p.camx, p.camy, p.camz
    if doesCharExist(PLAYER_PED) then qx, qy, qz = getCharCoordinates(PLAYER_PED) end
    if S.px and dt > 0 then
        local mx, my, mz = qx - S.px, qy - S.py, qz - S.pz
        local step = mx * mx + my * my + mz * mz
        if step < (150 * dt) ^ 2 then
            local s = clamp(dt / 0.08, 0, 1)
            S.cvx = S.cvx + (mx / dt - S.cvx) * s
            S.cvy = S.cvy + (my / dt - S.cvy) * s
            S.cvz = S.cvz + (mz / dt - S.cvz) * s
        else
            S.cvx, S.cvy, S.cvz = 0, 0, 0
        end
        if step > 15 * 15 then S.boost = 8 end
    end
    S.px, S.py, S.pz = qx, qy, qz

    local frames, rcx, rcy, rcz = game.rendered()
    local lx, ly, lz = 0, 0, 0
    if S.tcx and frames - S.frames == 1 then
        lx, ly, lz = rcx - S.tcx, rcy - S.tcy, rcz - S.tcz
        if lx * lx + ly * ly + lz * lz > 9 then lx, ly, lz = 0, 0, 0 end
    end
    S.frames, S.tcx, S.tcy, S.tcz = frames, p.camx, p.camy, p.camz
    p.camx, p.camy, p.camz = p.camx + lx, p.camy + ly, p.camz + lz

    local turn = 0
    if S.fpx then
        local ax, ay, az = p.fx - S.fpx, p.fy - S.fpy, p.fz - S.fpz
        turn = min(sqrt(ax * ax + ay * ay + az * az), 0.3)
    end
    S.fpx, S.fpy, S.fpz = p.fx, p.fy, p.fz
    p.cullH = p.tanH + turn * (1 + p.tanH * p.tanH) * 1.5
    p.cullV = p.tanV + turn * (1 + p.tanV * p.tanV) * 1.5

    local R = cfg.range
    local L = R * 1.46
    p.n, p.L, p.R = cfg.count, L, R
    p.sx, p.sy, p.sz = p.fx * R * 0.7, p.fy * R * 0.7, p.fz * R * 0.7
    p.cx, p.cy, p.cz = p.camx + p.sx, p.camy + p.sy, p.camz + p.sz
    p.ox, p.oy, p.oz = S.ox, S.oy, S.oz
    S.L, S.wcx, S.wcy, S.camz = L, p.cx, p.cy, p.camz

    local tau = 0.006
    local speed = sqrt(S.cvx * S.cvx + S.cvy * S.cvy + S.cvz * S.cvz) + wind * 1.2 + fall * 1.25
    p.half    = cfg.size * 0.005 * S.flakeScale
    p.swayA   = 0.25 + 0.05 * fall
    p.maxLen  = 1.2
    p.pad     = p.half * 1.5 + p.swayA + min(speed * tau, p.maxLen) * 0.5
    p.wvx, p.wvy, p.fallv = wvx * tau, wvy * tau, fall * tau
    p.cvx, p.cvy, p.cvz = S.cvx * tau, S.cvy * tau, S.cvz * tau
    p.focal   = p.screenH / (2 * p.tanV)
    p.minPx   = 0.7
    p.t       = t
    p.invFar  = 1 / (R * 0.25)
    p.alpha   = cfg.alpha / 100 * S.vis
    p.rgb     = tint(hour)
    p.roof    = cfg.roof and true or false
    if p.roof then sampleRoofs() end
    p.invCS   = 1 / S.cs

    local quads = buildQuads(p, cullFlakes(p))
    game.present(quads)
end

jit.off(frame)
jit.off(sampleRoofs)
jit.off(probeCell)
jit.off(tint)
for _, f in pairs(game) do jit.off(f) end

local menu = imgui.new.bool(false)

local function vec(x, y) return imgui.ImVec2(x, y) end
local UA = 1
local function rgba(r, g, b, a)
    return imgui.ColorConvertFloat4ToU32(imgui.ImVec4(r, g, b, (a or 1) * UA))
end
local function white(a) return rgba(1, 1, 1, a) end
local function grey(a) return rgba(0.80, 0.80, 0.80, a) end

local CORNER_TOP, CORNER_BOT, CORNER_ALL = 3, 12, 15

local W, H = 520, 500
local HEAD_H = 64
local PANEL_X, PANEL_Y = 20, HEAD_H
local PANEL_W, PANEL_H = W - PANEL_X - 20, H - HEAD_H - 20
local PAD = 18
local CW = PANEL_W - PAD * 2 - 8
local LABEL_W = 190
local ROW_H = 32

local FONT = {}
local fontsReady = false
local menuT, menuLast = 0, nil
local dragging = {}

imgui.OnInitialize(function()
    local io = imgui.GetIO()
    io.IniFilename = nil
    local dir = (os.getenv('WINDIR') or 'C:\\Windows') .. '\\Fonts\\'
    local function pick(...)
        for _, f in ipairs({ ... }) do
            if doesFileExist(dir .. f) then return dir .. f end
        end
    end
    local bold = pick('arialbd.ttf', 'segoeuib.ttf', 'tahomabd.ttf')
    if bold then
        local ranges = io.Fonts:GetGlyphRangesCyrillic()
        FONT.title = io.Fonts:AddFontFromFileTTF(bold, 28, nil, ranges)
        FONT.body  = io.Fonts:AddFontFromFileTTF(bold, 16, nil, ranges)
        FONT.small = io.Fonts:AddFontFromFileTTF(bold, 14, nil, ranges)
    end

    local s = imgui.GetStyle()
    s.WindowPadding = vec(0, 0)
    s.WindowBorderSize, s.ChildBorderSize = 0, 0
    s.ItemSpacing = vec(0, 0)
    s.ScrollbarSize, s.ScrollbarRounding = 6, 3
    local C = imgui.Col
    s.Colors[C.ScrollbarBg]          = imgui.ImVec4(0, 0, 0, 0)
    s.Colors[C.ScrollbarGrab]        = imgui.ImVec4(1, 1, 1, 0.25)
    s.Colors[C.ScrollbarGrabHovered] = imgui.ImVec4(1, 1, 1, 0.35)
    s.Colors[C.ScrollbarGrabActive]  = imgui.ImVec4(1, 1, 1, 0.45)
    fontsReady = true
end)

local function textW(font, size, s)
    if font then return font:CalcTextSizeA(size, math.huge, 0, s).x end
    return imgui.CalcTextSize(s).x
end

local function text(dl, font, size, x, y, s, col)
    if font then dl:AddTextFontPtr(font, size, vec(x, y), col, s)
    else dl:AddText(vec(x, y), col, s) end
end

local function row(h)
    local p = imgui.GetCursorScreenPos()
    imgui.Dummy(vec(CW, h))
    return p.x, p.y, imgui.GetWindowDrawList()
end

local function hit(id, x, y, w, h)
    local back = imgui.GetCursorScreenPos()
    imgui.SetCursorScreenPos(vec(x, y))
    local clicked = imgui.InvisibleButton(id, vec(w, h))
    local hov, act = imgui.IsItemHovered(), imgui.IsItemActive()
    imgui.SetCursorScreenPos(back)
    return clicked, hov, act
end

local function windowBg(dl, x, y, w, h)
    local N = 24
    local top, bot = { 0.04, 0.04, 0.05, 0.84 }, { 0.30, 0.30, 0.33, 0.72 }
    for i = 0, N - 1 do
        local y0 = math.floor(y + h * i / N + 0.5)
        local y1 = math.floor(y + h * (i + 1) / N + 0.5)
        local k = (i + 0.5) / N
        local col = rgba(lerp(top[1], bot[1], k), lerp(top[2], bot[2], k), lerp(top[3], bot[3], k), lerp(top[4], bot[4], k))
        local corners = (i == 0) and CORNER_TOP or ((i == N - 1) and CORNER_BOT or 0)
        dl:AddRectFilled(vec(x, y0), vec(x + w, y1), col, corners ~= 0 and 20 or 0, corners)
    end
end

local function panelFrame(dl, x, y, w, h)
    local r, t = 18, 1.3
    dl:PathClear()
    dl:PathLineTo(vec(x + t / 2, y + r))
    dl:PathArcTo(vec(x + r, y + r), r - t / 2, math.pi, math.pi * 1.5, 24)
    dl:PathArcTo(vec(x + w - r, y + r), r - t / 2, math.pi * 1.5, math.pi * 2, 24)
    dl:PathLineTo(vec(x + w - t / 2, y + r))
    dl:PathStroke(white(0.9), false, t)
    local seg = 30
    local hh = h - r
    for i = 0, seg - 1 do
        local a = 0.9 * (1 - i / seg * 0.95)
        local y1, y2 = y + r + hh * i / seg, y + r + hh * (i + 1) / seg
        dl:AddLine(vec(x + t / 2, y1), vec(x + t / 2, y2), white(a), t)
        dl:AddLine(vec(x + w - t / 2, y1), vec(x + w - t / 2, y2), white(a), t)
    end
end

local function header(dl, wp)
    local tw = textW(FONT.title, 28, 'SNOW')
    text(dl, FONT.title, 28, wp.x + (W - tw) / 2, wp.y + 17, 'SNOW', white(0.95))
end

local function closeButton(dl, wp)
    local bs = 28
    local x, y = wp.x + W - bs - 18, wp.y + 18
    imgui.SetCursorPos(vec(W - bs - 18, 18))
    local clicked = imgui.InvisibleButton('##close', vec(bs, bs))
    local hov = imgui.IsItemHovered()
    if hov then dl:AddRectFilled(vec(x, y), vec(x + bs, y + bs), white(0.10), 6, CORNER_ALL) end
    local c, r = bs / 2, 6.5
    local col = hov and white(1) or grey(0.7)
    dl:AddLine(vec(x + c - r, y + c - r), vec(x + c + r, y + c + r), col, 2)
    dl:AddLine(vec(x + c + r, y + c - r), vec(x + c - r, y + c + r), col, 2)
    if clicked then menu[0] = false end
end

local function checkbox(label, key)
    local x, y, dl = row(ROW_H)
    local clicked, hov = hit('##cb' .. key, x, y, CW, ROW_H)
    if clicked then
        cfg[key] = not cfg[key]
        saveCfg()
    end
    local s = 20
    local bx, by = x, y + (ROW_H - s) / 2
    local on = cfg[key]
    dl:AddRectFilled(vec(bx, by), vec(bx + s, by + s), grey(on and 0.95 or (hov and 0.7 or 0.55)), 4, CORNER_ALL)
    if on then
        dl:AddLine(vec(bx + 4.5, by + 10.5), vec(bx + 8.5, by + 14.5), white(1), 2.4)
        dl:AddLine(vec(bx + 8.5, by + 14.5), vec(bx + 15.5, by + 5.5), white(1), 2.4)
    end
    text(dl, FONT.body, 16, bx + s + 9, y + (ROW_H - 16) / 2, label, white(0.92))
end

local function slider(label, key, fmt, unit)
    local x, y, dl = row(ROW_H)
    local mn, mx, step = LIM[key][1], LIM[key][2], LIM[key][3]
    local valW = 46
    local bx, bw = x + LABEL_W, CW - LABEL_W - valW
    local cy = y + ROW_H / 2
    local _, hov, act = hit('##sl' .. key, bx - 8, y, bw + 16, ROW_H)
    local v = clamp(num(cfg[key], mn), mn, mx)
    local stepped = type(fmt) == 'function'
    local levels = math.floor((mx - mn) / step + 0.5) + 1
    if act then
        local t = clamp((imgui.GetIO().MousePos.x - bx) / bw, 0, 1)
        local nv
        if stepped then
            nv = mn + (clamp(math.ceil(t * levels), 1, levels) - 1) * step
        else
            nv = snap(key, mn + (mx - mn) * t)
        end
        if nv ~= v then
            v = nv
            cfg[key] = nv
        end
        dragging[key] = true
    elseif dragging[key] then
        dragging[key] = nil
        saveCfg()
    end
    local frac = (v - mn) / (mx - mn)
    if stepped then frac = (math.floor((v - mn) / step + 0.5) + 1) / levels end

    text(dl, FONT.body, 16, x, y + (ROW_H - 16) / 2, label, white(0.92))
    dl:AddRectFilled(vec(bx, cy - 3), vec(bx + bw, cy + 3), white(0.16), 3, CORNER_ALL)
    dl:AddRectFilled(vec(bx, cy - 3), vec(bx + bw * frac, cy + 3), grey(0.95), 3, CORNER_ALL)
    local kr = (hov or act) and 8 or 7
    dl:AddCircleFilled(vec(bx + bw * frac, cy + 1.5), kr, rgba(0, 0, 0, 0.3), 20)
    dl:AddCircleFilled(vec(bx + bw * frac, cy), kr, white(1), 20)
    local s = stepped and fmt(v) or (string.format(fmt, v) .. (unit or ''))
    text(dl, FONT.small, 14, x + CW - textW(FONT.small, 14, s), y + (ROW_H - 14) / 2, s, white(0.85))
end

local DIR_NAMES = { 'Сверху', 'Слева', 'Справа' }
local function directionRow()
    local x, y, dl = row(ROW_H)
    text(dl, FONT.body, 16, x, y + (ROW_H - 16) / 2, 'Направление', white(0.92))
    local bx, bw = x + LABEL_W, CW - LABEL_W
    local gap, bh = 6, 24
    local pw = (bw - gap * 2) / 3
    for i, nm in ipairs(DIR_NAMES) do
        local px, py = bx + (i - 1) * (pw + gap), y + (ROW_H - bh) / 2
        local clicked, hov = hit('##dir' .. i, px, py, pw, bh)
        if clicked then
            cfg.dir = i
            saveCfg()
        end
        local sel = math.floor(cfg.dir + 0.5) == i
        dl:AddRectFilled(vec(px, py), vec(px + pw, py + bh),
            sel and grey(0.9) or white(hov and 0.14 or 0.08), 4, CORNER_ALL)
        local tc = sel and rgba(0.08, 0.08, 0.09, 1) or white(0.8)
        text(dl, FONT.small, 14, px + (pw - textW(FONT.small, 14, nm)) / 2, py + (bh - 14) / 2, nm, tc)
    end
end

local function stepLabel(v) return tostring(math.floor(v + 0.5)) end

local function drawContent()
    checkbox('Включить снегопад', 'enabled')
    slider('Количество снежинок', 'count', function(v) return tostring(math.floor(v / 5000 + 0.5)) end)
    slider('Размер', 'size', stepLabel)
    slider('Непрозрачность', 'alpha', function(v) return tostring(math.floor(v / 10 + 0.5)) end)
    slider('Дальность', 'range', '%.0f', ' м')
    slider('Скорость', 'speed', stepLabel)
    directionRow()
    if math.floor(cfg.dir + 0.5) ~= 1 then
        slider('Наклон', 'slant', stepLabel)
    end
    checkbox('Буря', 'storm')
    checkbox('Отключить под крышей', 'roof')
    checkbox('Отключить в интерьерах', 'interiors')
end

local lastMenuErr
imgui.OnFrame(function() return menu[0] or menuT > 0 end, function(self)
    if not fontsReady then return end
    self.HideCursor = not menu[0]

    local clock = os.clock()
    local dt = clock - (menuLast or clock)
    if dt < 0 or dt > 0.1 then dt = 0 end
    menuLast = clock
    menuT = clamp(menuT + (menu[0] and dt / 0.18 or -dt / 0.14), 0, 1)
    UA = easeOutCubic(menuT)

    local winH = math.min(H, resY - 40)
    imgui.SetNextWindowPos(vec(resX / 2, resY / 2), imgui.Cond.FirstUseEver, vec(0.5, 0.5))
    imgui.SetNextWindowSize(vec(W, winH), imgui.Cond.Always)
    imgui.PushStyleVarFloat(imgui.StyleVar.Alpha, UA)
    imgui.Begin('##snowmenu', nil, imgui.WindowFlags.NoTitleBar + imgui.WindowFlags.NoResize
        + imgui.WindowFlags.NoScrollbar + imgui.WindowFlags.NoCollapse + imgui.WindowFlags.NoBackground)

    local dl = imgui.GetWindowDrawList()
    local wp = imgui.GetWindowPos()
    windowBg(dl, wp.x, wp.y, W, winH)
    header(dl, wp)
    closeButton(dl, wp)

    local ph = winH - HEAD_H - 20
    panelFrame(dl, wp.x + PANEL_X, wp.y + PANEL_Y, PANEL_W, ph)
    imgui.SetCursorPos(vec(PANEL_X + PAD, PANEL_Y + 16))
    imgui.BeginChild('##content', vec(CW + 10, ph - 24), false)
    local ok, err = pcall(drawContent)
    if not ok and err ~= lastMenuErr then
        lastMenuErr = err
        log('[Snow] меню: ' .. tostring(err))
    end
    imgui.EndChild()

    imgui.End()
    imgui.PopStyleVar()
end)

addEventHandler('onWindowMessage', function(msg, wparam)
    if menu[0] and msg == 0x0100 and wparam == 0x1B then
        menu[0] = false
        consumeWindowMessage(true, true)
    end
end)

local W_FORCED = ffi.cast('int16_t*', 0xC81318)
local W_OLD    = ffi.cast('int16_t*', 0xC81320)
local W_NEW    = ffi.cast('int16_t*', 0xC8131C)
local STORM_WEATHER = 9
local stormOn, stormPrev = false, nil
local stormPatches = {}
local sampSetWeather

local function patchBytes(addr, bytes)
    local p = ffi.cast('uint8_t*', addr)
    local orig = {}
    for i = 1, #bytes do orig[i] = p[i - 1] end
    for i, b in ipairs(bytes) do writeMemory(addr + i - 1, 1, b, true) end
    stormPatches[#stormPatches + 1] = { addr, orig }
end

local function unpatchAll()
    for i = #stormPatches, 1, -1 do
        local addr, orig = stormPatches[i][1], stormPatches[i][2]
        for j, b in ipairs(orig) do writeMemory(addr + j - 1, 1, b, true) end
    end
    stormPatches = {}
end

local function findSampSetWeather()
    if sampSetWeather ~= nil then return sampSetWeather end
    sampSetWeather = false
    local okB, base = pcall(sampGetBase)
    if not okB or not base or base == 0 then return false end
    local b = ffi.cast('uint8_t*', base)
    local size = ffi.cast('uint32_t*', base + ffi.cast('int32_t*', base + 0x3C)[0] + 0x50)[0]
    local sig = { 0x8B, 0x41, -1, 0x85, 0xC0, 0x8B, 0x44, 0x24, 0x04, 0xA3, 0x18, 0x13, 0xC8, 0x00 }
    local found
    for i = 0x1000, size - #sig - 1 do
        if b[i + 9] == 0xA3 and b[i + 10] == 0x18 and b[i + 11] == 0x13 and b[i + 12] == 0xC8 and b[i] == 0x8B then
            local ok = true
            for k = 1, #sig do
                local v = sig[k]
                if v >= 0 and b[i + k - 1] ~= v then ok = false; break end
            end
            if ok then
                if found then return false end
                found = base + i
            end
        end
    end
    sampSetWeather = found or false
    return sampSetWeather
end

local function setWeatherRaw(w)
    W_FORCED[0], W_OLD[0], W_NEW[0] = w, w, w
end

local function stormEnable()
    stormPrev = W_FORCED[0] >= 0 and W_FORCED[0] or W_NEW[0]
    local sw = findSampSetWeather()
    if sw then patchBytes(sw, { 0xC2, 0x04, 0x00 }) end
    patchBytes(0x72A4E0, { 0xC3 })
    patchBytes(0x72A4F0, { 0xC3 })
    patchBytes(0x72A510, { 0xC3 })
    patchBytes(0x72A790, { 0xC3 })
    setWeatherRaw(STORM_WEATHER)
    stormOn = true
end

local function stormDisable()
    unpatchAll()
    if stormPrev then setWeatherRaw(stormPrev) end
    stormPrev, stormOn = nil, false
end

local function updateStorm()
    if cfg.storm ~= stormOn then
        if cfg.storm then stormEnable() else stormDisable() end
    end
    if stormOn then
        if W_FORCED[0] ~= STORM_WEATHER or W_OLD[0] ~= STORM_WEATHER or W_NEW[0] ~= STORM_WEATHER then
            setWeatherRaw(STORM_WEATHER)
        end
    end
end

function onScriptTerminate(scr, quitGame)
    if scr ~= thisScript() then return end
    game.unhook()
    if stormOn then pcall(stormDisable) end

    if S.raster ~= nil and S.ownRaster and not quitGame then
        game.freeTexture(S.raster)
        S.raster = nil
    end
    saveCfg()
end

local function start()
    if HOOK.d then return true end

    local q = ffi.new('int64_t[1]')
    ffi.C.QueryPerformanceFrequency(q)
    S.freq = tonumber(q[0])
    seedFlakes()

    S.raster = game.loadFlake()
    if S.raster ~= nil then
        S.ownRaster, S.flakeScale = false, 1.0
        STATES[4][2] = 6
    else
        log('[Snow] нет moonloader\\resource\\Snow\\snow.txd, снег будет точками')
        S.raster = game.makeTexture()
        if S.raster == nil then
            log('[Snow] не создалась текстура хлопья')
            return false
        end
        S.ownRaster, S.flakeScale = true, 1.0
    end
    STATES[1][2] = addrOf(S.raster)
    S.vfAddr = addrOf(B.vf)
    if not game.hook() then
        log('[Snow] не встал перехват отрисовки: по адресу 0x53E218 не тот код')
        return false
    end
    return true
end

function main()
    while not isSampAvailable() do wait(0) end

    sampRegisterChatCommand('snow', function(arg)
        arg = tostring(arg or ''):lower():gsub('%s+', '')
        if arg == 'on' or arg == 'off' then
            cfg.enabled = arg == 'on'
            saveCfg()
            msg(cfg.enabled and 'Снег включён.' or 'Снег выключен.')
        else
            menu[0] = not menu[0]
        end
    end)

    local ready = start()
    if ready then
        sampAddChatMessage(cp('Snow - Меню настройки: /snow'), -1)
    else
        msg('Не удалось запустить отрисовку снега, подробности в moonloader.log')
    end
    saveCfg()

    local prevMenu = menu[0]
    local retries, retryAt = 0, 0
    while true do
        wait(0)

        if prevMenu and not menu[0] then saveCfg() end
        prevMenu = menu[0]

        local okS, errS = pcall(updateStorm)
        if not okS then
            log('[Snow] буря: ' .. tostring(errS))
            cfg.storm = false
            pcall(stormDisable)
        end

        if ready and S.failed and retries < 3 and os.clock() >= retryAt then
            retries = retries + 1
            S.failed, S.last = false, nil
        end

        if ready and not S.failed then
            local active = cfg.enabled or S.vis > 0
            game.setActive(active)
            if active then
                local ok, err = pcall(frame)
                if not ok then
                    S.failed = true
                    retryAt = os.clock() + 3
                    game.setActive(false)
                    log('[Snow] расчёт остановлен: ' .. tostring(err))
                end
            else
                S.last = nil
            end
        end
    end
end
