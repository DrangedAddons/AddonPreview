-- The frame engine: a stand-in for the widget API the game client provides in C++.
-- Blizzard's own templates and Lua run on top of it, then the addon does.
-- Positions are kept the way the client keeps them: a screen 768 units high, and
-- each frame's sizes and offsets in units of its own effective scale.
--
-- Every widget is a table whose [0] holds its engine state, like the client's userdata.

local HOST = HOST
local E = { version = 1, dirty = true, templates = {}, intrinsics = {}, now = 0, mouse = { x = -1, y = -1 } }
E.orphans = {}
ENGINE = E
local collect = collectgarbage
-- Compiles a file, or loads what an earlier session compiled from the same text.
local loadstring, dump = loadstring, string.dump
function E.Compile(src, name)
    local code = HOST.code(name, src)
    if code then return loadstring(code, name) end
    local fn, err = loadstring(src, name)
    if fn then HOST.keep(name, src, dump(fn)) end
    return fn, err
end
function E.LuaMB() return math.floor(collect('count') / 1024) end
function E.Restart() collect('restart') end
function E.LuaCollect() collect('collect'); collect('collect'); return E.LuaMB() end

local floor, max, min, abs = math.floor, math.max, math.min, math.abs
local type, rawget, rawset, pairs, ipairs, tostring, tonumber = type, rawget, rawset, pairs, ipairs, tostring, tonumber
local tinsert, tremove = table.insert, table.remove
local traceback = debug.traceback

local function Layout() E.version = E.version + 1; E.dirty = true end
local function Paint() E.dirty = true end

---------------------------------------------------------------------------
-- Errors
---------------------------------------------------------------------------
local errorHandler
function E.Error(err)
    err = tostring(err)
    HOST.log("error", err .. "\n" .. traceback("", 3))
    return err
end
function geterrorhandler() return errorHandler or E.Error end
function seterrorhandler(fn) errorHandler = fn end
-- Like the client, a script that never ends is stopped, so an addon stuck in a loop can't hang the app.
local LIMIT, clock, sethook = 15, os.clock, debug.sethook
local depth, deadline = 0, math.huge
local function Overdue() if clock() > deadline then error("script ran too long: stopped after " .. LIMIT .. " seconds", 2) end end
sethook(Overdue, "", 1000000)
do      -- a coroutine has a hook of its own
    local create = coroutine.create
    function coroutine.create(fn) local co = create(fn); sethook(co, Overdue, "", 1000000); return co end
    function coroutine.wrap(fn)
        local co = coroutine.create(fn)
        local function Pass(ok, ...) if not ok then error((...), 0) end return ... end
        return function(...) return Pass(coroutine.resume(co, ...)) end
    end
end
local function Done(...)
    depth = depth - 1
    if depth == 0 then deadline = math.huge end
    return ...
end
local function Call(fn, ...)
    local n, args = select("#", ...), { ... }
    if depth == 0 then deadline = clock() + LIMIT end
    depth = depth + 1
    return Done(xpcall(function() return fn(unpack(args, 1, n)) end, E.Error))
end
E.Call = Call

---------------------------------------------------------------------------
-- Classes
---------------------------------------------------------------------------
local classes = {}      -- type name -> { base =, methods = own methods, index = flattened, meta = }
local function Class(name, base)
    local c = { name = name, base = base, methods = {} }
    classes[name] = c
    return c.methods
end
E.classes = classes

local Object = Class("Object")
local Region = Class("Region", "Object")
local TextureBase = Class("TextureBase", "Region")
Class("Texture", "TextureBase")
local Mask = Class("MaskTexture", "TextureBase")
local Line = Class("Line", "TextureBase")
local FontAPI = Class("FontInstance", "Region")
local FontString = Class("FontString", "FontInstance")
local Font = Class("Font", "FontInstance")
local Frame = Class("Frame", "Region")
local Button = Class("Button", "Frame")
local CheckButton = Class("CheckButton", "Button")
local EditBox = Class("EditBox", "Frame")
local Slider = Class("Slider", "Frame")
local StatusBar = Class("StatusBar", "Frame")
local ScrollFrame = Class("ScrollFrame", "Frame")
local Tooltip = Class("GameTooltip", "Frame")
local AnimGroup = Class("AnimationGroup", "Object")
local Anim = Class("Animation", "Object")
for _, n in ipairs({ "Cooldown", "ColorSelect", "MessageFrame", "SimpleHTML", "Model", "MovieFrame", "Minimap", "Browser",
    "ArchaeologyDigSiteFrame", "QuestPOIFrame", "ScenarioPOIFrame", "Checkout", "FogOfWarFrame", "UnitPositionFrame",
    "OffScreenFrame", "ModelScene", "WorldFrame", "MapScene", "HousingPinFrame", "Blob", "NamePlate", "PingPinFrame" }) do
    Class(n, "Frame")
end
Class("PlayerModel", "Model"); Class("DressUpModel", "PlayerModel"); Class("CinematicModel", "PlayerModel"); Class("TabardModel", "PlayerModel")
for _, n in ipairs({ "Alpha", "Translation", "Scale", "Rotation", "Path", "FlipBook", "VertexColor", "TextureCoordTranslation",
    "LineScale", "LineTranslation", "RadialProgress" }) do Class(n, "Animation") end

