-- The global environment: Lua additions the client makes, typed stand-ins for the
-- documented API, and the game state (character, bags, items) the profile describes.
local HOST, E, P = HOST, ENGINE, PROFILE
E.P = P
local floor, tinsert = math.floor, table.insert

-- Lua the client adds ---------------------------------------------------
local fmt = string.format
local function Format(f, ...)
    if type(f) == "string" and f:find("F", 1, true) then f = f:gsub("(%%[%d%.%$%-+ #]*)F", "%1f") end
    if type(f) == "string" and f:find("%%%d+%$") then       -- "%2$s %1$s"
        local args, order = { ... }, {}
        f = f:gsub("%%(%d+)%$", function(n) order[#order + 1] = args[tonumber(n)] or ""; return "%" end)
        return fmt(f, unpack(order))
    end
    return fmt(f, ...)
end
string.format, format = Format, Format
strlen, strsub, strfind, strmatch, gmatch, gsub, strrep, strbyte, strchar, strlower, strupper, strrev =
    string.len, string.sub, string.find, string.match, string.gmatch, string.gsub, string.rep, string.byte, string.char, string.lower, string.upper, string.reverse
tinsert, tremove, sort, getn = table.insert, table.remove, table.sort, table.getn
abs, ceil, floor, max, min, mod, sqrt, random, exp, log, log10, PI = math.abs, math.ceil, math.floor, math.max, math.min, math.fmod, math.sqrt, math.random, math.exp, math.log, math.log10, math.pi
sin = function(d) return math.sin(math.rad(d)) end
cos = function(d) return math.cos(math.rad(d)) end
tan = function(d) return math.tan(math.rad(d)) end
atan2 = function(y, x) return math.deg(math.atan2(y, x)) end
rad, deg, fastrandom, frexp, ldexp = math.rad, math.deg, math.random, math.frexp, math.ldexp
date, time, difftime = os.date, os.time, os.difftime
function wipe(t) for k in pairs(t) do t[k] = nil end return t end
table.wipe = wipe
function table.count(t) local n = 0; for _ in pairs(t) do n = n + 1 end return n end
function table.contains(t, v) for _, x in pairs(t) do if x == v then return true end end return false end
function table.indexof(t, v) for i, x in ipairs(t) do if x == v then return i end end end
function table.keys(t) local o = {}; for k in pairs(t) do o[#o + 1] = k end return o end
function table.values(t) local o = {}; for _, v in pairs(t) do o[#o + 1] = v end return o end
function table.isempty(t) return next(t) == nil end
function table.isfrozen() return false end
function table.removevalue(t, v) local i = table.indexof(t, v); if i then table.remove(t, i) end return i ~= nil end
function table.removeunordered(t, i) local v = t[i]; t[i] = t[#t]; t[#t] = nil; return v end
function math.clamp(v, lo, hi) return math.max(lo, math.min(hi, v)) end
function math.lerp(a, b, f) return a + (b - a) * f end
function math.round(v) return v < 0 and math.ceil(v - 0.5) or math.floor(v + 0.5) end
function math.saturate(v) return math.max(0, math.min(1, v)) end
function math.sign(v) return v > 0 and 1 or v < 0 and -1 or 0 end
function math.isnan(v) return v ~= v end
function math.isinf(v) return v == math.huge or v == -math.huge end
function math.isfinite(v) return v == v and v ~= math.huge and v ~= -math.huge end
function math.normalize(v, a, b) return (v - a) / (b - a) end
function math.remap(v, a, b, c, d) return c + (v - a) / (b - a) * (d - c) end
function math.wrap(v, lo, hi) return lo + (v - lo) % (hi - lo) end
function string.ltrim(s) return (s:gsub("^%s+", "")) end
function string.rtrim(s) return (s:gsub("%s+$", "")) end
function string.contains(s, x) return s:find(x, 1, true) ~= nil end
function string.startswith(s, x) return s:sub(1, #x) == x end
function string.endswith(s, x) return x == "" or s:sub(-#x) == x end
function BreakUpLargeNumbers(n)
    local s = tostring(math.floor(math.abs(n)))
    s = s:reverse():gsub("(%d%d%d)", "%1,"):reverse():gsub("^,", "")
    return (n < 0 and "-" or "") .. s
end
function table.create() return {} end
function table.freeze(t) return t end
function strtrim(s, chars)
    if chars then local c = chars:gsub("[%]%^%%%-]", "%%%0"); return (s:gsub("^[" .. c .. "]+", ""):gsub("[" .. c .. "]+$", "")) end
    return (s:gsub("^%s+", ""):gsub("%s+$", ""))
end
function strsplit(sep, s, n)
    local out, from = {}, 1
    s = tostring(s)
    while not (n and #out + 1 >= n) do
        local at
        for i = from, #s do if sep:find(s:sub(i, i), 1, true) then at = i break end end
        if not at then break end
        out[#out + 1] = s:sub(from, at - 1)
        from = at + 1
    end
    out[#out + 1] = s:sub(from)
    return unpack(out)
end
function strsplittable(sep, s, n) return { strsplit(sep, s, n) } end
function strjoin(sep, ...) local t = { ... }; for i = 1, select("#", ...) do t[i] = tostring(t[i]) end return table.concat(t, sep) end
function strconcat(...) return strjoin("", ...) end
string.trim, string.split, string.join = strtrim, function(s, sep, n) return strsplit(sep, s, n) end, strjoin
strlenutf8 = E.U8Len
strcmputf8i = function(a, b) a, b = a:lower(), b:lower(); return a < b and -1 or a > b and 1 or 0 end
function tostringall(...) local t = {}; for i = 1, select("#", ...) do t[i] = tostring((select(i, ...))) end return unpack(t, 1, select("#", ...)) end
bit = HOST.bit()
bit32 = bit
function hooksecurefunc(a, b, c)
    local t, name, hook = a, b, c
    if type(a) == "string" then t, name, hook = _G, a, b end
    local orig = t[name]
    if type(orig) ~= "function" then error("hooksecurefunc(): " .. tostring(name) .. " is not a function", 2) end
    t[name] = function(...)
        local r, n = { orig(...) }, select("#", orig == nil)
        E.Call(hook, ...)
        return unpack(r, 1, table.maxn(r))
    end
end
function securecall(f, ...) if type(f) == "string" then f = _G[f] end return f(...) end
securecallfunction = securecall
function secureexecuterange(t, fn, ...) for k, v in pairs(t) do E.Call(fn, k, v, ...) end end
function issecure() return false end
function issecurevariable() return true end
function forceinsecure() end
function scrub(...) return ... end
function issecretvalue() return false end
function issecrettable() return false end
function hasanysecretvalues() return false end
function canaccessvalue() return true end
function canaccesstable() return true end
function canaccessallvalues() return true end
function canaccesssecrets() return true end
function secretwrap(...) return ... end
function scrubsecretvalues(...) return ... end
function mapvalues(fn, ...) local t = { ... }; for i = 1, select("#", ...) do t[i] = fn(t[i]) end return unpack(t, 1, select("#", ...)) end
local traceback = debug.traceback       -- addons use the name debug for their own things
function debugstack() return traceback("", 2) end
function debuglocals() return "" end
function debugprofilestop() return E.now * 1000 end
function debugprofilestart() end
do      -- the client's xpcall hands extra arguments on
    local plain = xpcall
    function xpcall(fn, handler, ...)
        local n, args = select("#", ...), { ... }
        if n == 0 then return plain(fn, handler) end
        return plain(function() return fn(unpack(args, 1, n)) end, handler)
    end
end
function GetCurrentEnvironment() return _G end
function SwapToGlobalEnvironment() end
function newproxy2() end
function print(...) HOST.log("chat", strjoin(" ", ...)) end
function message(t) HOST.log("chat", tostring(t)) end
function RunScript(s) local f, e = loadstring(s); if f then E.Call(f) else E.Error(e) end end
function InCombatLockdown() return false end
function Mixin(o, ...)
    for i = 1, select("#", ...) do
        local m = select(i, ...)
        if m then for k, v in pairs(m) do o[k] = v end end
    end
    return o
end
function CreateFromMixins(...) return Mixin({}, ...) end
function CreateSecureDelegate(f) return f end
function securecallmethod(o, m, ...) return o[m](o, ...) end
function securecopy(t) if type(t) ~= "table" then return t end local c = {}; for k, v in pairs(t) do c[k] = securecopy(v) end return c end
function secretunwrap(...) return ... end
function dropsecretaccess() end
function settablesecurity(t) return t end
function GetSourceLocation() return "" end
function nop() end

-- Time ------------------------------------------------------------------
E.timers = {}
local nTimer = 0
local function After(sec, fn)
    nTimer = nTimer + 1
    local t = { at = E.now + (tonumber(sec) or 0), fn = fn, n = nTimer }
    tinsert(E.timers, t)
    return t
end
local function Ticker(sec, fn, times)
    local h = { left = times }
    local function Go()
        if h.cancelled then return end
        fn(h)
        if h.left then h.left = h.left - 1; if h.left <= 0 then h.cancelled = true return end end
        h.t = After(sec, Go)
    end
    h.t = After(sec, Go)
    function h:Cancel() self.cancelled = true; if self.t then self.t.cancelled = true end end
    function h:IsCancelled() return self.cancelled or false end
    function h:Invoke(...) fn(self, ...) end
    return h
end
function GetTime() return E.now end
GetTimePreciseSec, GetSessionTime = GetTime, GetTime
function GetTickTime() return 1 / 60 end
function GetServerTime() return os.time() end
function GetFramerate() return 60 end

-- The documented API ----------------------------------------------------
local FRAME_DOC = {     -- documentation table -> widget classes
    SimpleFrameAPI = "Frame", SimpleRegionAPI = "Region", SimpleScriptRegionAPI = "Region", SimpleScriptRegionResizingAPI = "Region",
    SimpleObjectAPI = "Object", SimpleFrameScriptObjectAPI = "Object", SimpleAnimatableObjectAPI = "Region", SimpleButtonAPI = "Button",
    SimpleCheckboxAPI = "CheckButton", SimpleEditBoxAPI = "EditBox", SimpleSliderAPI = "Slider", SimpleStatusBarAPI = "StatusBar",
    SimpleScrollFrameAPI = "ScrollFrame", SimpleFontStringAPI = "FontString", SimpleFontAPI = "Font", SimpleTextureAPI = "Texture",
    SimpleTextureBaseAPI = "TextureBase", SimpleMaskTextureAPI = "MaskTexture", SimpleLineAPI = "Line", SimpleModelAPI = "Model",
    SimpleModelFFXAPI = "Model", FrameAPICooldown = "Cooldown", FrameAPITooltip = "GameTooltip", SimpleColorSelectAPI = "ColorSelect",
    SimpleMessageFrameAPI = "MessageFrame", SimpleHTMLAPI = "SimpleHTML", SimpleMovieAPI = "MovieFrame", MinimapFrameAPI = "Minimap",
    SimpleAnimGroupAPI = "AnimationGroup", SimpleAnimAPI = "Animation", SimpleAnimAlphaAPI = "Alpha", SimpleAnimTranslationAPI = "Translation",
    SimpleAnimScaleAPI = "Scale", SimpleAnimRotationAPI = "Rotation", SimpleAnimPathAPI = "Path", SimpleAnimFlipBookAPI = "FlipBook",
    SimpleAnimVertexColorAPI = "VertexColor", SimpleAnimTextureCoordTranslationAPI = "TextureCoordTranslation",
    FrameAPICharacterModelBase = "PlayerModel", FrameAPIDressUpModel = "DressUpModel", FrameAPIModelSceneFrame = "ModelScene",
}
local ZERO = { bool = false, cstring = "", string = "", textureAtlas = "", stringView = "", WOWGUID = "", kstringClubMessage = "" }
local structs = {}
local reported = {}
local function NoteUse(name)        -- an addon relied on something that isn't simulated
    if reported[name] or not E.tracing then return end
    reported[name] = true
    local w = E.Where(4)
    if w[1] then HOST.log("faked", name .. "   (" .. w[1] .. ")") end
end
E.NoteUse = NoteUse
local function Default(r, depth)
    if r.Default ~= nil then return r.Default end
    if r.Nilable then return nil end
    local z = ZERO[r.Type]
    if z ~= nil then return z end
    if r.Type == "table" then return {} end
    local st = structs[r.Type]
    if st and depth < 4 then
        local t = {}
        for _, f in ipairs(st) do t[f.Name] = Default(f, depth + 1) end
        return t
    end
    return 0
end
local function Stub(label, f)
    local rets = f.Returns or {}
    local n = #rets
    return function()
        NoteUse(label)
        if n == 0 or f.MayReturnNothing then return end
        local out = {}
        for i = 1, n do out[i] = Default(rets[i], 0) end
        return unpack(out, 1, n)
    end
end

function E.LoadDocs(files)
    local docs = {}
    NUM_BAG_SLOTS, NUM_REAGENTBAG_SLOTS = 4, E.reagentBags or 0      -- the client's own, which its list of constants reads
    -- Enums refer to each other across files: read once to collect them, then again with real values.
    local auto = {}
    auto.__index = function(t, k) local v = setmetatable({}, auto); rawset(t, k, v); return v end
    local realEnum = {}
    Enum, Constants = setmetatable({}, auto), setmetatable({}, auto)
    for pass = 1, 2 do
        docs = {}
        APIDocumentation = { AddDocumentationTable = function(_, t) docs[#docs + 1] = t end }
        for _, path in ipairs(files) do
            local fn = E.Compile(HOST.read(path) or "", "@" .. path)
            if fn then pcall(fn) end
        end
        if pass == 1 then
            local enums, consts = {}, {}
            for _, d in ipairs(docs) do
                for _, t in ipairs(d.Tables or {}) do
                    if t.Type == "Enumeration" then
                        local e = {}
                        for _, f in ipairs(t.Fields or {}) do e[f.Name] = f.EnumValue end
                        enums[t.Name] = e
                    elseif t.Type == "Constants" then
                        local c = {}
                        for _, v in ipairs(t.Values or {}) do c[v.Name] = type(v.Value) ~= "table" and v.Value or 0 end
                        consts[t.Name] = c
                    end
                end
            end
            for name, e in pairs(enums) do      -- the client also has Enum.<Name>Meta
                if not enums[name .. "Meta"] then
                    local lo, hi, n
                    for _, v in pairs(e) do
                        if type(v) == "number" then lo, hi, n = math.min(lo or v, v), math.max(hi or v, v), (n or 0) + 1 end
                    end
                    if lo then realEnum[name .. "Meta"] = { MinValue = lo, MaxValue = hi, NumValues = n } end
                end
            end
            for k, v in pairs(realEnum) do enums[k] = v end
            Enum, Constants = setmetatable(enums, auto), setmetatable(consts, auto)
        end
    end
    -- Enums nobody documented: distinct made-up values while Blizzard's files load,
    -- then plain nil (E.EndBlizzard), so addons that test for them see the truth.
    local fake = -1000
    local filler = { __index = function(t, k) if type(k) ~= "string" then return nil end fake = fake - 1; rawset(t, k, fake); return fake end }
    local group = { __index = function(t, k) local v = setmetatable({}, filler); rawset(t, k, v); E.fakeEnums[k] = t; return v end }
    E.fakeEnums = {}
    setmetatable(Enum, group)
    setmetatable(Constants, group)
    local depth = 1         -- the first load is under way already
    function E.BeginBlizzard()      -- again, for one of the game's windows loaded later
        depth = depth + 1
        if depth > 1 then return end
        setmetatable(Enum, group); setmetatable(Constants, group)
        for k, t in pairs(E.fakeEnums) do setmetatable(t[k], filler) end
    end
    function E.EndBlizzard()
        depth = depth - 1
        if depth > 0 then return end
        setmetatable(Enum, nil); setmetatable(Constants, nil)
        for k, t in pairs(E.fakeEnums) do setmetatable(t[k], nil) end
        -- Undocumented, but in every client, and Blizzard's windows ask about them as they open.
        for _, k in ipairs({ "GameRule", "GameMode" }) do Enum[k] = setmetatable(rawget(Enum, k) or {}, filler) end
    end
    local methods = {}
    E.knownEvents = {}
    for _, d in ipairs(docs) do
        for _, t in ipairs(d.Tables or {}) do if t.Type == "Structure" then structs[t.Name] = t.Fields end end
        for _, ev in ipairs(d.Events or {}) do E.knownEvents[ev.LiteralName] = true end
    end
    for _, d in ipairs(docs) do
        if d.Type == "ScriptObject" then
            local class = FRAME_DOC[d.Name] or E.classes[(d.Name or ""):gsub("^FrameAPI", "")] and d.Name:gsub("^FrameAPI", "") or FRAME_DOC[(d.Name or ""):gsub("^FrameAPI(.*)$", "FrameAPI%1")]
            if class then
                methods[class] = methods[class] or {}
                for _, f in ipairs(d.Functions or {}) do methods[class][f.Name] = Stub(class .. ":" .. f.Name, f) end
            end
        elseif d.Functions then
            local into = _G
            if d.Namespace then _G[d.Namespace] = rawget(_G, d.Namespace) or {}; into = _G[d.Namespace] end
            for _, f in ipairs(d.Functions) do
                if rawget(into, f.Name) == nil then into[f.Name] = Stub((d.Namespace and d.Namespace .. "." or "") .. f.Name, f) end
            end
        end
    end
    if next(E.knownEvents) == nil then E.knownEvents = nil end
    APIDocumentation = nil
    return methods
end

-- Game state ------------------------------------------------------------
-- The client's own constants. Only the ones whose numbers addons rely on are the real values;
-- the rest just need to differ from each other.
do
    for i, n in ipairs(HOST.names("const")) do _G[n] = i end
    for i, n in ipairs({ "CLASSIC", "BURNING_CRUSADE", "WRATH_OF_THE_LICH_KING", "CATACLYSM", "MISTS_OF_PANDARIA", "WARLORDS_OF_DRAENOR", "LEGION",
        "BATTLE_FOR_AZEROTH", "SHADOWLANDS", "DRAGONFLIGHT", "WAR_WITHIN", "MIDNIGHT" }) do _G["LE_EXPANSION_" .. n] = i - 1 end
    for i, n in ipairs({ "STRENGTH", "AGILITY", "STAMINA", "INTELLECT", "SPIRIT" }) do _G["LE_UNIT_STAT_" .. n] = i end
    E.reagentBags = PROFILE.expansion > 8 and 1 or 0
    LE_EXPANSION_LEVEL_CURRENT, LE_EXPANSION_LEVEL_PREVIOUS = PROFILE.expansion, math.max(0, PROFILE.expansion - 1)
    for i, n in ipairs({ "POOR", "COMMON", "UNCOMMON", "RARE", "EPIC", "LEGENDARY", "ARTIFACT", "HEIRLOOM", "WOW_TOKEN" }) do
        if _G["LE_ITEM_QUALITY_" .. n] then _G["LE_ITEM_QUALITY_" .. n] = i - 1 end
    end
    NUM_LE_ITEM_QUALITYS, NUM_LE_BAG_FILTER_FLAGS, NUM_LE_LFG_CATEGORYS = 9, 6, 7
    function GetPlayerTradeMoney() return 0 end
    GetTargetTradeMoney = GetPlayerTradeMoney
    function UIParent_ManageFramePositions() end
    function IsMacClient() return false end
    function FillLocalizedClassList(t)
        for k, n in pairs({ WARRIOR = "Warrior", PALADIN = "Paladin", HUNTER = "Hunter", ROGUE = "Rogue", PRIEST = "Priest", DEATHKNIGHT = "Death Knight", SHAMAN = "Shaman",
            MAGE = "Mage", WARLOCK = "Warlock", MONK = "Monk", DRUID = "Druid", DEMONHUNTER = "Demon Hunter", EVOKER = "Evoker" }) do t[k] = n end
        return t
    end
    function IsLinuxClient() return false end
    function IsWindowsClient() return true end
end
function E.GameState()
    local pl = P.player
    C_Timer = { After = function(s, fn) After(s, fn) end, NewTimer = function(s, fn) return Ticker(s, fn, 1) end, NewTicker = Ticker }
    C_UIColor.GetColors = function() return HOST.colors() end
    C_ColorUtil = C_ColorUtil or {}
    local function Hex(c) return ("ff%02x%02x%02x"):format(floor((c.r or 1) * 255 + 0.5), floor((c.g or 1) * 255 + 0.5), floor((c.b or 1) * 255 + 0.5)) end
    C_ColorUtil.GenerateTextColorCode = Hex
    C_ColorUtil.WrapTextInColor = function(t, c) return "|c" .. Hex(c) .. tostring(t) .. "|r" end
    C_ColorUtil.WrapTextInColorCode = function(t, h) return "|c" .. h .. tostring(t) .. "|r" end
    C_ColorUtil.ConvertRGBToHSV = function(r, g, b)
        local hi, lo = math.max(r, g, b), math.min(r, g, b)
        local d, h = hi - lo, 0
        if d > 0 then
            if hi == r then h = ((g - b) / d) % 6 elseif hi == g then h = (b - r) / d + 2 else h = (r - g) / d + 4 end
        end
        return h * 60, hi > 0 and d / hi or 0, hi
    end
    C_ColorUtil.ConvertHSVToHSL = function(h, s, v)
        local l = v * (1 - s / 2)
        return h, (l > 0 and l < 1) and (v - l) / math.min(l, 1 - l) or 0, l
    end
    C_ColorUtil.ConvertHSVToRGB = function(h, s, v)
        local function f(n) local k = (n + h / 60) % 6; return v - v * s * math.max(0, math.min(k, 4 - k, 1)) end
        return f(5), f(3), f(1)
    end
    C_ColorUtil.ConvertHSLToHSV = function(h, s, l)
        local v = l + s * math.min(l, 1 - l)
        return h, v > 0 and 2 * (1 - l / v) or 0, v
    end
    C_EventUtils = C_EventUtils or {}
    C_EventUtils.IsEventValid = function() return true end
    C_ColorOverrides = C_ColorOverrides or {}
    C_ColorOverrides.GetColorForQuality = function(q)
        local h = ({ [0] = "9d9d9d", "ffffff", "1eff00", "0070dd", "a335ee", "ff8000", "e6cc80", "00ccff", "00ccff" })[q] or "ffffff"
        return CreateColor(tonumber(h:sub(1, 2), 16) / 255, tonumber(h:sub(3, 4), 16) / 255, tonumber(h:sub(5, 6), 16) / 255, 1)
    end
    LE_LFG_CATEGORY_LFD, LE_LFG_CATEGORY_LFR, LE_LFG_CATEGORY_RF, LE_LFG_CATEGORY_SCENARIO, LE_LFG_CATEGORY_FLEXRAID, LE_LFG_CATEGORY_WORLDPVP, LE_LFG_CATEGORY_BATTLEFIELD, LE_LFG_CATEGORY_LAIR =
        1, 2, 3, 4, 5, 6, 7, 8
    C_Texture.GetAtlasInfo = function(name)
        if type(name) ~= "string" then return nil end
        local w, h, file, l, r, t, b = HOST.atlas(name)
        if not w then return nil end
        return { width = w, height = h, rawSize = { x = w, y = h }, file = file, leftTexCoord = l, rightTexCoord = r, topTexCoord = t, bottomTexCoord = b,
            tilesHorizontally = name:sub(1, 1) == "_", tilesVertically = name:sub(1, 1) == "!" }
    end
    function RegisterStaticConstants() end
    local function Curve()
        local c = { pts = {} }
        function c:AddPoint(x, y) self.pts[#self.pts + 1] = { x, y }; table.sort(self.pts, function(a, b) return a[1] < b[1] end) end
        function c:SetType() end
        function c:ClearPoints() self.pts = {} end
        function c:Evaluate(x)
            local p = self.pts
            if #p == 0 then return 0 end
            if x <= p[1][1] then return p[1][2] end
            for i = 2, #p do
                if x <= p[i][1] then
                    local a, b = p[i - 1], p[i]
                    local f = (x - a[1]) / (b[1] - a[1])
                    if type(a[2]) == "table" then return CreateColor(a[2].r + (b[2].r - a[2].r) * f, a[2].g + (b[2].g - a[2].g) * f, a[2].b + (b[2].b - a[2].b) * f, 1) end
                    return a[2] + (b[2] - a[2]) * f
                end
            end
            return p[#p][2]
        end
        return c
    end
    C_CurveUtil = C_CurveUtil or {}
    C_CurveUtil.CreateCurve, C_CurveUtil.CreateColorCurve = Curve, Curve
    C_Texture.GetAtlasID = function(n) return HOST.atlas(n) and 1 or 0 end

    -- who and where
    local function IsMe(u) return u == "player" or u == nil end
    function UnitName(u) if IsMe(u) then return pl.name, nil end end
    UnitNameUnmodified = UnitName
    function UnitFullName(u) if IsMe(u) then return pl.name, (pl.realm:gsub("[%s%-]", "")) end end
    function GetUnitName(u) return (UnitName(u)) end
    function UnitExists(u) return u == "player" end
    function UnitIsUnit(a, b) return a == b end
    function UnitIsPlayer(u) return u == "player" end
    function UnitClass(u) if IsMe(u) then return pl.className, pl.class, pl.classID end end
    UnitClassBase = function(u) if IsMe(u) then return pl.class, pl.classID end end
    function UnitRace(u) if IsMe(u) then return pl.race, pl.race:gsub(" ", ""), 4 end end
    function UnitSex() return 2 end
    function UnitLevel(u) return IsMe(u) and pl.level or 0 end
    UnitEffectiveLevel = UnitLevel
    function UnitGUID(u) return u == "player" and "Player-1-00000001" or nil end
    function UnitFactionGroup(u) return pl.faction, pl.faction end
    function UnitHealth() return 4000 end
    UnitHealthMax = UnitHealth
    function UnitPower() return 6000 end
    UnitPowerMax = UnitPower
    function UnitIsConnected() return true end
    function GetRealmName() return pl.realm end
    GetNormalizedRealmName = function() return (pl.realm:gsub("[%s%-]", "")) end
    function GetAutoCompleteRealms() return {} end
    function GetMoney() return pl.money end
    function GetRealZoneText() return pl.zone end
    GetZoneText = GetRealZoneText
    function GetSubZoneText() return "" end
    GetMinimapZoneText = GetRealZoneText
    function GetInstanceInfo() return pl.zone, "none", 0, "", 0, 0, false, 0, 0 end
    function IsInInstance() return false, "none" end
    function IsInGroup() return false end
    function IsInRaid() return false end
    function GetNumGroupMembers() return 0 end
    function GetNumSubgroupMembers() return 0 end
    function IsInGuild() return false end
    function GetLocale() return "enUS" end
    function GetCurrentRegion() return 1 end
    function GetCurrentRegionName() return "US" end
    function GetBuildInfo() return P.version, P.build, "", P.interface, "", "", P.interface end
    function IsLoggedIn() return E.loggedIn or false end
    function GetGameTime() return tonumber(os.date("%H")), tonumber(os.date("%M")) end
    function GetExpansionLevel() return P.expansion end
    function GetMaxLevelForPlayerExpansion() return P.maxLevel end
    function GetMaxPlayerLevel() return P.maxLevel end

    local CLASSES = { { "WARRIOR", "Warrior", "c69b6d" }, { "PALADIN", "Paladin", "f48cba" }, { "HUNTER", "Hunter", "aad372" }, { "ROGUE", "Rogue", "fff468" },
        { "PRIEST", "Priest", "ffffff" }, { "DEATHKNIGHT", "Death Knight", "c41e3a" }, { "SHAMAN", "Shaman", "0070dd" }, { "MAGE", "Mage", "3fc7eb" },
        { "WARLOCK", "Warlock", "8788ee" }, { "MONK", "Monk", "00ff98" }, { "DRUID", "Druid", "ff7c0a" }, { "DEMONHUNTER", "Demon Hunter", "a330c9" }, { "EVOKER", "Evoker", "33937f" } }
    function LocalizedClassList() local t = {}; for _, c in ipairs(CLASSES) do t[c[1]] = c[2] end return t end
    LOCALIZED_CLASS_NAMES_MALE, LOCALIZED_CLASS_NAMES_FEMALE = LocalizedClassList(), LocalizedClassList()
    function GetNumClasses() return #CLASSES end
    function GetClassInfo(i) local c = CLASSES[i]; if c then return c[2], c[1], i end end
    C_CreatureInfo = C_CreatureInfo or {}
    C_CreatureInfo.GetClassInfo = function(i) local c = CLASSES[i]; return c and { className = c[2], classFile = c[1], classID = i } end
    C_ClassColor = C_ClassColor or {}
    local function ClassColor(h) return CreateColor(tonumber(h:sub(1, 2), 16) / 255, tonumber(h:sub(3, 4), 16) / 255, tonumber(h:sub(5, 6), 16) / 255, 1) end
    C_ClassColor.GetClassColor = function(f) for _, c in ipairs(CLASSES) do if c[1] == f then return ClassColor(c[3]) end end end
    if CreateColor then
        RAID_CLASS_COLORS = {}
        for _, c in ipairs(CLASSES) do local k = ClassColor(c[3]); k.colorStr = "ff" .. c[3]; RAID_CLASS_COLORS[c[1]] = k end
    end

    -- screen and input
    function GetScreenWidth() return E.screenW / UIParent[0].scale end
    function GetScreenHeight() return E.screenH / UIParent[0].scale end
    function GetPhysicalScreenSize() return P.screen[1], P.screen[2] end
    function GetCursorPosition() return E.mouse.x, E.mouse.y end
    function GetMouseFoci() return { E.hover and E.hover.o or WorldFrame } end
    function GetMouseFocus() return E.hover and E.hover.o or WorldFrame end
    function IsShiftKeyDown() return E.shift or false end
    function IsControlKeyDown() return E.ctrl or false end
    function IsAltKeyDown() return E.alt or false end
    function IsModifierKeyDown() return E.shift or E.ctrl or E.alt or false end
    function IsMouseButtonDown(b) if b then return E.mouse.down[b] ~= nil end return next(E.mouse.down) ~= nil end
    function IsModifiedClick(what)
        if what == "CHATLINK" then return E.shift or false end
        if what == "DRESSUP" then return E.ctrl or false end
        return IsModifierKeyDown()
    end
    function HandleModifiedItemClick(link)
        if E.shift then HOST.log("chat", "[linked to chat] " .. tostring(link)) return true end
        if E.ctrl then HOST.log("chat", "[dressing room] " .. tostring(link)) return true end
        return false
    end
    function SetCursor() end
    function ResetCursor() end
    function ShowUIPanel(f) if f then f:Show() end end
    function HideUIPanel(f) if f then f:Hide() end end
    function ToggleFrame(f) f:SetShown(not f:IsShown()) end
    function CloseMenus() end
    function PlaySound(k) return true, 1 end
    function PlaySoundFile() return true, 1 end
    function StopSound() end
    function ReloadUI() HOST.log("reload", "ReloadUI()") end
    C_UI = C_UI or {}
    C_UI.Reload = ReloadUI
    function GetCVar(n) return P.cvars[n] or "0" end
    function GetCVarBool(n) local v = P.cvars[n]; return v ~= nil and v ~= "0" end
    function SetCVar(n, v) P.cvars[n] = tostring(v) return true end
    function GetCVarDefault() return "0" end
    if C_CVar then
        C_CVar.GetCVar, C_CVar.GetCVarBool, C_CVar.SetCVar, C_CVar.GetCVarDefault = function(n) return P.cvars[n] end, GetCVarBool, SetCVar, GetCVarDefault
        C_CVar.RegisterCVar = function(n, v) P.cvars[n] = P.cvars[n] or v end
    end
    RegisterCVar = function(n, v) P.cvars[n] = P.cvars[n] or v end

    -- items: names, quality and icons out of the client's own tables
    local QUALITY = { [0] = "9d9d9d", "ffffff", "1eff00", "0070dd", "a335ee", "ff8000", "e6cc80", "00ccff", "00ccff" }
    local INV = { "INVTYPE_HEAD", "INVTYPE_NECK", "INVTYPE_SHOULDER", "INVTYPE_BODY", "INVTYPE_CHEST", "INVTYPE_WAIST", "INVTYPE_LEGS", "INVTYPE_FEET",
        "INVTYPE_WRIST", "INVTYPE_HAND", "INVTYPE_FINGER", "INVTYPE_TRINKET", "INVTYPE_WEAPON", "INVTYPE_SHIELD", "INVTYPE_RANGED", "INVTYPE_CLOAK",
        "INVTYPE_2HWEAPON", "INVTYPE_BAG", "INVTYPE_TABARD", "INVTYPE_ROBE", "INVTYPE_WEAPONMAINHAND", "INVTYPE_WEAPONOFFHAND", "INVTYPE_HOLDABLE",
        "INVTYPE_AMMO", "INVTYPE_THROWN", "INVTYPE_RANGEDRIGHT", "INVTYPE_QUIVER", "INVTYPE_RELIC" }
    local CLASS = { [0] = "Consumable", "Container", "Weapon", "Gem", "Armor", "Reagent", "Projectile", "Trade Goods", "Item Enhancement", "Recipe",
        "Currency", "Quiver", "Quest", "Key", "Permanent", "Miscellaneous" }
    local ARMOR = { [0] = "Miscellaneous", "Cloth", "Leather", "Mail", "Plate", "Cosmetic", "Shield", "Libram", "Idol", "Totem", "Sigil", "Relic" }
    local function IDOf(v)
        if type(v) == "number" then return v end
        if type(v) == "string" then return tonumber(v:match("item:(%d+)")) or tonumber(v) end
        if type(v) == "table" and v.GetItemID then return v:GetItemID() end
    end
    local function Item(v, partial)
        local id = IDOf(v)
        if not id then return nil end
        local name, q, inv, level, cls, sub, icon = HOST.item(id)
        local over = P.items[id]
        if over then name, q, inv, icon = name or over.name, (name and q) or over.quality or q, inv ~= 0 and inv or over.inv or 0, icon or over.icon end
        if not name and not (partial and icon) then return nil end      -- locked in the client files: no name, but an icon and a slot
        name, q = name or "", q or 1
        return { id = id, name = name, quality = q, inv = INV[inv] or "", level = level or 0, cls = cls or 15, sub = sub or 0, icon = icon or 134400,
            link = ("|cnIQ%d:|Hitem:%d::::::::%d:::::::::|h[%s]|h|r"):format(q, id, pl.level, name):gsub("|cnIQ%d:", "|cff" .. (QUALITY[q] or "ffffff")) }
    end
    E.Item = Item
    local I = C_Item
    I.GetItemInfo = function(v)
        local i = Item(v); if not i then return nil end
        return i.name, i.link, i.quality, i.level, i.level, CLASS[i.cls], i.cls == 4 and ARMOR[i.sub] or "", 1, i.inv, i.icon, 0, i.cls, i.sub, 1, 0, nil, false
    end
    I.GetItemInfoInstant = function(v)
        local i = Item(v, true); if not i then return nil end
        return i.id, CLASS[i.cls], i.cls == 4 and ARMOR[i.sub] or "", i.inv, i.icon, i.cls, i.sub
    end
    I.GetItemNameByID = function(v) local i = Item(v); return i and i.name end
    I.GetItemIconByID = function(v) local i = Item(v, true); return i and i.icon end
    I.GetItemQualityByID = function(v) local i = Item(v); return i and i.quality end
    I.GetItemQualityColor = function(q) local h = QUALITY[q] or "ffffff"
        return tonumber(h:sub(1, 2), 16) / 255, tonumber(h:sub(3, 4), 16) / 255, tonumber(h:sub(5, 6), 16) / 255, "ff" .. h end
    I.DoesItemExistByID = function(v) return Item(v) ~= nil end
    I.IsItemDataCachedByID = I.DoesItemExistByID
    I.IsEquippableItem = function(v) local i = Item(v); return i and i.inv ~= "" or false end
    I.RequestLoadItemDataByID = function() end
    I.GetItemSpell = function() end
    I.GetDetailedItemLevelInfo = function(v) local i = Item(v); return i and i.level end
    I.GetItemCount = function(v, bank)
        local id, n = IDOf(v), 0
        for _, x in pairs(P.equipped) do if x.id == id then n = n + 1 end end
        for _, x in ipairs(P.bags) do if x.id == id then n = n + (x.count or 1) end end
        if bank then for _, x in ipairs(P.bank) do if x.id == id then n = n + (x.count or 1) end end end
        return n
    end
    GetItemInfo, GetItemInfoInstant, GetItemIcon, GetItemQualityColor, GetItemCount, IsEquippableItem, GetItemSpell =
        I.GetItemInfo, I.GetItemInfoInstant, I.GetItemIconByID, I.GetItemQualityColor, I.GetItemCount, I.IsEquippableItem, I.GetItemSpell
    local function LinkOf(x) local i = Item(x.id); return i and i.link:gsub("item:(%d+):", "item:%1:" .. (x.ench or "")) or nil end
    function GetInventoryItemID(_, slot) local x = P.equipped[slot]; return x and x.id end
    function GetInventoryItemLink(_, slot) local x = P.equipped[slot]; return x and LinkOf(x) or nil end
    function GetInventoryItemTexture(_, slot) local x = P.equipped[slot]; local i = x and Item(x.id); return i and i.icon end
    function GetInventoryItemQuality(_, slot) local x = P.equipped[slot]; local i = x and Item(x.id); return i and i.quality end
    function GetInventorySlotInfo(n)
        local s = { HeadSlot = 1, NeckSlot = 2, ShoulderSlot = 3, ShirtSlot = 4, ChestSlot = 5, WaistSlot = 6, LegsSlot = 7, FeetSlot = 8, WristSlot = 9, HandsSlot = 10,
            Finger0Slot = 11, Finger1Slot = 12, Trinket0Slot = 13, Trinket1Slot = 14, BackSlot = 15, MainHandSlot = 16, SecondaryHandSlot = 17, RangedSlot = 18, TabardSlot = 19 }
        return s[n] or 0, 136528
    end
    if C_PaperDollInfo then C_PaperDollInfo.GetInventorySlotInfo = GetInventorySlotInfo end
    local C = C_Container
    -- P.bankBag is the bank's own number while its window is one of those shown.
    local function BagItem(bag, slot) if bag == P.bankBag then return P.bank[slot] end return P.bags[bag * 16 + slot] end
    C.GetContainerNumSlots = function(bag) return bag == P.bankBag and 24 or bag >= 0 and bag <= 4 and 16 or 0 end
    C.GetContainerNumFreeSlots = function() return 4, 0 end
    C.GetContainerItemID = function(b, s) local x = BagItem(b, s); return x and x.id end
    C.GetContainerItemLink = function(b, s) local x = BagItem(b, s); return x and LinkOf(x) or nil end
    C.GetContainerItemInfo = function(b, s)
        local x = BagItem(b, s); local i = x and Item(x.id)
        if i then return { iconFileID = i.icon, stackCount = x.count or 1, quality = i.quality, hyperlink = i.link, itemID = i.id, itemName = i.name, isLocked = false, isBound = false, hasNoValue = false } end
    end

    -- tooltips
    local TT = E.classes.GameTooltip.index
    local function ItemLines(i)
        local r, g, b = I.GetItemQualityColor(i.quality)
        local L = { { type = 0, leftText = i.name, leftColor = CreateColor(r, g, b) } }
        if i.inv ~= "" then L[#L + 1] = { type = 0, leftText = _G[i.inv] or "", rightText = i.cls == 4 and ARMOR[i.sub] or nil, leftColor = CreateColor(1, 1, 1), rightColor = CreateColor(1, 1, 1) } end
        if i.level > 1 then L[#L + 1] = { type = 0, leftText = ITEM_MIN_LEVEL:format(i.level), leftColor = CreateColor(1, 1, 1) } end
        L[#L + 1] = { type = 0, leftText = "(stats aren't simulated)", leftColor = CreateColor(0.5, 0.5, 0.5) }
        return L
    end
    local pre, post = {}, {}
    TooltipDataProcessor = TooltipDataProcessor or {}
    TooltipDataProcessor.AddLinePreCall = function(kind, fn) pre[#pre + 1] = fn end
    TooltipDataProcessor.AddLinePostCall = function() end
    TooltipDataProcessor.AddTooltipPreCall = function() end
    TooltipDataProcessor.AddTooltipPostCall = function(kind, fn) post[#post + 1] = { kind, fn } end
    local function Fill(o, data)
        for _, ln in ipairs(data.lines) do
            local skip
            for _, fn in ipairs(pre) do local ok, r = E.Call(fn, o, ln); if ok and r then skip = true end end
            if not skip then
                local c, d = ln.leftColor or { r = 1, g = 1, b = 1 }, ln.rightColor or { r = 1, g = 1, b = 1 }
                if ln.rightText then o:AddDoubleLine(ln.leftText, ln.rightText, c.r, c.g, c.b, d.r, d.g, d.b)
                else o:AddLine(ln.leftText, c.r, c.g, c.b, ln.wrapText) end
            end
        end
        for _, p in ipairs(post) do if p[1] == data.type or p[1] == "ALL" then E.Call(p[2], o, data) end end
        o:Show()
        return true
    end
    TT.SetItemByID = function(o, id)
        local i = Item(id)
        o:ClearLines()
        if not i then o:AddLine("Retrieving item information", 1, 0.13, 0.13); o:Show() return end
        o[0].item = i
        return Fill(o, { type = Enum.TooltipDataType.Item, id = i.id, hyperlink = i.link, lines = ItemLines(i) })
    end
    TT.SetHyperlink = function(o, link)
        local id = IDOf(link)
        if id and tostring(link):find("item:") then return TT.SetItemByID(o, id) end
        o:SetText((tostring(link):match("%[(.-)%]")) or tostring(link), 1, 1, 1)
    end
    TT.SetInventoryItem = function(o, _, slot) local x = P.equipped[slot]; if x then TT.SetItemByID(o, x.id) return true end return false end
    TT.SetBagItem = function(o, b, s) local x = BagItem(b, s); if x then return TT.SetItemByID(o, x.id) end end
    TT.SetSpellByID = function(o, id)
        o:ClearLines()
        local name = P.spells[id] or HOST.spell(id)
        if not name then return end
        return Fill(o, { type = Enum.TooltipDataType.Spell, id = id, lines = { { type = 0, leftText = name },
            { type = 0, leftText = "(spell text isn't simulated)", leftColor = { r = 0.5, g = 0.5, b = 0.5 } } } })
    end
    C_TooltipInfo = C_TooltipInfo or {}
    C_TooltipInfo.GetItemByID = function(id) local i = Item(id); return i and { type = 0, id = id, lines = ItemLines(i) } or nil end

    -- What a slot of one of the game's windows holds: E.tips[method](...) gives the item, or a spell as its second answer.
    E.tips = {}
    local TIPS = { "SetRecipeResultItem", "SetRecipeReagentItem", "SetTradeSkillItem", "SetCraftItem", "SetCraftSpell", "SetMerchantItem", "SetTrainerService", "SetQuestItem", "SetTradePlayerItem", "SetTradeTargetItem" }
    for _, n in ipairs(TIPS) do
        TT[n] = function(o, ...)
            local item, spell = nil, nil
            if E.tips[n] then item, spell = E.tips[n](...) end
            if item then return TT.SetItemByID(o, item) elseif spell then return TT.SetSpellByID(o, spell) end
        end
    end
    -- Blizzard's data mixin would shadow these with lookups that need the server.
    for _, mixin in ipairs({ TooltipDataHandlerMixin or {}, GameTooltipDataMixin or {} }) do
        for _, n in ipairs({ "SetItemByID", "SetHyperlink", "SetInventoryItem", "SetBagItem", "SetSpellByID" }) do mixin[n] = nil end
        for _, n in ipairs(TIPS) do mixin[n] = nil end
    end
    function CreateFontFamily(name, members)
        local pick = members[1]
        for _, m in ipairs(members) do if m.alphabet == "roman" then pick = m end end
        local f = CreateFont(name)
        f:SetFont(pick.file, pick.height, pick.flags or "")
        return f
    end

    -- specs, currencies, money
    if C_SpecializationInfo then C_SpecializationInfo.GetActiveSpecGroup = function() return 1 end end
    function GetNumSpecGroups() return pl.specs or 1 end
    function GetActiveSpecGroup() return 1 end
    local COIN = "|TInterface\\MoneyFrame\\UI-%sIcon:%d:%d:2:0|t"
    function GetCoinTextureString(v, size)
        size = size or 14
        local g, s, c = floor(v / 10000), floor(v / 100) % 100, v % 100
        local t = {}
        if g > 0 then t[#t + 1] = g .. COIN:format("Gold", size, size) end
        if s > 0 then t[#t + 1] = s .. COIN:format("Silver", size, size) end
        if c > 0 or #t == 0 then t[#t + 1] = c .. COIN:format("Copper", size, size) end
        return table.concat(t, " ")
    end
    if C_CurrencyInfo then C_CurrencyInfo.GetCoinTextureString = GetCoinTextureString end

    -- addons
    local list = P.addons      -- { name, title, notes, meta, loaded }
    local function Find(v) if type(v) == "number" then return list[v] end for _, a in ipairs(list) do if a.name:lower() == tostring(v):lower() then return a end end end
    C_AddOns.GetNumAddOns = function() return #list end
    C_AddOns.GetAddOnInfo = function(v) local a = Find(v); if a then return a.name, a.title, a.notes, a.loaded, nil, "INSECURE", false end end
    C_AddOns.GetAddOnMetadata = function(v, f) local a = Find(v); return a and a.meta[f:lower()] end
    C_AddOns.IsAddOnLoaded = function(v) local a = Find(v); return a and a.loaded or false, a and a.loaded or false end
    C_AddOns.GetAddOnEnableState = function(v) local a = Find(v); return a and a.loaded and 2 or 0 end
    C_AddOns.DoesAddOnExist = function(v) return Find(v) ~= nil end
    C_AddOns.LoadAddOn = function(v) local a = Find(v); return a and a.loaded or E.blizzLoaded[v] or false, "MISSING" end
    local function Loaded(v) local a = Find(v); local yes = a and a.loaded or E.blizzLoaded[v] or false; return yes, yes end
    C_AddOns.IsAddOnLoaded = Loaded
    IsAddOnLoaded, GetAddOnMetadata, GetNumAddOns, GetAddOnInfo = C_AddOns.IsAddOnLoaded, C_AddOns.GetAddOnMetadata, C_AddOns.GetNumAddOns, C_AddOns.GetAddOnInfo

    -- chat
    C_ChatInfo.RegisterAddonMessagePrefix = function() return 0 end
    C_ChatInfo.SendAddonMessage = function() return 0 end
    function SendChatMessage(t) HOST.log("chat", "[say] " .. tostring(t)) end
    C_ChatInfo.SendChatMessage = SendChatMessage
    function ChatEdit_InsertLink(l) HOST.log("chat", "[linked to chat] " .. tostring(l)) return true end
    ChatFrameUtil = ChatFrameUtil or {}
    ChatFrameUtil.InsertLink = ChatEdit_InsertLink
    DEFAULT_CHAT_FRAME = CreateFrame("Frame", "ChatFrame1", UIParent)
    DEFAULT_CHAT_FRAME[0].shown = false
    function DEFAULT_CHAT_FRAME:AddMessage(t) HOST.log("chat", tostring(t)) end
    SELECTED_CHAT_FRAME = DEFAULT_CHAT_FRAME
    UIErrorsFrame = CreateFrame("Frame", "UIErrorsFrame", UIParent)
    -- From Blizzard_UIParent, which isn't loaded: the classic tooltip and window placing count with these.
    TOOLTIP_UPDATE_TIME = TOOLTIP_UPDATE_TIME or 0.2
    for k, v in pairs({ DEFAULT_FRAME_WIDTH = 384, TOP_OFFSET = -116, LEFT_OFFSET = 16, CENTER_OFFSET = 384, RIGHT_OFFSET = 768, RIGHT_OFFSET_BUFFER = 80, PANEl_SPACING_X = 32 }) do
        if UIParent:GetAttribute(k) == nil then UIParent:SetAttribute(k, v) end
    end
    UIErrorsFrame[0].shown = false
    function UIErrorsFrame:AddMessage(t) HOST.log("chat", "[screen] " .. tostring(t)) end
    NUM_CHAT_WINDOWS = 1

    Settings = Settings or {}
    local cats = {}
    Settings.RegisterCanvasLayoutCategory = function(panel, name) panel:Hide(); local c = { name = name, panel = panel, ID = name }
        function c:GetID() return self.ID end; function c:SetOrder() end; cats[name] = c; return c, {} end
    Settings.RegisterCanvasLayoutSubcategory = function(_, panel, name) return Settings.RegisterCanvasLayoutCategory(panel, name) end
    Settings.RegisterVerticalLayoutCategory = function(name) return Settings.RegisterCanvasLayoutCategory(CreateFrame("Frame"), name) end
    Settings.RegisterAddOnCategory = function() end
    for _, n in ipairs({ "SetOnValueChangedCallback", "NotifyUpdate" }) do Settings[n] = Settings[n] or function() end end
    Settings.GetCategory = function(id) return cats[id] end
    Settings.OpenToCategory = function(id) HOST.log("chat", "[options page] " .. tostring(id)) end
end

-- Slash commands --------------------------------------------------------
function E.Slash(line)
    local cmd, rest = line:match("^(/%S+)%s*(.-)%s*$")
    if not cmd then return false end
    cmd = cmd:lower()
    if cmd == "/run" or cmd == "/script" then RunScript(rest) return true end
    if cmd == "/reload" then ReloadUI() return true end
    if cmd == "/window" then E.OpenWindow(rest) return true end      -- the toolbar's own, for the game's windows
    for key, fn in pairs(SlashCmdList) do
        for i = 1, 20 do
            local s = rawget(_G, "SLASH_" .. key .. i)
            if not s then break end
            if s:lower() == cmd then E.Call(fn, rest, { SetText = nop, GetText = function() return "" end }); return true end
        end
    end
    HOST.log("chat", "No command " .. cmd)
    return false
end
E.blizzLoaded = {}
function E.Note(t) HOST.log("faked", t) end

-- Loads another addon for its tables: its windows, events and slash commands stay off.
function E.DataOnly(load, name)
    local listeners, updaters, slash, special = {}, {}, {}, #UISpecialFrames
    for s in pairs(E.listeners) do listeners[s] = true end
    for s in pairs(E.updaters) do updaters[s] = true end
    for k in pairs(SlashCmdList) do slash[k] = true end
    local timers = #E.timers
    local kids = #E.root.children
    E.muted = true
    local ok = load(name)
    E.muted = nil
    for s in pairs(E.listeners) do if not listeners[s] then E.listeners[s] = nil end end
    for s in pairs(E.updaters) do if not updaters[s] then E.updaters[s] = nil end end
    for k in pairs(SlashCmdList) do if not slash[k] then SlashCmdList[k] = nil end end
    for i = #E.timers, timers + 1, -1 do E.timers[i] = nil end
    for i = #UISpecialFrames, special + 1, -1 do UISpecialFrames[i] = nil end
    for i = kids + 1, #E.root.children do E.root.children[i].shown = false end
    E.Layout()
    return ok
end
E.templates.GamepadInputSequenceTemplate = { "Frame", { name = "GamepadInputSequenceTemplate", virtual = "true", mixin = "PreviewGamepadMixin" }, {}, "" }
PreviewGamepadMixin = { SetSequence = nop, RegisterOnSequenceComplete = nop, SetOnSequenceCompleteCallback = nop, SetCallback = nop, Reset = nop, Start = nop, Stop = nop }