-- Which addon lines led here: "GearList/UI.lua:812", nearest first.
local getinfo = debug.getinfo
function E.Where(level)
    local out = {}
    for l = level or 3, 40 do
        local i = getinfo(l, "Sl")
        if not i then break end
        local f = i.source:match("^@Interface/AddOns/(.+)$")
        if f and not f:find("^Blizzard_") then
            out[#out + 1] = f .. ":" .. i.currentline
            if #out == 5 then break end
        end
    end
    return out
end

-- Remembers the addon line that last set a property: s.at.w = { "GearList/UI.lua:244", caller }.
local function At(s, key)
    if E.tracing then
        local w = E.Where(4)
        if w[1] then s.at = s.at or {}; s.at[key] = w end
    end
end
E.bySrc = {}        -- objects by the addon lines that made them
function E.SrcKey(s) return s.src and s.src[1] and s.kind .. "|" .. s.src[1] .. "|" .. (s.src[2] or "") end

local objects, mine = 0, 0
local function New(kind, name, parentState)
    local c = classes[kind]
    local o = {}
    objects = objects + 1
    local s = { o = o, kind = kind, class = c, name = name, shown = true, points = {}, w = 0, h = 0, scale = 1, alpha = 1, id = objects }
    o[0] = s
    setmetatable(o, c.meta)
    E.count = objects
    if E.tracing then
        s.src = E.Where(4)
        local k = E.SrcKey(s)
        if k then local l = E.bySrc[k] or {}; E.bySrc[k] = l; l[#l + 1] = s end
        -- The addon's own pieces are counted apart: other people's come in no fixed order, so ids differ from run to run.
        for i = 1, #s.src do
            if not E.ownPrefix or s.src[i]:sub(1, #E.ownPrefix) == E.ownPrefix then mine = mine + 1; s.nth = mine break end
        end
    end
    if name and name ~= "" and kind ~= "Font" then
        local had = rawget(_G, name)
        if had == nil or type(had) == "table" and rawget(had, 0) and had[0].placeholder then _G[name] = o end
    end
    return o, s
end

---------------------------------------------------------------------------
-- Geometry
---------------------------------------------------------------------------
local function EffScale(s)
    if s.esv == E.version then return s.es end
    local es = s.scale
    if s.parent and not s.ignoreParentScale then es = es * EffScale(s.parent) end
    s.es, s.esv = es, E.version
    return es
end
E.EffScale = EffScale

local TextSize -- (state, width) -> width, height

local XSIDE = { TOPLEFT = -1, LEFT = -1, BOTTOMLEFT = -1, TOPRIGHT = 1, RIGHT = 1, BOTTOMRIGHT = 1, TOP = 0, BOTTOM = 0, CENTER = 0 }
local YSIDE = { TOPLEFT = 1, TOP = 1, TOPRIGHT = 1, BOTTOMLEFT = -1, BOTTOM = -1, BOTTOMRIGHT = -1, LEFT = 0, RIGHT = 0, CENTER = 0 }

-- left, top, right, bottom in screen units (y up), or nil while nothing anchors it.
local function Rect(s)
    if s.rv == E.version then return s.l, s.t, s.r, s.b end
    s.rv, s.l = E.version, nil      -- an anchor loop reads as "not placed yet"
    if s.root then
        s.l, s.t, s.r, s.b = 0, E.screenH, E.screenW, 0
        return s.l, s.t, s.r, s.b
    end
    local es = EffScale(s)
    local L, R, CX, T, B, CY
    -- What a scroll frame scrolls: its own anchors place it (AceGUI stretches and scrolls it by them), the scroll moves it from there.
    local sx, sy = 0, 0
    if s.scrollOf then sx, sy = -(s.scrollOf.hscroll or 0) * es, (s.scrollOf.vscroll or 0) * es end
    if s.scrollOf and #s.points == 0 then
        local pl, pt = Rect(s.scrollOf)
        s.rv = E.version
        if not pl then return nil end
        L, T = pl + sx, pt + sy
    else
        -- Two anchors that disagree on an edge: the upper one places a side, the left one a top or bottom, whichever came first.
        local bl, br, bt, bb = -2, -2, -2, -2
        for i = 1, #s.points do
            local p = s.points[i]
            local rel = p.rel or s.parent or E.root
            local rl, rt, rr, rb = Rect(rel)
            if rl then
                local rx, ry = XSIDE[p.relPoint], YSIDE[p.relPoint]
                local x = (rx < 0 and rl or rx > 0 and rr or (rl + rr) / 2) + (p.x + (p.dx or 0)) * es
                local y = (ry > 0 and rt or ry < 0 and rb or (rt + rb) / 2) + (p.y + (p.dy or 0)) * es
                local px, py = XSIDE[p.point], YSIDE[p.point]
                if px < 0 then if py >= bl then L, bl = x, py end elseif px > 0 then if py >= br then R, br = x, py end elseif py == 0 or not CX then CX = x end
                if py > 0 then if -px >= bt then T, bt = y, -px end elseif py < 0 then if -px >= bb then B, bb = y, -px end elseif px == 0 or not CY then CY = y end
            end
        end
        s.rv = E.version
        if s.scrollOf then
            if not (L or R or CX) or not (T or B or CY) then
                local pl, pt = Rect(s.scrollOf)
                s.rv = E.version
                if not pl then return nil end
                if not (L or R or CX) then L = pl end
                if not (T or B or CY) then T = pt end
            end
            L, R, CX = L and L + sx, R and R + sx, CX and CX + sx
            T, B, CY = T and T + sy, B and B + sy, CY and CY + sy
        end
        if not (L or R or CX) or not (T or B or CY) then return nil end
    end
    local w, h = s.w * es, s.h * es
    local isText = s.kind == "FontString"
    if not (L and R) then
        -- An edge and a middle: a set size wins, the middle only fills in for a missing one.
        if CX and L and w == 0 then R = 2 * CX - L
        elseif CX and R and w == 0 then L = 2 * CX - R
        else
            if isText and w == 0 then w = TextSize(s, 0) * es end
            if L then R = L + w elseif R then L = R - w else L, R = CX - w / 2, CX + w / 2 end
        end
    end
    if not (T and B) then
        -- Text keeps its own height: TOPLEFT + RIGHT on a text only sets where it starts and how wide it is.
        if CY and T and h == 0 and not isText then B = 2 * CY - T
        elseif CY and B and h == 0 and not isText then T = 2 * CY - B
        else
            if isText and h == 0 then
                local _, th = TextSize(s, (R - L) / es)
                h = th * es
            end
            if T then B = T - h elseif B then T = B + h else T, B = CY + h / 2, CY - h / 2 end
        end
    end
    if s.clamped then
        local i = s.clampInsets
        local il, ir, it, ib = i and i[1] * es or 0, i and i[2] * es or 0, i and i[3] * es or 0, i and i[4] * es or 0
        local dx, dy = 0, 0
        if R + ir > E.screenW then dx = E.screenW - R - ir end
        if L + il + dx < 0 then dx = -L - il end
        if B + ib < 0 then dy = -B - ib end
        if T + it + dy > E.screenH then dy = E.screenH - T - it end
        L, R, T, B = L + dx, R + dx, T + dy, B + dy
    end
    s.l, s.t, s.r, s.b = L, T, R, B
    return L, T, R, B
end
E.Rect = Rect

local function Visible(s)
    while s do
        if not s.shown then return false end
        if not s.parent and not s.root and not s.isFrame then return false end
        s = s.parent
    end
    return true
end
E.Visible = Visible

---------------------------------------------------------------------------
-- Scripts
---------------------------------------------------------------------------
-- s.builtin: what an intrinsic frame type (EventFrame, DropdownButton...) always runs itself,
-- before or after whatever script is set on it. SetScript doesn't touch those.
local function Fire(s, name, ...)
    local list, own = s.scripts and s.scripts[name], s.builtin and s.builtin[name]
    if own then for i = 1, #own.pre do Call(own.pre[i], s.o, ...) end end
    if list then
        if list.main then Call(list.main, s.o, ...) end
        for i = 1, #list do Call(list[i], s.o, ...) end
    end
    if own then for i = 1, #own.post do Call(own.post[i], s.o, ...) end end
end
E.Fire = Fire
local function HasScript(s, name)
    local l = s.scripts and s.scripts[name]
    return l and (l.main or #l > 0) and true or s.builtin and s.builtin[name] and true or false
end
E.HasScriptSet = HasScript

local function ShowTree(s, name)
    -- the frame itself, then the shown children under it
    if not s.isFrame then return end
    Fire(s, name)
    if s.children then
        local copy = {}
        for i, c in ipairs(s.children) do copy[i] = c end
        for _, c in ipairs(copy) do
            if c.shown then ShowTree(c, name) end
        end
    end
end

local function SetShown(s, on)
    on = on and true or false
    if s.shown == on then return end
    local was = Visible(s)
    s.shown = on
    Layout()
    if not s.isFrame then return end
    local now = Visible(s)
    if was ~= now then
        ShowTree(s, now and "OnShow" or "OnHide")
        if not now and E.focus and not Visible(E.focus) then E.SetFocus(nil) end
    end
end

---------------------------------------------------------------------------
-- Object
---------------------------------------------------------------------------
function Object.GetName(o) return o[0].name end
function Object.GetDebugName(o)
    local s = o[0]
    if s.name then return s.name end
    local p = s.parent
    if s.parentKey and p then return p.o:GetDebugName() .. "." .. s.parentKey end
    return (p and p.o:GetDebugName() .. "." or "") .. ("%x"):format(s.id)
end
function Object.GetObjectType(o) return o[0].intrinsic or o[0].kind end
function Object.IsObjectType(o, want)
    want = tostring(want):lower()
    local s = o[0]
    if s.intrinsic and s.intrinsic:lower() == want then return true end
    local c = s.class
    while c do
        if c.name:lower() == want then return true end
        c = c.base and classes[c.base]
    end
    return false
end
function Object.IsForbidden() return false end
function Object.SetForbidden() end
function Object.IsPreventingSecretValues() return false end
function Object.HasSecretValues() return false end
function Object.HasAnySecretAspect() return false end
function Object.HasSecretAspect() return false end
function Object.GetParent(o) local p = o[0].parent; return p and p.o end
function Object.SetParentKey(o, key)
    local s = o[0]
    s.parentKey = key
    if s.parent then s.parent.o[key] = o end
end
function Object.GetParentKey(o) return o[0].parentKey end
function Object.ClearParentKey(o)
    local s = o[0]
    if s.parentKey and s.parent and s.parent.o[s.parentKey] == o then s.parent.o[s.parentKey] = nil end
    s.parentKey = nil
end

function Object.HasScript(o, name) return true end
function Object.GetScript(o, name)
    local l = o[0].scripts and o[0].scripts[name]
    return l and l.main
end
function Object.SetScript(o, name, fn)
    local s = o[0]
    if type(name) ~= "string" then error("Usage: SetScript(\"type\", function)", 2) end
    s.scripts = s.scripts or {}
    s.scripts[name] = fn and { main = fn } or nil
    if name == "OnUpdate" then E.updaters[s] = (fn or s.builtin and s.builtin.OnUpdate) and true or nil end
    if fn then E.ScriptFlags(s, name) end
end
function E.Builtin(s, name, fn, post)
    s.builtin = s.builtin or {}
    s.builtin[name] = s.builtin[name] or { pre = {}, post = {} }
    tinsert(s.builtin[name][post and "post" or "pre"], fn)
    if name == "OnUpdate" then E.updaters[s] = true end
    E.ScriptFlags(s, name)
end
function E.ScriptFlags(s, name)
    if s.isFrame then
        if name == "OnEnter" or name == "OnLeave" then s.mouseMotion = true end
        if name == "OnMouseDown" or name == "OnMouseUp" or name == "OnEnter" or name == "OnLeave" then
            if s.mouse == nil then s.mouse = true end
        end
        if name == "OnMouseWheel" and s.wheel == nil then s.wheel = true end
    end
end
function Object.HookScript(o, name, fn)
    local s = o[0]
    s.scripts = s.scripts or {}
    s.scripts[name] = s.scripts[name] or {}
    tinsert(s.scripts[name], fn)
    if name == "OnUpdate" then E.updaters[s] = true end
end
E.updaters = {}

---------------------------------------------------------------------------
-- Region
---------------------------------------------------------------------------
local function AsState(rel, what)
    if rel == nil then return nil end
    if type(rel) == "string" then
        local g = _G[rel]
        if type(g) ~= "table" or not g[0] then error(what .. "(): Couldn't find region named '" .. rel .. "'", 3) end
        return g[0]
    end
    if type(rel) ~= "table" or type(rel[0]) ~= "table" then error(what .. "(): expected a region", 3) end
    return rel[0]
end
E.AsState = AsState

function Region.SetPoint(o, point, a, b, c, d)
    local s = o[0]
    point = type(point) == "string" and point:upper()
    if not XSIDE[point] then error("SetPoint(): Invalid region point " .. tostring(point), 2) end
    local rel, relPoint, x, y = s.parent, nil, 0, 0
    if type(a) == "number" then
        x, y = a, b
    elseif a ~= nil or b ~= nil then
        if type(a) == "string" and s.parent and a:lower():sub(1, 7) == "$parent" then a = #a == 7 and s.parent.o or (s.parent.name or "") .. a:sub(8) end
        if a ~= nil then rel = AsState(a, "SetPoint") else rel = nil end
        if type(b) == "string" then
            relPoint, x, y = b:upper(), c, d
            if not XSIDE[relPoint] then error("SetPoint(): Unknown region point " .. b, 2) end
        else
            x, y = b, c
        end
        if a == nil then rel = E.root end
    end
    if rel == s then error("SetPoint(): trying to anchor to itself", 2) end
    local p = { point = point, rel = rel, relPoint = relPoint or point, x = tonumber(x) or 0, y = tonumber(y) or 0 }
    if E.tracing then p.src, p.xi = E.Where(3), type(a) == "number" and 1 or type(b) == "string" and 3 or (a ~= nil or b ~= nil) and 2 or 1 end
    for i, old in ipairs(s.points) do
        if old.point == point then s.points[i] = p; Layout() return end
    end
    s.points[#s.points + 1] = p
    Layout()
end
function Region.SetAllPoints(o, rel)
    local s = o[0]
    local r = rel and rel ~= true and AsState(rel, "SetAllPoints") or s.parent      -- true, as some addons pass, means the parent
    s.points = { { point = "TOPLEFT", rel = r, relPoint = "TOPLEFT", x = 0, y = 0 },
        { point = "BOTTOMRIGHT", rel = r, relPoint = "BOTTOMRIGHT", x = 0, y = 0 } }
    if E.tracing then s.points[1].src = E.Where(3); s.points[2].src = s.points[1].src end
    Layout()
end
function Region.ClearAllPoints(o) o[0].points = {}; Layout() end
function Region.ClearPoint(o, point)
    for i, p in ipairs(o[0].points) do if p.point == point then tremove(o[0].points, i) break end end
    Layout()
end
function Region.ClearPointsOffset(o) for _, p in ipairs(o[0].points) do p.x, p.y = 0, 0 end Layout() end
function Region.AdjustPointsOffset(o, x, y) for _, p in ipairs(o[0].points) do p.x, p.y = p.x + x, p.y + y end Layout() end
function Region.GetNumPoints(o) return #o[0].points end
function Region.GetPoint(o, i)
    local p
    if type(i) == "string" then return o:GetPointByName(i) end
    p = o[0].points[i or 1]
    if p then return p.point, p.rel and p.rel.o or nil, p.relPoint, p.x, p.y end
end
function Region.GetPointByName(o, name)
    for i, p in ipairs(o[0].points) do if p.point == name then return o:GetPoint(i) end end
end
function Region.SetSize(o, w, h)
    local s = o[0]
    w, h = tonumber(w) or 0, tonumber(h) or tonumber(w) or 0
    At(s, "w"); At(s, "h")
    if s.w ~= w or s.h ~= h then s.w, s.h = w, h; Layout() end
end
function Region.SetWidth(o, w) local s = o[0]; At(s, "w"); w = tonumber(w) or 0; if s.w ~= w then s.w = w; Layout() end end
function Region.SetHeight(o, h) local s = o[0]; At(s, "h"); h = tonumber(h) or 0; if s.h ~= h then s.h = h; Layout() end end
function Region.GetWidth(o, ignoreRect)
    local s = o[0]
    if s.w ~= 0 and (ignoreRect or #s.points < 2) then return s.w end
    local l, _, r = Rect(s)
    if l then return (r - l) / EffScale(s) end
    if s.kind == "FontString" and s.w == 0 then return (TextSize(s, 0)) end
    return s.w
end
function Region.GetHeight(o, ignoreRect)
    local s = o[0]
    if s.h ~= 0 and (ignoreRect or #s.points < 2) then return s.h end
    local l, t, _, b = Rect(s)
    if l then return (t - b) / EffScale(s) end
    if s.kind == "FontString" and s.h == 0 then local _, h = TextSize(s, s.w); return h end
    return s.h
end
function Region.GetSize(o, ...) return o:GetWidth(...), o:GetHeight(...) end
function Region.GetLeft(o) local s = o[0]; local l = Rect(s); return l and l / EffScale(s) end
function Region.GetTop(o) local s = o[0]; local l, t = Rect(s); return l and t / EffScale(s) end
function Region.GetRight(o) local s = o[0]; local l, _, r = Rect(s); return l and r / EffScale(s) end
function Region.GetBottom(o) local s = o[0]; local l, _, _, b = Rect(s); return l and b / EffScale(s) end
function Region.GetCenter(o)
    local s = o[0]
    local l, t, r, b = Rect(s)
    if l then local es = EffScale(s); return (l + r) / 2 / es, (t + b) / 2 / es end
end
function Region.GetRect(o)
    local s = o[0]
    local l, t, r, b = Rect(s)
    if l then local es = EffScale(s); return l / es, b / es, (r - l) / es, (t - b) / es end
end
function Region.GetScaledRect(o)
    local l, t, r, b = Rect(o[0])
    if l then return l, b, r - l, t - b end
end
function Region.IsRectValid(o) return Rect(o[0]) ~= nil end
function Region.IsAnchoringRestricted() return false end
function Region.IsAnchoringSecret() return false end
function Region.IsProtected() return false, false end
function Region.CanChangeProtectedState() return true end
function Region.Show(o) SetShown(o[0], true) end
function Region.Hide(o) SetShown(o[0], false) end
function Region.SetShown(o, on) SetShown(o[0], on) end
function Region.IsShown(o) return o[0].shown end
function Region.IsVisible(o) return Visible(o[0]) end
function Region.SetAlpha(o, a) At(o[0], "alpha"); o[0].alpha = max(0, min(1, tonumber(a) or 1)); Paint() end
function Region.GetAlpha(o) return o[0].alpha end
function Region.SetAlphaFromBoolean(o, on, t, f) o:SetAlpha(on and (t or 1) or (f or 0)) end
function Region.SetScale(o, v)
    if type(v) ~= "number" or v <= 0 then error("SetScale(): Scale must be > 0", 2) end
    o[0].scale = v; Layout()
end
function Region.GetScale(o) return o[0].scale end
function Region.GetEffectiveScale(o) return EffScale(o[0]) end
function Region.SetIgnoreParentScale(o, v) o[0].ignoreParentScale = v; Layout() end
function Region.IsIgnoringParentScale(o) return o[0].ignoreParentScale or false end
function Region.SetIgnoreParentAlpha(o, v) o[0].ignoreParentAlpha = v; Paint() end
function Region.IsIgnoringParentAlpha(o) return o[0].ignoreParentAlpha or false end
function Region.GetEffectiveAlpha(o)
    local s, a = o[0], 1
    while s do a = a * s.alpha; if s.ignoreParentAlpha then break end s = s.parent end
    return a
end
function Region.SetDrawLayer(o, layer, sub) local s = o[0]; s.layer, s.sub = (layer or "ARTWORK"):upper(), sub or 0; Paint() end
function Region.GetDrawLayer(o) return o[0].layer, o[0].sub or 0 end
function Region.SetVertexColor(o, r, g, b, a)
    if type(r) == "table" then r, g, b, a = r.r, r.g, r.b, r.a end
    At(o[0], "vc")
    o[0].vc = { r or 1, g or 1, b or 1, a or 1 }; Paint()
end
function Region.GetVertexColor(o) local v = o[0].vc; if v then return v[1], v[2], v[3], v[4] end return 1, 1, 1, 1 end
function Region.EnableMouse(o, on) o[0].mouse = on and true or false; o[0].mouseMotion = o[0].mouse end
function Region.IsMouseEnabled(o) return o[0].mouse or false end
function Region.SetMouseClickEnabled(o, on) o[0].mouse = on and true or false end
function Region.IsMouseClickEnabled(o) return o[0].mouse or false end
function Region.SetMouseMotionEnabled(o, on) o[0].mouseMotion = on and true or false end
function Region.IsMouseMotionEnabled(o) return o[0].mouseMotion or false end
function Region.EnableMouseWheel(o, on) o[0].wheel = on and true or false end
function Region.IsMouseWheelEnabled(o) return o[0].wheel or false end
function Region.IsMouseOver(o, top, bottom, left, right)
    local s = o[0]
    local l, t, r, b = Rect(s)
    if not l then return false end
    local es = EffScale(s)
    local x, y = E.mouse.x, E.mouse.y
    return x >= l + (left or 0) * es and x <= r + (right or 0) * es and y <= t + (top or 0) * es and y >= b + (bottom or 0) * es
end
function Region.IsMouseMotionFocus(o) return E.hover == o[0] end
function Region.GetSourceLocation() return "" end
function Region.CreateAnimationGroup(o, name, template)
    local g, gs = New("AnimationGroup", name, o[0])
    gs.parent, gs.anims, gs.looping = o[0], {}, "NONE"
    if template then E.Inherit(g, template); E.Finish(g) end
    return g
end
function Region.GetAnimationGroups(o) end
function Region.StopAnimating() end
function Region.SetParent(o, p)
    local s = o[0]
    local ps = p and AsState(p, "SetParent") or nil
    if s.parent == ps then return end
    local was = Visible(s)
    local list = s.parent and (s.isFrame and s.parent.children or s.parent.regions)
    if list then for i, c in ipairs(list) do if c == s then tremove(list, i) break end end end
    s.parent = ps
    if s.isFrame then E.orphans[s] = not ps or nil end
    if ps then
        local into = s.isFrame and ps.children or ps.regions
        into[#into + 1] = s
        if s.isFrame and not s.fixedLevel then E.ShiftLevel(s, ps.level + 1 - s.level) end
    end
    Layout()
    local now = Visible(s)
    if s.isFrame and was ~= now then ShowTree(s, now and "OnShow" or "OnHide") end
end

---------------------------------------------------------------------------
-- Textures
---------------------------------------------------------------------------
local function Tex(s, key) s.tex = key; Paint() end
function TextureBase.SetTexture(o, file, wrapH, wrapV, filter)
    local s = o[0]
    s.atlas, s.color, s.gradient = nil, nil, s.gradient
    if s.atlasUV then s.uv, s.atlasUV = nil, nil end
    if file == nil or file == "" then s.file = nil; Tex(s, nil) return true end
    if type(file) == "table" then file = file.o and nil or nil end
    s.file = file
    local key = HOST.texture(file)
    if not key and file then HOST.log("missing", "texture " .. tostring(file)) end
    s.wrapH = (wrapH == true or wrapH == "REPEAT" or wrapH == "MIRROR")
    s.wrapV = (wrapV == true or wrapV == "REPEAT" or wrapV == "MIRROR")
    Tex(s, key or "missing")
    return key ~= nil
end
function TextureBase.GetTexture(o) local s = o[0]; if s.color then return nil end return s.file end
TextureBase.GetTextureFilePath = TextureBase.GetTexture
function TextureBase.GetTextureFileID(o) local f = o[0].file; return type(f) == "number" and f or (HOST.fileid(f)) end
function TextureBase.SetColorTexture(o, r, g, b, a)
    local s = o[0]
    if type(r) == "table" then r, g, b, a = r.r, r.g, r.b, r.a end
    s.atlas, s.file, s.atlasUV = nil, nil, nil
    At(s, "color")
    s.color = { tonumber(r) or 0, tonumber(g) or 0, tonumber(b) or 0, tonumber(a) or 1 }
    Tex(s, "white")
end
function TextureBase.SetAtlas(o, name, useSize, filter, resetCoords)
    local s = o[0]
    s.color, s.file = nil, nil
    if name == nil or name == "" then s.atlas = nil; Tex(s, nil) return end
    local w, h = HOST.atlas(name)
    s.atlas = name
    if not w then
        HOST.log("missing", "atlas " .. tostring(name))
        Tex(s, "missing")
        return false
    end
    if resetCoords then s.uv = nil end
    s.tileH, s.tileV = s.tileH or name:sub(1, 1) == "_", s.tileV or name:sub(1, 1) == "!"
    s.natW, s.natH = w, h
    Tex(s, "t" .. name)
    if useSize then o:SetSize(w, h) end
    return true
end
function TextureBase.GetAtlas(o) return o[0].atlas end
function TextureBase.SetTexCoord(o, a, b, c, d, e, f, g, h)
    if type(a) ~= "number" then return end
    if e then o[0].uv = { a, b, c, d, e, f, g, h }           -- UL, LL, UR, LR
    else o[0].uv = { a, c, a, d, b, c, b, d } end
    Paint()
end
function TextureBase.GetTexCoord(o) if o[0].uv then return unpack(o[0].uv) end return 0, 0, 0, 1, 1, 0, 1, 1 end
function TextureBase.ResetTexCoord(o) o[0].uv = nil; Paint() end
function TextureBase.SetHorizTile(o, on) o[0].tileH = on and true or false; Paint() end
function TextureBase.SetVertTile(o, on) o[0].tileV = on and true or false; Paint() end
function TextureBase.GetHorizTile(o) return o[0].tileH or false end
function TextureBase.GetVertTile(o) return o[0].tileV or false end
function TextureBase.SetBlendMode(o, m) o[0].blend = m; Paint() end
function TextureBase.GetBlendMode(o) return o[0].blend or "BLEND" end
function TextureBase.SetDesaturated(o, on) o[0].desat = on and 1 or 0; Paint() return true end
function TextureBase.IsDesaturated(o) return (o[0].desat or 0) > 0 end
function TextureBase.SetDesaturation(o, v) o[0].desat = v; Paint() end
function TextureBase.GetDesaturation(o) return o[0].desat or 0 end
function TextureBase.SetRotation(o, r) o[0].rot = r; Paint() end
function TextureBase.GetRotation(o) return o[0].rot or 0 end
function TextureBase.SetGradient(o, dir, a, b)
    o[0].gradient = { dir, { a.r, a.g, a.b, a.a or 1 }, { b.r, b.g, b.b, b.a or 1 } }; Paint()
end
function TextureBase.SetSnapToPixelGrid() end
function TextureBase.IsSnappingToPixelGrid() return true end
function TextureBase.SetTexelSnappingBias() end
function TextureBase.GetTexelSnappingBias() return 0 end
function TextureBase.AddMaskTexture(o, m) local s = o[0]; s.masks = s.masks or {}; tinsert(s.masks, m[0]); Paint() end
function TextureBase.RemoveMaskTexture(o, m)
    for i, x in ipairs(o[0].masks or {}) do if x == m[0] then tremove(o[0].masks, i) break end end Paint()
end
function TextureBase.GetNumMaskTextures(o) return #(o[0].masks or {}) end
function TextureBase.GetMaskTexture(o, i) local m = (o[0].masks or {})[i]; return m and m.o end
function TextureBase.SetMask(o, file) o[0].maskKey = file and HOST.texture(file) or nil; Paint() end
function TextureBase.SetVertexOffset() end
function TextureBase.ClearVertexOffsets() end
function TextureBase.SetTextureSliceMargins(o, l, t, r, b) o[0].slice = { l, t, r, b }; Paint() end
function TextureBase.ClearTextureSlice(o) o[0].slice = nil; Paint() end
function TextureBase.SetTextureSliceMode(o, m) o[0].sliceMode = m end
function TextureBase.IsObjectLoaded() return true end
function TextureBase.SetPortrait() end
-- (point, x, y) measures from the parent
function Line.SetStartPoint(o, p, rel, x, y) if type(rel) == "number" then rel, x, y = nil, rel, x end o[0].p1 = { p, rel and AsState(rel, "SetStartPoint") or o[0].parent, x or 0, y or 0 }; Paint() end
function Line.SetEndPoint(o, p, rel, x, y) if type(rel) == "number" then rel, x, y = nil, rel, x end o[0].p2 = { p, rel and AsState(rel, "SetEndPoint") or o[0].parent, x or 0, y or 0 }; Paint() end
function Line.SetThickness(o, t) o[0].thickness = t; Paint() end
function Line.GetThickness(o) return o[0].thickness or 1 end

---------------------------------------------------------------------------
-- Fonts and text
---------------------------------------------------------------------------
-- A font property: the object's own value, else its font object's.
local function FP(s, key)
    while s do
        local v = s[key]
        if v ~= nil then return v end
        s = s.fontObject
    end
end
E.FP = FP

local function Dirty(s) if s.kind == "FontString" or s.kind == "Font" then Layout() else Paint() end end

function FontAPI.SetFont(o, path, size, flags)
    local s = o[0]
    if type(path) ~= "string" or not tonumber(size) then error("Usage: SetFont(\"font\", size, \"flags\")", 2) end
    if tonumber(size) <= 0 then return false end
    if not HOST.fontok(path) then HOST.log("missing", "font " .. path) return false end
    At(s, "font")
    s.font, s.size, s.flags = path, tonumber(size), flags or ""
    Dirty(s)
    return true
end
function FontAPI.GetFont(o) local s = o[0]; return FP(s, "font"), FP(s, "size") or 0, FP(s, "flags") or "" end
function FontAPI.SetFontHeight(o, h) o[0].size = h; Dirty(o[0]) end
function FontAPI.GetFontHeight(o) return FP(o[0], "size") or 0 end
function FontAPI.SetTextHeight(o, h) o[0].size = h; Dirty(o[0]) end
function FontAPI.SetFontObject(o, f)
    local s = o[0]
    if type(f) == "string" then f = _G[f] end
    local fs = type(f) == "table" and f[0] or nil
    At(s, "font")
    if s.kind ~= "Font" then
        -- The object only pushes what it defines: the string keeps the rest of what it
        -- had, and a face set with SetFont stays for good.
        if fs then
            for _, k in ipairs({ "tc", "shadow", "shadowOff", "spacing", "jh", "jv" }) do
                if FP(fs, k) ~= nil then s[k] = nil else s[k] = FP(s, k) end
            end
            if s.font == nil and FP(fs, "font") == nil then s.font, s.size, s.flags = FP(s, "font"), FP(s, "size"), FP(s, "flags") end
        end
    end
    s.fontObject = fs
    Dirty(s)
end
function FontAPI.GetFontObjectForAlphabet(o) return o end        -- one face for every script here
function FontAPI.GetFontObject(o) local f = o[0].fontObject; return f and f.o end
function FontAPI.CopyFontObject(o, f)
    if type(f) == "string" then f = _G[f] end
    local s, fs = o[0], f[0]
    for _, k in ipairs({ "font", "size", "flags", "tc", "shadow", "shadowOff", "spacing", "jh", "jv" }) do s[k] = FP(fs, k) end
    Dirty(s)
end
function FontAPI.SetTextColor(o, r, g, b, a)
    if type(r) == "table" then r, g, b, a = r.r, r.g, r.b, r.a end
    At(o[0], "tc")
    o[0].tc = { tonumber(r) or 1, tonumber(g) or 1, tonumber(b) or 1, tonumber(a) or 1 }; Paint()
end
function FontAPI.GetTextColor(o) local c = FP(o[0], "tc"); if c then return c[1], c[2], c[3], c[4] end return 1, 1, 1, 1 end
function FontAPI.SetShadowColor(o, r, g, b, a) o[0].shadow = { r or 0, g or 0, b or 0, a or 1 }; Paint() end
function FontAPI.GetShadowColor(o) local c = FP(o[0], "shadow"); if c then return unpack(c) end return 0, 0, 0, 0 end
function FontAPI.SetShadowOffset(o, x, y) o[0].shadowOff = { x or 0, y or 0 }; Paint() end
function FontAPI.GetShadowOffset(o) local c = FP(o[0], "shadowOff"); if c then return c[1], c[2] end return 0, 0 end
function FontAPI.SetSpacing(o, v) o[0].spacing = v; Dirty(o[0]) end
function FontAPI.GetSpacing(o) return FP(o[0], "spacing") or 0 end
function FontAPI.SetJustifyH(o, j) At(o[0], "jh"); o[0].jh = j; Paint() end
function FontAPI.GetJustifyH(o) return FP(o[0], "jh") or "CENTER" end
function FontAPI.SetJustifyV(o, j) o[0].jv = j; Paint() end
function FontAPI.GetJustifyV(o) return FP(o[0], "jv") or "MIDDLE" end
function FontAPI.SetIndentedWordWrap(o, v) o[0].indented = v end
function FontAPI.GetIndentedWordWrap(o) return o[0].indented or false end
function Font.SetAlpha(o, a) o[0].alpha = a end

-- Layout of a string at a width (0 = no limit): json, width, height, lines, truncated, natural width
local function LayoutText(s, width)
    local text = s.text
    local font, size = FP(s, "font"), FP(s, "size")
    if not text or text == "" or not font then return "[]", 0, 0, 0, false, 0 end
    if width < 0 then width = 0 end
    local maxLines = s.maxLines or 0
    if s.wrap == false then maxLines = 0 end
    local spacing = FP(s, "spacing") or 0
    if s.h and s.h > 0 and s.wrap ~= false and width > 0 then
        local fit = max(1, floor((s.h + spacing + 0.5) / (size + spacing)))
        if maxLines == 0 or fit < maxLines then maxLines = fit end
    end
    return HOST.text(font, size, text, floor(width * 1000 + 0.5) / 1000, s.wrap ~= false, maxLines, spacing, FP(s, "jh") or "CENTER", floor(EffScale(s) * E.pixels * 1e6 + 0.5) / 1e6)
end
E.LayoutText = LayoutText
TextSize = function(s, width)
    if s.w ~= 0 and width == 0 then width = s.w end
    local _, w, h = LayoutText(s, width or 0)
    return w, h
end

local function ToText(t)
    if t == nil then return nil end
    if type(t) == "number" then
        if t == floor(t) and abs(t) < 1e15 then return ("%d"):format(t) end
        return tostring(t)
    end
    return tostring(t)
end
function FontString.SetText(o, t)
    local s = o[0]
    t = ToText(t)
    At(s, "text")
    if s.text == t then return end
    if t and t ~= "" and not FP(s, "font") then error("FontString:SetText(): Font not set", 2) end
    s.text = t
    Layout()
end
function FontString.GetText(o) local t = o[0].text; if t == "" then return nil end return t end
function FontString.SetFormattedText(o, f, ...) o:SetText(f:format(...)) end
function FontString.ClearText(o) o:SetText("") end
function FontString.SetTextToFit(o, t) o:SetText(t) end
function FontString.GetStringWidth(o) local s = o[0]; local w = Rect(s) and s.r - s.l or 0
    local lim = s.w ~= 0 and s.w or (#s.points > 1 and w / EffScale(s) or 0)
    local _, tw = LayoutText(s, lim); return tw end
FontString.GetWrappedWidth = FontString.GetStringWidth
function FontString.GetUnboundedStringWidth(o) local _, _, _, _, _, n = LayoutText(o[0], 0); return n end
function FontString.GetStringHeight(o) local s = o[0]; local w = s.w
    if w == 0 and #s.points > 1 and Rect(s) then w = (s.r - s.l) / EffScale(s) end
    local _, h = TextSize(s, w); return h end
function FontString.GetNumLines(o) local s = o[0]; local w = Rect(s) and #s.points > 1 and (s.r - s.l) / EffScale(s) or s.w
    local _, _, _, n = LayoutText(s, w); return n end
function FontString.GetLineHeight(o) return FP(o[0], "size") or 0 end
function FontString.SetWordWrap(o, on) o[0].wrap = on and true or false; Layout() end
function FontString.CanWordWrap(o) return o[0].wrap ~= false end
function FontString.SetNonSpaceWrap(o, on) o[0].nonSpace = on end
function FontString.CanNonSpaceWrap(o) return o[0].nonSpace or false end
function FontString.SetMaxLines(o, n) o[0].maxLines = n; Layout() end
function FontString.GetMaxLines(o) return o[0].maxLines or 0 end
function FontString.IsTruncated(o)
    local s = o[0]
    local w = Rect(s) and (s.r - s.l) / EffScale(s) or s.w
    local _, _, _, _, t = LayoutText(s, w)
    return t
end
function FontString.SetTextScale(o, v) o[0].scale = v; Layout() end
function FontString.GetTextScale(o) return o[0].scale end
function FontString.SetVertexColor(o, r, g, b, a) o:SetTextColor(r, g, b, a) end
function FontString.GetVertexColor(o) return o:GetTextColor() end

function CreateFont(name)
    if name and rawget(_G, name) and _G[name][0] then return _G[name] end
    local o = New("Font", name)
    if name then rawset(_G, name, o) end
    return o
end
function GetFonts() return {} end

---------------------------------------------------------------------------
-- Frames
---------------------------------------------------------------------------
local STRATA = { WORLD = 0, BACKGROUND = 1, LOW = 2, MEDIUM = 3, HIGH = 4, DIALOG = 5, FULLSCREEN = 6, FULLSCREEN_DIALOG = 7, TOOLTIP = 8, BLIZZARD = 9 }
local function Strata(s)
    while s do
        if s.strata and s.strata ~= "PARENT" then return s.strata end
        s = s.parent
    end
    return "MEDIUM"
end
E.Strata = Strata

local function NewRegion(o, kind, name, layer, template, sub)
    local ps = o[0]
    if type(name) == "string" then name = name:gsub("%$[pP]arent", ps.name or "") end
    local r, s = New(kind, name, ps)
    s.parent, s.layer, s.sub = ps, (layer or "ARTWORK"):upper(), sub or 0
    ps.regions[#ps.regions + 1] = s
    Layout()
    if template then E.Inherit(r, template); E.Finish(r) end
    return r
end
function Frame.CreateTexture(o, name, layer, template, sub) return NewRegion(o, "Texture", name, layer, template, sub) end
function Frame.CreateMaskTexture(o, name, layer, template, sub) return NewRegion(o, "MaskTexture", name, layer, template, sub) end
function Frame.CreateLine(o, name, layer, template, sub) return NewRegion(o, "Line", name, layer, template, sub) end
function Frame.CreateFontString(o, name, layer, template) return NewRegion(o, "FontString", name, layer, template) end
function Frame.GetChildren(o)
    local t = {}
    for i, c in ipairs(o[0].children) do t[i] = c.o end
    return unpack(t)
end
function Frame.GetNumChildren(o) return #o[0].children end
function Frame.GetRegions(o)
    local t = {}
    for i, c in ipairs(o[0].regions) do t[i] = c.o end
    return unpack(t)
end
function Frame.GetNumRegions(o) return #o[0].regions end
function Frame.GetAdditionalRegions() end
function Frame.SetFrameStrata(o, v)
    if not STRATA[v] and v ~= "PARENT" then error("SetFrameStrata(): Unknown frame strata " .. tostring(v), 2) end
    o[0].strata = v; Paint()
end
function Frame.GetFrameStrata(o) return Strata(o[0]) end
function Frame.SetFixedFrameStrata(o, v) o[0].fixedStrata = v end
function Frame.HasFixedFrameStrata(o) return o[0].fixedStrata or false end
function E.ShiftLevel(s, d)
    if d == 0 then return end
    s.level = max(0, s.level + d)
    for _, c in ipairs(s.children) do if not c.fixedLevel then E.ShiftLevel(c, d) end end
end
function Frame.SetFrameLevel(o, l)
    if type(l) ~= "number" or l < 0 then error("SetFrameLevel(): Passed invalid frame level: " .. tostring(l), 2) end
    E.ShiftLevel(o[0], floor(l) - o[0].level); Paint()
end
function Frame.GetFrameLevel(o) return o[0].level end
function Frame.GetRaisedFrameLevel(o) return o[0].level end
function Frame.SetFixedFrameLevel(o, v) o[0].fixedLevel = v end
function Frame.HasFixedFrameLevel(o) return o[0].fixedLevel or false end
function Frame.SetUsingParentLevel(o, on) o[0].fixedLevel = nil; if on and o[0].parent then o:SetFrameLevel(o[0].parent.level) end end
function Frame.IsUsingParentLevel() return false end
local raise = 0
function Frame.Raise(o) raise = raise + 1; o[0].raised = raise; Paint() end
function Frame.Lower(o) raise = raise + 1; o[0].raised = -raise; Paint() end
function Frame.SetToplevel(o, on) o[0].toplevel = on and true or false end
function Frame.IsToplevel(o) return o[0].toplevel or false end
function Frame.SetID(o, id) o[0].userID = id end
function Frame.GetID(o) return o[0].userID or 0 end
function Frame.RegisterEvent(o, ev, cb)
    if type(ev) ~= "string" then error("Usage: RegisterEvent(\"event\")", 2) end
    if E.knownEvents and not E.knownEvents[ev] then
        if E.tracing then HOST.log("missing", "event " .. ev .. " is not in Blizzard's event list   (" .. (E.Where(3)[1] or "?") .. ")") end
    end
    local s = o[0]; s.events = s.events or {}; s.events[ev] = true; E.listeners[s] = true
    return true
end
function Frame.RegisterUnitEvent(o, ev) return pcall(o.RegisterEvent, o, ev) end
function Frame.RegisterEventCallback() end
function Frame.UnregisterEvent(o, ev) if o[0].events then o[0].events[ev] = nil end return true end
function Frame.UnregisterAllEvents(o) o[0].events = nil; E.listeners[o[0]] = nil end
function Frame.RegisterAllEvents(o) o[0].allEvents = true; E.listeners[o[0]] = true end
function Frame.IsEventRegistered(o, ev) return o[0].events and o[0].events[ev] or false end
E.listeners = {}
function Frame.SetMovable(o, on) o[0].movable = on and true or false end
function Frame.IsMovable(o) return o[0].movable or false end
function Frame.SetResizable(o, on) o[0].resizable = on and true or false end
function Frame.IsResizable(o) return o[0].resizable or false end
function Frame.SetResizeBounds(o, a, b, c, d) o[0].bounds = { a, b, c, d } end
function Frame.GetResizeBounds(o) if o[0].bounds then return unpack(o[0].bounds) end return 0, 0, 0, 0 end
function Frame.SetUserPlaced(o, on) o[0].userPlaced = on end
function Frame.IsUserPlaced(o) return o[0].userPlaced or false end
function Frame.SetDontSavePosition() end
function Frame.GetDontSavePosition() return false end
function Frame.SetClampedToScreen(o, on) o[0].clamped = on and true or false; Layout() end
function Frame.IsClampedToScreen(o) return o[0].clamped or false end
function Frame.SetClampRectInsets(o, l, r, t, b) o[0].clampInsets = { l, r, t, b }; Layout() end
function Frame.GetClampRectInsets(o) if o[0].clampInsets then return unpack(o[0].clampInsets) end return 0, 0, 0, 0 end
function Frame.SetHitRectInsets(o, l, r, t, b) o[0].hit = { l, r, t, b } end
function Frame.GetHitRectInsets(o) if o[0].hit then return unpack(o[0].hit) end return 0, 0, 0, 0 end
function Frame.SetClipsChildren(o, on) o[0].clips = on and true or false; Paint() end
function Frame.DoesClipChildren(o) return o[0].clips or false end
function Frame.RegisterForDrag(o, ...)
    o[0].drag = {}
    for i = 1, select("#", ...) do local b = select(i, ...); if b then o[0].drag[b] = true end end
end
function Frame.EnableKeyboard(o, on) o[0].keyboard = on and true or false end
function Frame.IsKeyboardEnabled(o) return o[0].keyboard or false end
function Frame.SetPropagateKeyboardInput(o, on) o[0].propagate = on end
function Frame.GetPropagateKeyboardInput(o) return o[0].propagate or false end
function Frame.StartMoving(o) local s = o[0]; if not s.movable then error("Frame is not movable", 2) end E.StartMove(s) end
function Frame.StartSizing(o, point) local s = o[0]; if not s.resizable then error("Frame is not resizable", 2) end E.StartSize(s, point or "BOTTOMRIGHT") end
function Frame.StopMovingOrSizing(o) if E.moving and E.moving.s == o[0] then E.moving = nil end end
function Frame.IsMoving(o) return E.moving and E.moving.s == o[0] or false end
function Frame.SetAttribute(o, k, v)
    local s = o[0]; s.attrs = s.attrs or {}; s.attrs[k] = v
    Fire(s, "OnAttributeChanged", k, v)
end
Frame.SetAttributeNoHandler = function(o, k, v) o[0].attrs = o[0].attrs or {}; o[0].attrs[k] = v end
function Frame.GetAttribute(o, a, b, c)
    local t = o[0].attrs or {}
    if b == nil and c == nil then return t[a] end
    local v = t[(a or "") .. b .. (c or "")]
    if v ~= nil then return v end
    v = t["*" .. b .. (c or "")]; if v ~= nil then return v end
    v = t[(a or "") .. b .. "*"]; if v ~= nil then return v end
    v = t["*" .. b .. "*"]; if v ~= nil then return v end
    return t[b]
end
function Frame.ExecuteAttribute() end
function Frame.GetBoundsRect(o)
    local l, b, w, h = o:GetRect()
    for _, list in ipairs({ o[0].children, o[0].regions }) do
        for _, c in ipairs(list) do
            if c.shown then
                local cl, cb, cw, ch = c.o:GetRect()
                if cl and l then
                    local r, t = max(l + w, cl + cw), max(b + h, cb + ch)
                    l, b = min(l, cl), min(b, cb)
                    w, h = r - l, t - b
                end
            end
        end
    end
    return l, b, w, h
end
function Frame.SetFlattensRenderLayers() end
function Frame.SetDrawLayerEnabled(o, layer, on) o[0].layersOff = o[0].layersOff or {}; o[0].layersOff[layer:upper()] = not on; Paint() end
function Frame.EnableDrawLayer(o, layer) o:SetDrawLayerEnabled(layer, true) end
function Frame.DisableDrawLayer(o, layer) o:SetDrawLayerEnabled(layer, false) end
function Frame.LockHighlight(o) o[0].hlLock = true; Paint() end
function Frame.UnlockHighlight(o) o[0].hlLock = nil; Paint() end
function Frame.SetHighlightLocked(o, on) o[0].hlLock = on and true or nil; Paint() end
function Frame.IsHighlightLocked(o) return o[0].hlLock or false end
function Frame.CanChangeAttribute() return true end
function Frame.SetWindow() end
function Frame.GetWindow() end

function E.SetFocus(s)
    if E.focus == s then return end
    local old = E.focus
    E.focus = s
    Paint()
    if old then old.sel = nil; Fire(old, "OnEditFocusLost") end
    if s and E.focus == s then s.blink = 0; Fire(s, "OnEditFocusGained") end
end

---------------------------------------------------------------------------
-- Buttons
---------------------------------------------------------------------------
local function ButtonTexture(o, slot, file, layer, blend)
    local s = o[0]
    if type(file) == "table" and file[0] then       -- an existing texture object
        s[slot] = file[0]
        file[0].buttonSlot = slot
        file[0].layer = layer
        if file[0].parent ~= s then file:SetParent(o) end
        Paint()
        return
    end
    if not s[slot] then
        if file == nil then return end
        local t = o:CreateTexture(nil, layer)
        t:SetAllPoints(o)
        s[slot] = t[0]
        t[0].buttonSlot = slot
    end
    if blend then s[slot].o:SetBlendMode(blend) end
    if type(file) == "string" and not file:find("[\\/]") and HOST.atlas(file) and not HOST.texture(file) then s[slot].o:SetAtlas(file)
    else s[slot].o:SetTexture(file) end
end
for slot, layer in pairs({ Normal = "ARTWORK", Pushed = "ARTWORK", Disabled = "ARTWORK", Highlight = "HIGHLIGHT" }) do
    local key = "tex" .. slot
    Button["Set" .. slot .. "Texture"] = function(o, file, blend) ButtonTexture(o, key, file, layer, slot == "Highlight" and (blend or "ADD") or nil) end
    Button["Get" .. slot .. "Texture"] = function(o) local t = o[0][key]; return t and t.o end
    Button["Clear" .. slot .. "Texture"] = function(o) local t = o[0][key]; if t then t.o:SetTexture(nil) end end
    Button["Set" .. slot .. "Atlas"] = function(o, atlas, blend)
        if not o[0][key] then ButtonTexture(o, key, "Interface\\Buttons\\WHITE8X8", layer, slot == "Highlight" and (blend or "ADD") or nil) end
        o[0][key].o:SetAtlas(atlas)
        if blend then o[0][key].o:SetBlendMode(blend) end
    end
end
for slot in pairs({ Checked = 1, DisabledChecked = 1 }) do
    local key = "tex" .. slot
    CheckButton["Set" .. slot .. "Texture"] = function(o, file) ButtonTexture(o, key, file, "ARTWORK"); if o[0][key] then o[0][key].sub = 1 end end
    CheckButton["Get" .. slot .. "Texture"] = function(o) local t = o[0][key]; return t and t.o end
end
function CheckButton.SetChecked(o, v) o[0].checked = (v and v ~= 0) and true or false; Paint() end
function CheckButton.GetChecked(o) return o[0].checked or false end

local function ButtonFont(s)
    local f = s.disabled and s.fontDisabled or (not s.disabled and (s.hovered or s.hlLock) and s.fontHighlight) or s.fontNormal
    local fs = s.fs
    if fs and f and fs.buttonFont ~= f then
        fs.buttonFont = f
        fs.o:SetFontObject(f.o)
    end
end
E.ButtonFont = ButtonFont
function Button.GetFontString(o) local f = o[0].fs; return f and f.o end
function Button.SetFontString(o, fs)
    local s = o[0]
    s.fs = fs and fs[0]
    if fs then
        if fs[0].parent ~= s then fs:SetParent(o) end
        if #fs[0].points == 0 then fs:SetPoint("CENTER") end
        fs[0].buttonText = true
    end
    ButtonFont(s)
end
function Button.CreateFontStringInternal(o)
    local s = o[0]
    if s.fs then return s.fs.o end
    local fs = o:CreateFontString(nil, "ARTWORK")
    fs:SetPoint("CENTER")
    if s.fontNormal then fs:SetFontObject(s.fontNormal.o) end
    o:SetFontString(fs)
    return fs
end
function Button.SetText(o, t)
    local fs = o:CreateFontStringInternal()
    if not FP(fs[0], "font") then fs:SetFontObject(GameFontNormal) end
    fs:SetText(t)
end
function Button.SetFormattedText(o, f, ...) o:SetText(f:format(...)) end
function Button.GetText(o) local f = o[0].fs; return f and f.o:GetText() end
function Button.GetTextWidth(o) local f = o[0].fs; return f and f.o:GetUnboundedStringWidth() or 0 end
function Button.GetTextHeight(o) local f = o[0].fs; return f and f.o:GetStringHeight() or 0 end
for slot in pairs({ Normal = 1, Highlight = 1, Disabled = 1 }) do
    Button["Set" .. slot .. "FontObject"] = function(o, f)
        if type(f) == "string" then f = _G[f] end
        o[0]["font" .. slot] = f and f[0]
        if o[0].fs then o[0].fs.buttonFont = nil end
        ButtonFont(o[0])
    end
    Button["Get" .. slot .. "FontObject"] = function(o) local f = o[0]["font" .. slot]; return f and f.o end
end
function Button.SetPushedTextOffset(o, x, y) o[0].pushOff = { x, y } end
function Button.GetPushedTextOffset(o) if o[0].pushOff then return unpack(o[0].pushOff) end return 0, 0 end
function Button.SetEnabled(o, on)
    local s = o[0]
    local off = not on
    if (s.disabled or false) == off then return end
    s.disabled = off
    s.pushed = nil
    ButtonFont(s); Paint()
    Fire(s, off and "OnDisable" or "OnEnable")
end
function Button.Enable(o) Button.SetEnabled(o, true) end
function Button.Disable(o) Button.SetEnabled(o, false) end
function Button.IsEnabled(o) return not o[0].disabled end
function Button.SetButtonState(o, state, lock) o[0].pushed = state == "PUSHED" or nil; o[0].pushLock = lock; Paint() end
function Button.GetButtonState(o) local s = o[0]; return s.disabled and "DISABLED" or s.pushed and "PUSHED" or "NORMAL" end
function Button.RegisterForClicks(o, ...)
    o[0].clicks = {}
    for i = 1, select("#", ...) do o[0].clicks[tostring((select(i, ...))):lower()] = true end
end
function Button.RegisterForMouse() end
function Button.SetMotionScriptsWhileDisabled(o, on) o[0].motionDisabled = on end
function Button.GetMotionScriptsWhileDisabled(o) return o[0].motionDisabled or false end
function Button.Click(o, button, down)
    local s = o[0]
    if s.disabled then return end
    button = button or "LeftButton"
    if s.class.name == "CheckButton" then s.checked = not s.checked; Paint() end
    Fire(s, "PreClick", button, down or false)
    Fire(s, "OnClick", button, down or false)
    Fire(s, "PostClick", button, down or false)
end

---------------------------------------------------------------------------
-- Edit boxes
---------------------------------------------------------------------------
for k, v in pairs(FontAPI) do if not EditBox[k] then EditBox[k] = v end end
local function EditText(s)
    if not s.efs then
        local fs = s.o:CreateFontString(nil, "ARTWORK")
        s.efs = fs[0]
        fs[0].jh, fs[0].editText = "LEFT", true
        tremove(s.regions)          -- drawn by hand, and GetRegions shouldn't list it twice
        s.regions[#s.regions + 1] = fs[0]
    end
    return s.efs
end
E.EditText = EditText
local function U8Len(t) local _, n = t:gsub("[^\128-\191]", ""); return n end
local function U8Pos(t, chars)      -- byte length of the first n characters
    local i, n = 1, 0
    while i <= #t and n < chars do
        local b = t:byte(i)
        i = i + (b < 128 and 1 or b < 224 and 2 or b < 240 and 3 or 4)
        n = n + 1
    end
    return i - 1
end
E.U8Len, E.U8Pos = U8Len, U8Pos
local function EditChanged(s, user)
    Layout()
    if s.inChange then return end
    s.inChange = true
    Fire(s, "OnTextChanged", user or false)
    s.inChange = nil
end
function EditBox.SetText(o, t)
    local s = o[0]
    t = ToText(t) or ""
    if s.maxLetters and s.maxLetters > 0 and U8Len(t) > s.maxLetters then t = t:sub(1, U8Pos(t, s.maxLetters)) end
    s.sel, s.cursor = nil, #t
    s.value = t
    Fire(s, "OnTextSet")
    s.pendingChange = true          -- the client reports it on the next frame
    Layout()
end
E.EditChanged = EditChanged
function EditBox.GetText(o) return o[0].value or "" end
EditBox.GetDisplayText = EditBox.GetText
function EditBox.GetInputLanguage() return "ROMAN" end
function EditBox.GetNumber(o) return tonumber(o[0].value) or 0 end
function EditBox.SetNumber(o, n) o:SetText(n) end
function EditBox.SetNumeric(o, on) o[0].numeric = on and true or false end
function EditBox.IsNumeric(o) return o[0].numeric or false end
function EditBox.SetMaxLetters(o, n) o[0].maxLetters = n end
function EditBox.GetMaxLetters(o) return o[0].maxLetters or 0 end
function EditBox.SetMaxBytes(o, n) o[0].maxBytes = n end
function EditBox.GetMaxBytes(o) return o[0].maxBytes or 0 end
function EditBox.GetNumLetters(o) return U8Len(o[0].value or "") end
function EditBox.SetAutoFocus(o, on) o[0].autoFocus = on and true or false end
function EditBox.IsAutoFocus(o) return o[0].autoFocus ~= false end
function EditBox.SetMultiLine(o, on) o[0].multi = on and true or false; Layout() end
function EditBox.IsMultiLine(o) return o[0].multi or false end
function EditBox.SetPassword(o, on) o[0].password = on end
function EditBox.SetTextInsets(o, l, r, t, b) o[0].insets = { l or 0, r or 0, t or 0, b or 0 }; Layout() end
function EditBox.GetTextInsets(o) if o[0].insets then return unpack(o[0].insets) end return 0, 0, 0, 0 end
function EditBox.SetFocus(o) E.SetFocus(o[0]) end
function EditBox.ClearFocus(o) if E.focus == o[0] then E.SetFocus(nil) end end
function EditBox.HasFocus(o) return E.focus == o[0] end
function EditBox.HighlightText(o, a, b)
    local s = o[0]
    local n = #(s.value or "")
    a, b = a or 0, b or n
    if b < 0 or b > n then b = n end
    s.sel = a ~= b and { a, b } or nil
    if a ~= b then s.cursor = b end
    Paint()
end
function EditBox.ClearHighlightText(o) o[0].sel = nil; Paint() end
function EditBox.SetCursorPosition(o, p) o[0].cursor = max(0, min(p, #(o[0].value or ""))); o[0].sel = nil; Paint() end
function EditBox.GetCursorPosition(o) return o[0].cursor or 0 end
function EditBox.GetUTF8CursorPosition(o) return U8Len((o[0].value or ""):sub(1, o[0].cursor or 0)) end
function EditBox.Insert(o, t) E.TypeInto(o[0], t, false) end
function EditBox.AddHistoryLine() end
function EditBox.SetHistoryLines() end
function EditBox.SetAltArrowKeyMode() end
function EditBox.SetCountInvisibleLetters() end
function EditBox.SetBlinkSpeed() end
function EditBox.Enable(o) o[0].disabled = nil end
function EditBox.Disable(o) o[0].disabled = true; o:ClearFocus() end
function EditBox.SetEnabled(o, on) if on then EditBox.Enable(o) else EditBox.Disable(o) end end      -- some of Blizzard's put their own Enable on top
function EditBox.IsEnabled(o) return not o[0].disabled end
function EditBox.GetFontString(o) return EditText(o[0]).o end
function E.TypeInto(s, t, user)
    local v = s.value or ""
    if s.numeric then t = t:gsub("[^%d]", "") end
    if not s.multi then t = t:gsub("[\r\n]", "") end
    local a, b = s.cursor or #v, s.cursor or #v
    if s.sel then a, b = min(s.sel[1], s.sel[2]), max(s.sel[1], s.sel[2]) end
    local new = v:sub(1, a) .. t .. v:sub(b + 1)
    if s.maxLetters and s.maxLetters > 0 and U8Len(new) > s.maxLetters then
        local room = s.maxLetters - (U8Len(v) - U8Len(v:sub(a + 1, b)))
        t = t:sub(1, U8Pos(t, max(0, room)))
        new = v:sub(1, a) .. t .. v:sub(b + 1)
    end
    s.value, s.cursor, s.sel, s.blink = new, a + #t, nil, 0
    if user then for c in t:gmatch("[%z\1-\127\194-\244][\128-\191]*") do Fire(s, "OnChar", c) end end
    EditChanged(s, user)
end

---------------------------------------------------------------------------
-- Sliders and bars
---------------------------------------------------------------------------
function Slider.SetMinMaxValues(o, a, b)
    local s = o[0]; s.min, s.max = a, b
    Fire(s, "OnMinMaxChanged", a, b)
    if s.value then o:SetValue(max(a, min(b, s.value))) end
    Paint()
end
function Slider.GetMinMaxValues(o) return o[0].min or 0, o[0].max or 0 end
function Slider.SetValue(o, v, user)
    local s = o[0]
    v = tonumber(v) or 0
    if s.min then v = max(s.min, min(s.max, v)) end
    if s.step and s.step > 0 and (user == true and s.obey) then v = (s.min or 0) + floor((v - (s.min or 0)) / s.step + 0.5) * s.step end
    if s.value == v then return end
    s.value = v
    Layout()
    Fire(s, "OnValueChanged", v, user == true)
end
function Slider.GetValue(o) return o[0].value or 0 end
function Slider.SetValueStep(o, v) o[0].step = v end
function Slider.GetValueStep(o) return o[0].step or 0 end
function Slider.SetStepsPerPage(o, v) o[0].page = v end
function Slider.GetStepsPerPage(o) return o[0].page or 0 end
function Slider.SetObeyStepOnDrag(o, v) o[0].obey = v end
function Slider.GetObeyStepOnDrag(o) return o[0].obey or false end
function Slider.SetOrientation(o, v) o[0].orient = v; Paint() end
function Slider.GetOrientation(o) return o[0].orient or "VERTICAL" end
function Slider.SetThumbTexture(o, file, layer)
    local s = o[0]
    if type(file) == "table" and file[0] then s.thumb = file[0]; file[0].thumbOf = s; return end
    if not s.thumb then s.thumb = o:CreateTexture(nil, layer or "OVERLAY")[0]; s.thumb.thumbOf = s end
    s.thumb.o:SetTexture(file)
end
function Slider.GetThumbTexture(o) return o[0].thumb and o[0].thumb.o end
function Slider.IsDraggingThumb(o) return E.sliding == o[0] end
function Slider.Enable(o) o[0].disabled = nil; Fire(o[0], "OnEnable") end
function Slider.Disable(o) o[0].disabled = true; Fire(o[0], "OnDisable") end
function Slider.SetEnabled(o, on) if on then Slider.Enable(o) else Slider.Disable(o) end end
function Slider.IsEnabled(o) return not o[0].disabled end
-- The thumb sits along the track at the value; its size is its own.
function E.PlaceThumb(s)
    local t = s.thumb
    if not t then return end
    local lo, hi = s.min or 0, s.max or 0
    local f = hi > lo and ((s.value or lo) - lo) / (hi - lo) or 0
    local l, tp, r, b = Rect(s)
    if not l then return end
    local es = EffScale(s)
    if (s.orient or "VERTICAL") == "VERTICAL" then
        t.points = { { point = "TOP", rel = s, relPoint = "TOP", x = 0, y = -f * max(0, (tp - b) / es - t.h) } }
    else
        t.points = { { point = "LEFT", rel = s, relPoint = "LEFT", x = f * max(0, (r - l) / es - t.w), y = 0 } }
    end
    t.rv = nil
end
for k, v in pairs({ SetMinMaxValues = 1, GetMinMaxValues = 1, GetValue = 1, SetOrientation = 1 }) do StatusBar[k] = Slider[k] end
function StatusBar.GetOrientation(o) return o[0].orient or "HORIZONTAL" end
function StatusBar.SetValue(o, v) Slider.SetValue(o, v) end
function StatusBar.SetToTargetValue() end
function StatusBar.GetInterpolatedValue(o) return o[0].value or 0 end
function StatusBar.SetStatusBarTexture(o, file)
    local s = o[0]
    if type(file) == "table" and file[0] then s.bar = file[0]; file[0].barOf = s; Paint() return true end
    if not s.bar then s.bar = o:CreateTexture(nil, "ARTWORK")[0]; s.bar.barOf = s end
    if type(file) == "string" and not file:find("[\\/]") and HOST.atlas(file) then s.bar.o:SetAtlas(file) else s.bar.o:SetTexture(file) end
    return true
end
function StatusBar.GetStatusBarTexture(o) return o[0].bar and o[0].bar.o end
function StatusBar.SetStatusBarColor(o, r, g, b, a) if o[0].bar then o[0].bar.o:SetVertexColor(r, g, b, a) end end
function StatusBar.GetStatusBarColor(o) if o[0].bar then return o[0].bar.o:GetVertexColor() end return 1, 1, 1, 1 end
function StatusBar.SetReverseFill(o, on) o[0].reverse = on; Paint() end
function StatusBar.GetReverseFill(o) return o[0].reverse or false end
function StatusBar.SetFillStyle(o, v) o[0].reverse = v == "REVERSE" or nil; Paint() end
function StatusBar.SetRotatesTexture() end
function StatusBar.SetColorFill(o, r, g, b, a) if not o[0].bar then o:SetStatusBarTexture("Interface\\Buttons\\WHITE8X8") end o[0].bar.o:SetColorTexture(r, g, b, a) end

---------------------------------------------------------------------------
-- Scroll frames
---------------------------------------------------------------------------
function ScrollFrame.SetScrollChild(o, c)
    if type(c) == "string" then c = _G[c] end
    local s = o[0]
    if s.scrollChild then s.scrollChild.scrollOf = nil end
    s.scrollChild = c and c[0]
    if c then c[0].scrollOf = s; if c[0].parent ~= s then c:SetParent(o) end end
    Layout()
end
function ScrollFrame.GetScrollChild(o) return o[0].scrollChild and o[0].scrollChild.o end
function ScrollFrame.SetVerticalScroll(o, v)
    v = tonumber(v) or 0
    if v == (o[0].vscroll or 0) then return end      -- the script only hears of a change
    o[0].vscroll = v; Layout(); Fire(o[0], "OnVerticalScroll", v)
end
function ScrollFrame.GetVerticalScroll(o) return o[0].vscroll or 0 end
function ScrollFrame.SetHorizontalScroll(o, v) o[0].hscroll = tonumber(v) or 0; Layout(); Fire(o[0], "OnHorizontalScroll", v) end
function ScrollFrame.GetHorizontalScroll(o) return o[0].hscroll or 0 end
function ScrollFrame.GetVerticalScrollRange(o) local c = o[0].scrollChild; return c and max(0, c.o:GetHeight() * c.scale - o:GetHeight()) or 0 end
function ScrollFrame.GetHorizontalScrollRange(o) local c = o[0].scrollChild; return c and max(0, c.o:GetWidth() * c.scale - o:GetWidth()) or 0 end
function ScrollFrame.UpdateScrollChildRect(o) E.ScrollRange(o[0]) end
function E.ScrollRange(s)
    local x, y = s.o:GetHorizontalScrollRange(), s.o:GetVerticalScrollRange()
    if x ~= s.rangeX or y ~= s.rangeY then
        s.rangeX, s.rangeY = x, y
        Fire(s, "OnScrollRangeChanged", x, y)
    end
end

---------------------------------------------------------------------------
-- Tooltips
---------------------------------------------------------------------------
local TT_PAD, TT_GAP, TT_MID, TT_WRAP = 10, 2, 40, 260
local function TipLine(o, n)
    local s = o[0]
    s.lines = s.lines or {}
    if s.lines[n] then return s.lines[n] end
    local ln = {}
    for _, side in ipairs({ "Left", "Right" }) do
        local key = "Text" .. side .. n
        local fs = rawget(o, key) or (s.name and rawget(_G, s.name .. key))
        if not fs then
            fs = o:CreateFontString(s.name and (s.name .. key) or nil, "ARTWORK", "GameTooltipText")
            fs[0].shown = false
            rawset(o, key, fs)
        end
        fs[0].jh = side == "Left" and "LEFT" or "RIGHT"
        ln[side] = fs
    end
    s.lines[n] = ln
    return ln
end
local function TipFont(o, fs, n, side)
    local key = rawget(o, "text" .. side .. n .. "Font")
    if n > 2 or not key then key = n == 1 and "GameTooltipHeaderText" or "GameTooltipText" end
    if not fs[0].font then fs:SetFontObject(_G[key] or GameTooltipText) end
end
function Tooltip.ClearLines(o)
    local s = o[0]
    for _, ln in ipairs(s.lines or {}) do ln.Left:Hide(); ln.Right:Hide(); ln.Left:SetText(""); ln.Right:SetText(""); ln.wrap = nil end
    s.num, s.item, s.spell = 0, nil, nil
    Fire(s, "OnTooltipCleared")
end
function Tooltip.NumLines(o) return o[0].num or 0 end
local function Hex(r, d) return tonumber(r) or d end
function Tooltip.AddLine(o, text, r, g, b, wrap)
    local s = o[0]
    if type(r) == "table" then r, g, b, wrap = r.r, r.g, r.b, g end
    s.num = (s.num or 0) + 1
    local ln = TipLine(o, s.num)
    TipFont(o, ln.Left, s.num, "Left")
    ln.Left:SetTextColor(Hex(r, 1), Hex(g, 0.82), Hex(b, 0))
    ln.Left:SetText(text == "" and " " or text or " ")
    ln.Left:Show(); ln.Right:Hide(); ln.Right:SetText("")
    ln.wrap = wrap and true or nil
    if Visible(s) then E.TipLayout(s) end
end
function Tooltip.AddDoubleLine(o, l, r, lr, lg, lb, rr, rg, rb)
    o:AddLine(l, lr, lg, lb)
    local ln = TipLine(o, o[0].num)
    TipFont(o, ln.Right, o[0].num, "Right")
    ln.Right:SetTextColor(Hex(rr, 1), Hex(rg, 0.82), Hex(rb, 0))
    ln.Right:SetText(r or "")
    ln.Right:Show()
    if Visible(o[0]) then E.TipLayout(o[0]) end
end
function Tooltip.SetText(o, text, r, g, b, a, wrap) o:ClearLines(); o:AddLine(text, r, g, b, wrap); o:Show() end
function Tooltip.AppendText(o, t) local ln = o[0].lines and o[0].lines[1]; if ln then ln.Left:SetText((ln.Left:GetText() or "") .. t) end E.TipLayout(o[0]) end
function Tooltip.AddTexture(o, tex) local n = o[0].num; if n and n > 0 then local l = o[0].lines[n].Left; l:SetText("|T" .. tostring(tex) .. ":12|t " .. (l:GetText() or "")) end end
function Tooltip.AddAtlas(o, a) end
function Tooltip.AddFontStrings() end
function Tooltip.GetLeftLine(o, n) return n <= (o[0].num or 0) and TipLine(o, n).Left or nil end
function Tooltip.GetRightLine(o, n) return n <= (o[0].num or 0) and TipLine(o, n).Right or nil end
function Tooltip.SetOwner(o, owner, anchor, x, y)
    local s = o[0]
    s.owner = owner and owner[0]
    s.anchor, s.ox, s.oy = anchor or "ANCHOR_LEFT", x or 0, y or 0
    SetShown(s, false)
    o:ClearLines()
    E.TipAnchor(s)
end
function Tooltip.GetOwner(o) return o[0].owner and o[0].owner.o end
function Tooltip.IsOwned(o, f) return o[0].owner ~= nil and o[0].owner.o == f end
function Tooltip.GetAnchorType(o) return o[0].anchor or "ANCHOR_NONE" end
function Tooltip.SetAnchorType(o, a, x, y) o[0].anchor, o[0].ox, o[0].oy = a, x or 0, y or 0; E.TipAnchor(o[0]) end
function Tooltip.SetMinimumWidth(o, w) o[0].minW = w end
function Tooltip.GetMinimumWidth(o) return o[0].minW or 0 end
function Tooltip.SetPadding(o, r, b, l, t) o[0].pad = { r or 0, b or 0, l or 0, t or 0 }; E.TipLayout(o[0]) end
function Tooltip.GetPadding(o) if o[0].pad then return unpack(o[0].pad) end return 0, 0, 0, 0 end
function Tooltip.SetCustomLineSpacing(o, v) o[0].gap = v end
function Tooltip.GetCustomLineSpacing(o) return o[0].gap or TT_GAP end
function Tooltip.SetCustomWordWrapMinWidth(o, v) o[0].wrapW = v end
function Tooltip.FadeOut(o) o:Hide() end
function Tooltip.SetAllowShowWithNoLines(o, v) o[0].allowEmpty = v end
function Tooltip.Show(o)
    local s = o[0]
    if (s.num or 0) == 0 and not s.allowEmpty then SetShown(s, false) return end
    E.TipLayout(s)
    SetShown(s, true)
end
function Tooltip.SetShown(o, on) if on then o:Show() else o:Hide() end end
function Tooltip.GetItem(o) local i = o[0].item; if i then return i.name, i.link, i.id end end
function Tooltip.GetSpell(o) local i = o[0].spell; if i then return i.name, i.id end end
function Tooltip.GetUnit() end
local TIP = {
    ANCHOR_RIGHT = { "BOTTOMLEFT", "TOPRIGHT" }, ANCHOR_LEFT = { "BOTTOMRIGHT", "TOPLEFT" }, ANCHOR_TOPLEFT = { "BOTTOMLEFT", "TOPLEFT" },
    ANCHOR_TOPRIGHT = { "BOTTOMRIGHT", "TOPRIGHT" }, ANCHOR_TOP = { "BOTTOM", "TOP" }, ANCHOR_BOTTOM = { "TOP", "BOTTOM" },
    ANCHOR_BOTTOMLEFT = { "TOPRIGHT", "BOTTOMLEFT" }, ANCHOR_BOTTOMRIGHT = { "TOPLEFT", "BOTTOMRIGHT" },
}
function E.TipAnchor(s)
    local a = TIP[s.anchor]
    if a and s.owner then
        s.points = { { point = a[1], rel = s.owner, relPoint = a[2], x = s.ox, y = s.oy } }
    elseif s.anchor and s.anchor:find("CURSOR") then
        local es = EffScale(s)
        s.points = { { point = s.anchor == "ANCHOR_CURSOR_RIGHT" and "BOTTOMLEFT" or "BOTTOM", rel = E.root, relPoint = "BOTTOMLEFT",
            x = E.mouse.x / es + s.ox, y = E.mouse.y / es + s.oy } }
    elseif s.anchor == "ANCHOR_NONE" then
        s.points = {}
    end
    Layout()
end
function E.TipLayout(s)
    local n = s.num or 0
    local p = s.pad or { 0, 0, 0, 0 }
    local w = max((s.minW or 0) - 2 * TT_PAD, 0)
    for i = 1, n do
        local ln = s.lines[i]
        ln.Left[0].w, ln.Left[0].h, ln.Right[0].w = 0, 0, 0
        local lw = ln.Left:GetUnboundedStringWidth()
        if ln.wrap then lw = min(lw, s.wrapW or TT_WRAP) end
        if ln.Right[0].shown then lw = lw + TT_MID + ln.Right:GetUnboundedStringWidth() end
        w = max(w, lw)
    end
    local y, gap = -TT_PAD - p[4], s.gap or TT_GAP
    for i = 1, n do
        local ln = s.lines[i]
        local L, R = ln.Left[0], ln.Right[0]
        L.points = { { point = "TOPLEFT", rel = s, relPoint = "TOPLEFT", x = TT_PAD + p[3], y = y } }
        R.points = { { point = "TOPRIGHT", rel = s, relPoint = "TOPLEFT", x = TT_PAD + p[3] + w, y = y } }
        if ln.wrap then L.w = w end
        local _, h = TextSize(L, L.w)
        if R.shown then local _, rh = TextSize(R, 0); h = max(h, rh) end
        y = y - max(h, 1) - (i < n and gap or 0)
    end
    s.w, s.h = w + 2 * TT_PAD + p[1] + p[3], -y + TT_PAD + p[2]
    Layout()
end

---------------------------------------------------------------------------
-- Animations: alpha is played, the rest only keeps time so OnFinished runs
---------------------------------------------------------------------------
E.playing = {}
function AnimGroup.CreateAnimation(o, kind, name, template)
    kind = classes[kind or "Animation"] and kind or "Animation"
    local a, s = New(kind, name)
    s.parent, s.group, s.dur, s.delay, s.order = o[0].parent, o[0], 0, 0, 1
    tinsert(o[0].anims, s)
    if template then E.Inherit(a, template); E.Finish(a) end
    return a
end
function AnimGroup.GetAnimations(o) local t = {}; for i, a in ipairs(o[0].anims) do t[i] = a.o end return unpack(t) end
local function GroupLength(s)
    local orders, total = {}, 0
    for _, a in ipairs(s.anims) do orders[a.order] = max(orders[a.order] or 0, a.delay + a.dur + (a.endDelay or 0)) end
    for i = 1, 100 do if orders[i] then a = nil; for _, x in ipairs(s.anims) do if x.order == i then x.start = total end end total = total + orders[i] end end
    return total
end
function AnimGroup.Play(o)
    local s = o[0]
    s.length, s.t, s.finishing = GroupLength(s), 0, nil
    s.base = s.parent and s.parent.alpha
    E.playing[s] = true
    Fire(s, "OnPlay")
end
AnimGroup.Restart = AnimGroup.Play
local function StopGroup(s, script)
    if not E.playing[s] then return end
    E.playing[s] = nil
    if s.base and not s.toFinal then for _, a in ipairs(s.anims) do if a.kind == "Alpha" then (a.target or s.parent).alpha = s.base end end end
    Paint()
    Fire(s, script, script == "OnFinished" and false or nil)
end
function AnimGroup.Stop(o) StopGroup(o[0], "OnStop") end
function AnimGroup.Finish(o) o[0].finishing = true end
function AnimGroup.Pause(o) E.playing[o[0]] = nil end
function AnimGroup.IsPlaying(o) return E.playing[o[0]] or false end
function AnimGroup.IsDone(o) return not E.playing[o[0]] end
function AnimGroup.SetPlaying(o, on) if on then o:Play() else o:Stop() end end
function AnimGroup.SetLooping(o, v) o[0].looping = v end
function AnimGroup.GetLooping(o) return o[0].looping end
function AnimGroup.SetToFinalAlpha(o, v) o[0].toFinal = v end
function AnimGroup.GetDuration(o) return GroupLength(o[0]) end
function AnimGroup.RemoveAnimations(o) o[0].anims = {} end
function Anim.SetDuration(o, v) o[0].dur = v end
function Anim.GetDuration(o) return o[0].dur end
function Anim.SetStartDelay(o, v) o[0].delay = v end
function Anim.SetEndDelay(o, v) o[0].endDelay = v end
function Anim.SetOrder(o, v) o[0].order = v end
function Anim.GetOrder(o) return o[0].order end
function Anim.SetSmoothing(o, v) o[0].smooth = v end
function Anim.SetFromAlpha(o, v) o[0].from = v end
function Anim.SetToAlpha(o, v) o[0].to = v end
function Anim.GetFromAlpha(o) return o[0].from or 0 end
function Anim.GetToAlpha(o) return o[0].to or 0 end
function Anim.SetTarget(o, t) o[0].target = t and t[0] end
function Anim.GetTarget(o) return (o[0].target or o[0].parent).o end
function Anim.GetRegionParent(o) return o[0].parent.o end
function Anim.SetChildKey(o, k) o[0].target = o[0].parent.o[k] and o[0].parent.o[k][0] end
Anim.SetTargetKey = Anim.SetChildKey
function Anim.Play(o) o[0].group.o:Play() end
function Anim.Stop(o) o[0].group.o:Stop() end
function Anim.IsPlaying(o) return E.playing[o[0].group] or false end
function E.Animate(dt)
    for s in pairs(E.playing) do
        s.t = s.t + dt
        local t = s.t
        if s.looping == "BOUNCE" and s.length > 0 then
            local k = (t / s.length) % 2
            t = (k > 1 and 2 - k or k) * s.length
        elseif s.looping == "REPEAT" and s.length > 0 then
            t = t % s.length
        end
        for _, a in ipairs(s.anims) do
            if a.kind == "Alpha" and a.to then
                local f = a.dur > 0 and (t - a.start - a.delay) / a.dur or 1
                if f >= 0 then (a.target or s.parent).alpha = max(0, min(1, (a.from or 1) + (a.to - (a.from or 1)) * min(1, f))) end
            end
        end
        Paint()
        if s.t >= s.length and (s.looping == "NONE" or s.finishing) then StopGroup(s, "OnFinished") end
    end
end

---------------------------------------------------------------------------
-- CreateFrame
---------------------------------------------------------------------------
local lower = {}
-- The map's own widgets. Quest areas and fog aren't drawn; people are.
local function Quiet(kind, names) for n in names:gmatch("%S+") do classes[kind].methods[n] = classes[kind].methods[n] or function() end end end
Quiet("QuestPOIFrame", "SetFillTexture SetBorderTexture SetFillAlpha SetBorderAlpha SetBorderScalar DrawBlob DrawNone DrawAll EnableSmoothing EnableMerging SetMergeThreshold SetNumSplinePoints UpdateMouseOverTooltip GetTooltipIndex SetMapID UpdateQuestPOI")
Quiet("ScenarioPOIFrame", "SetFillTexture SetBorderTexture SetFillAlpha SetBorderAlpha SetBorderScalar DrawBlob DrawNone DrawAll SetMapID UpdateMouseOverTooltip GetScenarioTooltipText")
Quiet("ArchaeologyDigSiteFrame", "SetFillTexture SetBorderTexture SetFillAlpha SetBorderAlpha SetBorderScalar DrawBlob DrawNone SetMapID")
Quiet("FogOfWarFrame", "SetFogOfWarBackgroundAtlas SetFogOfWarBackgroundTexture SetFogOfWarMaskAtlas SetFogOfWarMaskTexture SetMaskScalar")
Quiet("UnitPositionFrame", "SetPlayerPingTexture SetPlayerPingScale StartPlayerPing StopPlayerPing SetMouseOverUnits SetFallbackTexture")
for _, kind in ipairs({ "FogOfWarFrame", "UnitPositionFrame" }) do
    classes[kind].methods.SetUiMapID = function(o, id) o[0].uiMapID = id; if o.OnUiMapChanged then o:OnUiMapChanged(id) end end
    classes[kind].methods.GetUiMapID = function(o) return o[0].uiMapID end
end
local Units = classes.UnitPositionFrame.methods
function Units.GetMouseOverUnits() end
function Units.ClearUnits(o) o[0].units = {} end
function Units.AddUnit(o, unit, tex, w, h, r, g, b, a) local u = o[0].units or {}; o[0].units = u; u[#u + 1] = { unit, tex, w, h, r, g, b, a } end
function Units.AddUnitAtlas(o, unit, atlas, w, h, r, g, b, a) Units.AddUnit(o, unit, { atlas }, w, h, r, g, b, a) end
Units.AddUnitFileID = Units.AddUnit
function Units.FinalizeUnits(o)
    local s = o[0]
    s.dots = s.dots or {}
    for _, t in ipairs(s.dots) do t:Hide() end
    for i, u in ipairs(s.units or {}) do
        local at = s.uiMapID and C_Map.GetPlayerMapPosition(s.uiMapID, u[1])
        if at then
            local t = s.dots[i] or o:CreateTexture(nil, "OVERLAY")
            s.dots[i] = t
            if type(u[2]) == "table" then t:SetAtlas(u[2][1]) else t:SetTexture(u[2]) end
            t:SetSize(u[3] or 16, u[4] or 16); t:SetVertexColor(u[5] or 1, u[6] or 1, u[7] or 1, u[8] or 1)
            t:ClearAllPoints(); t:SetPoint("CENTER", o, "TOPLEFT", at.x * o:GetWidth(), -at.y * o:GetHeight()); t:Show()
        end
    end
end

function E.Seal(docMethods)     -- flatten the classes, and fill in documented methods that aren't simulated
    local function Flat(c)
        if c.index then return c.index end
        local t = {}
        if c.base then for k, v in pairs(Flat(classes[c.base])) do t[k] = v end end
        if docMethods and docMethods[c.name] then
            for k, v in pairs(docMethods[c.name]) do if t[k] == nil then t[k] = v end end
        end
        for k, v in pairs(c.methods) do t[k] = v end
        c.index = t
        c.meta = { __index = t }
        return t
    end
    for name, c in pairs(classes) do Flat(c); lower[name:lower()] = name end
    E.Tooltip = classes.GameTooltip.index
end

function E.MakeFrame(kind, name, parent)
    local native = lower[(kind or ""):lower()]
    local intrinsic
    if not native or not classes[native].index.CreateTexture then
        for k, node in pairs(E.intrinsics) do if k:lower() == kind:lower() then intrinsic, native = k, node end end
        if not intrinsic then error("CreateFrame: Unknown frame type '" .. tostring(kind) .. "'", 3) end
        native = E.NativeOf(intrinsic)
    end
    local ps = parent and AsState(parent, "CreateFrame") or nil
    if type(name) == "string" then name = name:gsub("%$[pP]arent", ps and ps.name or "") end
    local o, s = New(native, name)
    s.isFrame, s.children, s.regions, s.intrinsic = true, {}, {}, intrinsic
    s.level = ps and ps.level + 1 or 0
    s.parent = ps
    if ps then ps.children[#ps.children + 1] = s else E.orphans[s] = true end
    if classes[native].index.Click or native == "EditBox" or native == "Slider" then s.mouse, s.mouseMotion = true, true end
    if native == "ScrollFrame" then s.clips = true end
    if native == "GameTooltip" then s.strata, s.clamped = "TOOLTIP", true end
    Layout()
    return o, s, intrinsic
end

function CreateFrame(kind, name, parent, template, id)
    if type(kind) ~= "string" then error("Usage: CreateFrame(\"frameType\" [, \"name\"] [, parent] [, \"template\"] [, id])", 2) end
    if type(parent) == "string" then parent = _G[parent] end
    local o, s, intrinsic = E.MakeFrame(kind, name, parent)
    if id then s.userID = id end
    E.Begin()
    if intrinsic then       -- its own scripts always run, whatever the template sets
        s.applyingIntrinsic = true
        E.Apply(o, E.intrinsics[intrinsic])
        s.applyingIntrinsic = nil
    end
    if template and template ~= "" then E.Inherit(o, template) end
    E.End(o)
    return o
end
E.New, E.SetShown, E.Layout, E.Paint, E.STRATA = New, SetShown, Layout, Paint, STRATA
function E.IsObject(v) return type(v) == "table" and type(rawget(v, 0)) == "table" and rawget(v, 0).o == v end

for _, n in ipairs({ "Frame", "Button", "EditBox", "FontString", "Texture" }) do _G["Get" .. n .. "Metatable"] = function() return classes[n].meta end end
