-- Builds frames from XML: Blizzard's templates and addons' own .xml files.
-- A node is { tag, attributes, children, text }, parsed on the Python side.
local HOST, E = HOST, ENGINE
local ipairs, pairs, type, tonumber = ipairs, pairs, type, tonumber
local templates, intrinsics = E.templates, E.intrinsics
-- Like the client, a template is found whatever its capitals: Blizzard's own files mix WoWClassicScrollBar and WowClassicScrollBar.
local anyCase = {}

local function Bool(v) return v == "true" or v == "1" end
local function Num(v) return tonumber(v) end
local function Global(path)
    local v = _G
    for part in path:gmatch("[^%.]+") do
        if type(v) ~= "table" then return nil end
        v = v[part]
    end
    return v
end
local function Kid(node, tag)
    for _, k in ipairs(node[3]) do if k[1] == tag then return k end end
end
local function XY(node)     -- <Size x y>, <Size><AbsDimension x y/></Size>
    local a = node[2]
    if a.x or a.y then return Num(a.x) or 0, Num(a.y) or 0 end
    local d = Kid(node, "AbsDimension")
    if d then return Num(d[2].x) or 0, Num(d[2].y) or 0 end
    return 0, 0
end
local function Color(node)
    local a = node[2]
    local named = a.color or a.name
    if named then
        local c = Global(named)
        if type(c) == "table" and c.r then return c.r, c.g, c.b, Num(a.a) or c.a or 1 end
    end
    return Num(a.r) or 0, Num(a.g) or 0, Num(a.b) or 0, Num(a.a) or 1
end
local function Text(v)
    local g = type(v) == "string" and rawget(_G, v)
    return type(g) == "string" and g or v
end

---------------------------------------------------------------------------
-- Scripts
---------------------------------------------------------------------------
local ARGS = {
    OnEvent = "event, ...", OnUpdate = "elapsed", OnClick = "button, down", PreClick = "button, down", PostClick = "button, down",
    OnMouseDown = "button", OnMouseUp = "button, upInside", OnMouseWheel = "delta", OnValueChanged = "value, userInput", OnTextChanged = "userInput",
    OnEnter = "motion", OnLeave = "motion", OnDragStart = "button", OnSizeChanged = "w, h", OnVerticalScroll = "offset", OnHorizontalScroll = "offset",
    OnScrollRangeChanged = "xrange, yrange", OnChar = "text", OnKeyDown = "key", OnKeyUp = "key", OnAttributeChanged = "name, value",
    OnHyperlinkClick = "link, text, button", OnHyperlinkEnter = "link, text", OnHyperlinkLeave = "link, text", OnMinMaxChanged = "min, max",
    OnDoubleClick = "button", OnCursorChanged = "x, y, w, h", OnFinished = "requested", OnColorSelect = "r, g, b", OnTooltipSetDefaultAnchor = "",
}
local function Scripts(o, node)
    local s = o[0]
    for _, k in ipairs(node[3]) do
        local name, a, body = k[1], k[2], k[4]
        local fn
        if a["function"] then
            local path = a["function"]       -- "" is how a file switches an inherited script off
            fn = path == "" and function() end or function(...) local f = Global(path); if f then return f(...) end end
        elseif a.method then
            local m = a.method
            fn = function(self, ...) local f = self[m]; if f then return f(self, ...) end end
        elseif body and body:find("%S") then
            local args = ARGS[name] or "..."
            local chunk, err = loadstring("return function(self" .. (args ~= "" and ", " .. args or "") .. ")\n" .. body .. "\nend", "@" .. (E.xmlPath or "xml"))
            if chunk then fn = chunk() else E.Error(err) end
        end
        if fn and s.applyingIntrinsic then E.Builtin(s, name, fn, a.intrinsicOrder == "postcall")
        elseif fn then
            s.scripts = s.scripts or {}
            local old = s.scripts[name] and s.scripts[name].main
            local inherit = a.inherit
            if old and inherit == "append" then
                o:SetScript(name, function(...) old(...); fn(...) end)
            elseif old and inherit == "prepend" then
                o:SetScript(name, function(...) fn(...); old(...) end)
            else
                o:SetScript(name, fn)
            end
        end
    end
end

---------------------------------------------------------------------------
-- Building
---------------------------------------------------------------------------
-- Anchors can name siblings made later, so they wait until the whole tree
-- exists; then OnLoad runs, children first.
local jobs = {}         -- stack of { anchors = {}, loads = {} }
function E.Begin() jobs[#jobs + 1] = { anchors = {}, loads = {} } end
function E.End(o)
    local job = jobs[#jobs]
    jobs[#jobs] = nil
    for _, fn in ipairs(job.anchors) do E.Call(fn) end
    for _, s in ipairs(job.loads) do E.Fire(s, "OnLoad") end
    if o then
        E.Fire(o[0], "OnLoad")
        if o[0].isFrame and E.Visible(o[0]) and E.HasScriptSet(o[0], "OnShow") then E.Fire(o[0], "OnShow") end
    end
end
function E.Finish(o)    -- a region or animation group made from a template by hand
    if o[0].pendingJob then o[0].pendingJob = nil; E.End(o) end
end

local function RelKey(o, key)   -- "$parent.TextLeft1"
    local cur = o
    for part in key:gmatch("[^%.]+") do
        if part:lower() == "$parent" then cur = cur:GetParent() else cur = cur[part] end
        if cur == nil then return nil end
    end
    return cur
end
local function Anchors(o, node)
    local s = o[0]
    o:ClearAllPoints()
    for _, k in ipairs(node[3]) do
        if k[1] == "Anchor" then
            local a = k[2]
            local x, y = Num(a.x) or 0, Num(a.y) or 0
            local off = Kid(k, "Offset")
            if off then x, y = XY(off) end
            local rel = s.parent and s.parent.o
            if a.relativeKey then rel = RelKey(o, a.relativeKey)
            elseif a.relativeTo then
                local n = a.relativeTo:gsub("%$[pP]arent", s.parent and s.parent.name or "")
                rel = _G[n]
            end
            local point = a.point or "TOPLEFT"
            if rel and rel ~= o then o:SetPoint(point, rel, a.relativePoint or point, x, y)
            elseif not s.parent then o:SetPoint(point, nil, a.relativePoint or point, x, y) end
        end
    end
end

local Create, Apply
local BUTTON_ART = { NormalTexture = "Normal", PushedTexture = "Pushed", DisabledTexture = "Disabled", HighlightTexture = "Highlight",
    CheckedTexture = "Checked", DisabledCheckedTexture = "DisabledChecked" }
local BUTTON_FONT = { NormalFont = "Normal", HighlightFont = "Highlight", DisabledFont = "Disabled" }
local REGIONS = { Texture = "Texture", FontString = "FontString", MaskTexture = "MaskTexture", Line = "Line" }

local function Region(parent, node, kind, layer, sub)
    local a = node[2]
    local r
    if kind == "FontString" then r = parent:CreateFontString(a.name, layer)
    elseif kind == "MaskTexture" then r = parent:CreateMaskTexture(a.name, layer, nil, sub)
    elseif kind == "Line" then r = parent:CreateLine(a.name, layer, nil, sub)
    else r = parent:CreateTexture(a.name, layer, nil, sub) end
    Apply(r, node)
    local s = r[0]
    jobs[#jobs].loads[#jobs[#jobs].loads + 1] = s
    return r
end

local handlers = {}
function handlers.Size(o, k) local x, y = XY(k); if x ~= 0 or not o[0].w then o:SetWidth(x) end; if y ~= 0 then o:SetHeight(y) end end
function handlers.Anchors(o, k) local j = jobs[#jobs]; o[0].xmlAnchored = true; j.anchors[#j.anchors + 1] = function() Anchors(o, k) end end
function handlers.KeyValues(o, k)
    for _, kv in ipairs(k[3]) do
        local a = kv[2]
        local v, t = a.value, a.type
        if t == "number" then v = tonumber(v) elseif t == "boolean" then v = v == "true" elseif t == "global" then v = Global(v) elseif t == "nil" then v = nil end
        local key = a.key
        if a.keyType == "number" then key = tonumber(key) end
        if key ~= nil then o[key] = v end
    end
end
function handlers.Attributes(o, k)
    for _, kv in ipairs(k[3]) do
        local a, v = kv[2], kv[2].value
        if a.type == "number" then v = tonumber(v) elseif a.type == "boolean" then v = v == "true" end
        o:SetAttribute(a.name, v)
    end
end
function handlers.Layers(o, k)
    for _, layer in ipairs(k[3]) do
        if layer[1] == "Layer" then
            local lv, sub = layer[2].level or "ARTWORK", Num(layer[2].textureSubLevel) or 0
            for _, r in ipairs(layer[3]) do
                if REGIONS[r[1]] then Region(o, r, REGIONS[r[1]], lv, sub) end
            end
        end
    end
end
function handlers.Frames(o, k)
    for _, f in ipairs(k[3]) do Create(f, o) end
end
function handlers.Scripts(o, k) Scripts(o, k) end
function handlers.ScrollChild(o, k)
    for _, f in ipairs(k[3]) do local c = Create(f, o); if c then o:SetScrollChild(c) end end
end
function handlers.TexCoords(o, k)
    local a, r = k[2], Kid(k, "Rect")
    if r then
        local b = r[2]
        o:SetTexCoord(Num(b.ULx) or 0, Num(b.ULy) or 0, Num(b.LLx) or 0, Num(b.LLy) or 0, Num(b.URx) or 0, Num(b.URy) or 0, Num(b.LRx) or 0, Num(b.LRy) or 0)
    else o:SetTexCoord(Num(a.left) or 0, Num(a.right) or 1, Num(a.top) or 0, Num(a.bottom) or 1) end
end
function handlers.Color(o, k)
    if o[0].kind == "FontString" then o:SetTextColor(Color(k))
    elseif o[0].tex and o[0].tex ~= "white" then o:SetVertexColor(Color(k))
    elseif o.SetColorTexture then o:SetColorTexture(Color(k)) end
end
function handlers.Gradient(o, k)
    local a, b = Kid(k, "MinColor"), Kid(k, "MaxColor")
    if a and b then
        local r, g, bl, al = Color(a)
        local r2, g2, b2, a2 = Color(b)
        o:SetGradient(k[2].orientation or "HORIZONTAL", { r = r, g = g, b = bl, a = al }, { r = r2, g = g2, b = b2, a = a2 })
    end
end
function handlers.Shadow(o, k)
    local c, off = Kid(k, "Color"), Kid(k, "Offset")
    if c then o:SetShadowColor(Color(c)) end
    if off then o:SetShadowOffset(XY(off)) end
end
function handlers.HitRectInsets(o, k)
    local a = k[2]
    local b = Kid(k, "AbsInset"); if b then a = b[2] end
    o:SetHitRectInsets(Num(a.left) or 0, Num(a.right) or 0, Num(a.top) or 0, Num(a.bottom) or 0)
end
function handlers.TextInsets(o, k) local a = (Kid(k, "AbsInset") or k)[2]; if o.SetTextInsets then o:SetTextInsets(Num(a.left) or 0, Num(a.right) or 0, Num(a.top) or 0, Num(a.bottom) or 0) end end
function handlers.PushedTextOffset(o, k) o:SetPushedTextOffset(XY(k)) end
function handlers.ResizeBounds(o, k)
    local a, b = Kid(k, "minResize") or Kid(k, "MinResize"), Kid(k, "maxResize") or Kid(k, "MaxResize")
    local x, y, x2, y2 = 0, 0, nil, nil
    if a then x, y = XY(a) end
    if b then x2, y2 = XY(b) end
    o:SetResizeBounds(x, y, x2, y2)
end
function handlers.ButtonText(o, k)
    local fs = Region(o, k, "FontString", "ARTWORK")
    o:SetFontString(fs)
    if k[2].text and fs:GetFont() then fs:SetText(Text(k[2].text)) end
end
function handlers.ThumbTexture(o, k) o:SetThumbTexture(Region(o, k, "Texture", "OVERLAY")) end
function handlers.BarTexture(o, k) o:SetStatusBarTexture(Region(o, k, "Texture", "ARTWORK")) end
function handlers.BarColor(o, k) if o.SetStatusBarColor then o:SetStatusBarColor(Color(k)) end end
handlers.FontString = function(o, k)
    if o[0].kind == "EditBox" then
        local a = k[2]
        if a.inherits then o:SetFontObject(Global(a.inherits)) end
        if a.font then o:SetFont(a.font, Num(a.height) or 12, a.outline == "NORMAL" and "OUTLINE" or "") end
        if a.justifyH then o:SetJustifyH(a.justifyH) end
        local c = Kid(k, "Color"); if c then o:SetTextColor(Color(c)) end
    end
end
function handlers.Animations(o, k)
    for _, g in ipairs(k[3]) do
        if g[1] == "AnimationGroup" then
            local a = g[2]
            local grp = o:CreateAnimationGroup()
            E.ApplyAnim(grp, g)
            if a.parentKey then o[a.parentKey] = grp end
            if a.name then _G[(a.name:gsub("%$[pP]arent", o[0].name or ""))] = grp end
        end
    end
end
for tag, slot in pairs(BUTTON_ART) do
    handlers[tag] = function(o, k)
        if not o["Set" .. slot .. "Texture"] then return end
        local t = Region(o, k, "Texture", slot == "Highlight" and "HIGHLIGHT" or "ARTWORK")
        if slot == "Highlight" and not k[2].alphaMode then t:SetBlendMode(t[0].blend or "ADD") end
        local old = o[0]["tex" .. slot]
        if old and old ~= t[0] then old.o:Hide() end
        o["Set" .. slot .. "Texture"](o, t)
        if slot == "Checked" or slot == "DisabledChecked" then t[0].sub = 1 end
    end
end
for tag, slot in pairs(BUTTON_FONT) do
    handlers[tag] = function(o, k) local f = Global(k[2].style or k[2].inherits or ""); if f and o["Set" .. slot .. "FontObject"] then o["Set" .. slot .. "FontObject"](o, f) end end
end

function E.ApplyAnim(grp, node)
    local a = node[2]
    if a.inherits then for n in a.inherits:gmatch("[^,%s]+") do if templates[n] then E.ApplyAnim(grp, templates[n]) end end end
    if a.mixin then for n in a.mixin:gmatch("[^,%s]+") do local m = Global(n); if type(m) == "table" then for k, v in pairs(m) do grp[k] = v end end end end
    if a.looping then grp:SetLooping(a.looping) end
    if a.setToFinalAlpha then grp:SetToFinalAlpha(Bool(a.setToFinalAlpha)) end
    for _, k in ipairs(node[3]) do
        if k[1] == "Scripts" then Scripts(grp, k)
        elseif k[1] == "KeyValues" then handlers.KeyValues(grp, k)
        elseif E.classes[k[1]] then
            local b = k[2]
            local an = grp:CreateAnimation(k[1])
            if b.parentKey then grp[b.parentKey] = an end
            an:SetDuration(Num(b.duration) or 0); an:SetOrder(Num(b.order) or 1); an:SetStartDelay(Num(b.startDelay) or 0); an:SetEndDelay(Num(b.endDelay) or 0)
            if k[1] == "Alpha" then an:SetFromAlpha(Num(b.fromAlpha) or 0); an:SetToAlpha(Num(b.toAlpha) or 0) end
            if b.childKey then an[0].childKey = b.childKey; local c = grp[0].parent.o[b.childKey]; if E.IsObject(c) then an[0].target = c[0] end end
            local sc = Kid(k, "Scripts"); if sc then Scripts(an, sc) end
        end
    end
end

local missingTemplate = {}
function E.Inherit(o, names)
    if #jobs == 0 or (not o[0].isFrame and not o[0].inXML) then E.Begin(); o[0].pendingJob = true end
    for n in names:gmatch("[^,%s]+") do
        local t = templates[n]
        if t then Apply(o, t)
        elseif o[0].kind == "FontString" and E.IsObject(_G[n]) then o:SetFontObject(_G[n])
        elseif not missingTemplate[n] then
            missingTemplate[n] = true
            HOST.log("missing", "template " .. n)
        end
    end
end

Apply = function(o, node)
    local s, a = o[0], node[2]
    local kind = s.kind
    s.inXML = true
    if a.inherits then
        for n in a.inherits:gmatch("[^,%s]+") do
            if templates[n] then Apply(o, templates[n])
            elseif E.IsObject(_G[n]) and o.SetFontObject then o:SetFontObject(_G[n])
            elseif not missingTemplate[n] then missingTemplate[n] = true; HOST.log("missing", "template " .. n) end
        end
    end
    for _, key in ipairs({ "mixin", "secureMixin" }) do
        if a[key] then
            for n in a[key]:gmatch("[^,%s]+") do
                local m = Global(n)
                if type(m) == "table" then for k, v in pairs(m) do o[k] = v end end
            end
        end
    end
    if a.id then s.userID = Num(a.id) end
    if a.parentKey and s.parent then s.parentKey = a.parentKey; s.parent.o[a.parentKey] = o end
    if a.parentArray and s.parent then
        local p = s.parent.o
        p[a.parentArray] = p[a.parentArray] or {}
        table.insert(p[a.parentArray], o)
    end
    if a.alpha then o:SetAlpha(Num(a.alpha)) end
    if a.scale then o:SetScale(Num(a.scale)) end
    if a.hidden then s.shown = not Bool(a.hidden); E.Layout() end
    if s.isFrame then
        if a.frameStrata then s.strata = a.frameStrata end
        if a.useParentLevel and s.parent then s.level = s.parent.level end
        if a.frameLevel then E.ShiftLevel(s, Num(a.frameLevel) - s.level) end
        if a.toplevel then s.toplevel = Bool(a.toplevel) end
        if a.movable then s.movable = Bool(a.movable) end
        if a.resizable then s.resizable = Bool(a.resizable) end
        if a.enableMouse then o:EnableMouse(Bool(a.enableMouse)) end
        if a.enableMouseClicks then o:SetMouseClickEnabled(Bool(a.enableMouseClicks)) end
        if a.enableMouseMotion then o:SetMouseMotionEnabled(Bool(a.enableMouseMotion)) end
        if a.enableKeyboard then s.keyboard = Bool(a.enableKeyboard) end
        if a.clampedToScreen then s.clamped = Bool(a.clampedToScreen) end
        if a.clipChildren then s.clips = Bool(a.clipChildren) end
        if a.registerForDrag then o:RegisterForDrag(a.registerForDrag) end
        if a.registerForClicks and o.RegisterForClicks then o:RegisterForClicks(a.registerForClicks) end
        if a.motionScriptsWhileDisabled then s.motionDisabled = Bool(a.motionScriptsWhileDisabled) end
        if a.checked and o.SetChecked then o:SetChecked(Bool(a.checked)) end
        if kind == "EditBox" then
            if a.font then o:SetFontObject(_G[a.font]) end
            if a.letters then o:SetMaxLetters(Num(a.letters)) end
            if a.autoFocus then o:SetAutoFocus(Bool(a.autoFocus)) end
            if a.multiLine then o:SetMultiLine(Bool(a.multiLine)) end
            if a.numeric then o:SetNumeric(Bool(a.numeric)) end
        elseif kind == "Slider" or kind == "StatusBar" then
            if a.orientation then o:SetOrientation(a.orientation) end
            if a.minValue or a.maxValue then o:SetMinMaxValues(Num(a.minValue) or 0, Num(a.maxValue) or 0) end
            if a.valueStep then s.step = Num(a.valueStep) end
            if a.obeyStepOnDrag then s.obey = Bool(a.obeyStepOnDrag) end
            if a.defaultValue then o:SetValue(Num(a.defaultValue)) end
            if a.drawLayer and s.bar then s.bar.layer = a.drawLayer end
        end
    elseif kind == "FontString" then
        if a.font and E.IsObject(_G[a.font]) then o:SetFontObject(_G[a.font])
        elseif a.font then o:SetFont(a.font, Num(a.height) or 12, a.outline == "THICK" and "THICKOUTLINE" or a.outline == "NORMAL" and "OUTLINE" or "") end
        if a.justifyH then s.jh = a.justifyH end
        if a.justifyV then s.jv = a.justifyV end
        if a.wordwrap then s.wrap = Bool(a.wordwrap) end
        if a.maxLines then s.maxLines = Num(a.maxLines) end
        if a.spacing then s.spacing = Num(a.spacing) end
    else
        if a.horizTile then s.tileH = Bool(a.horizTile) end
        if a.vertTile then s.tileV = Bool(a.vertTile) end
        if a.file then o:SetTexture(a.file, s.tileH and "REPEAT", s.tileV and "REPEAT") end
        if a.atlas then o:SetAtlas(a.atlas, Bool(a.useAtlasSize)) end
        if a.alphaMode then o:SetBlendMode(a.alphaMode) end
        if a.desaturated then o:SetDesaturated(Bool(a.desaturated)) end
        if a.rotation then s.rot = math.rad(Num(a.rotation)) end
        if kind == "MaskTexture" then
            for _, k in ipairs(node[3]) do
                if k[1] == "MaskedTextures" then
                    local parent = s.parent.o
                    local j = jobs[#jobs]
                    j.anchors[#j.anchors + 1] = function()
                        for _, m in ipairs(k[3]) do
                            local t = m[2].childKey and RelKey(parent, m[2].childKey) or m[2].target and _G[(m[2].target:gsub("%$[pP]arent", s.parent.name or ""))]
                            if t then t:AddMaskTexture(o) end
                        end
                    end
                end
            end
        end
    end
    if Bool(a.setAllPoints) then o:SetAllPoints() end
    for _, k in ipairs(node[3]) do
        local h = handlers[k[1]]
        if h then h(o, k) end
    end
    if a.text then
        if kind == "FontString" then if E.FP(s, "font") then o:SetText(Text(a.text)) end
        elseif o.SetText then o:SetText(Text(a.text)) end
    end
    -- A texture nobody anchored covers its parent; a string sits in the middle.
    if not s.isFrame and #s.points == 0 and not s.xmlAnchored and s.parent and node[2].virtual == nil then
        if kind == "FontString" then
            if not s.buttonText then o:SetPoint("CENTER") end
        elseif kind ~= "Line" then o:SetAllPoints() end
    end
end
E.Apply = Apply

function E.NativeOf(name)
    local node = intrinsics[name]
    local tag = node[1]
    if intrinsics[tag] and tag ~= name then return E.NativeOf(tag) end
    return tag
end

local function ParentIn(a)       -- its own parent, or the one a template names
    if a.parent then return a.parent end
    for n in (a.inherits or ""):gmatch("[^,%s]+") do
        local p = templates[n] and ParentIn(templates[n][2])
        if p then return p end
    end
end

-- A frame node inside a file or a <Frames> block.
Create = function(node, parent)
    local tag, a = node[1], node[2]
    local own = not parent and ParentIn(a)
    if own then parent = _G[own] end
    local ok, o = pcall(function()
        local o, s, intrinsic = E.MakeFrame(tag, a.name, parent)
        if intrinsic then
            local s = o[0]
            s.applyingIntrinsic = true
            Apply(o, intrinsics[intrinsic])
            s.applyingIntrinsic = nil
        end
        Apply(o, node)
        return o
    end)
    if not ok then E.Error(o) return nil end
    local j = jobs[#jobs]
    j.loads[#j.loads + 1] = o[0]
    return o
end

---------------------------------------------------------------------------
-- Files
---------------------------------------------------------------------------
local function MakeFont(node)
    local a = node[2]
    if not a.name then return end
    local f = CreateFont(a.name)
    local s = f[0]
    if a.inherits and E.IsObject(_G[a.inherits]) then f:SetFontObject(_G[a.inherits]) end
    local src = node
    if node[1] == "FontFamily" then
        for _, m in ipairs(node[3]) do
            if m[1] == "Member" and m[2].alphabet == "roman" then src = Kid(m, "Font") or node end
        end
    end
    local b = src[2]
    if b.font then
        s.font, s.size = b.font, Num(b.height) or 12
        local flags = {}
        if b.outline == "NORMAL" then flags[1] = "OUTLINE" elseif b.outline == "THICK" then flags[1] = "THICKOUTLINE" end
        if b.monochrome == "true" then flags[#flags + 1] = "MONOCHROME" end
        s.flags = table.concat(flags, ", ")
    elseif b.height then s.size = Num(b.height) end
    if b.justifyH then s.jh = b.justifyH end
    if b.justifyV then s.jv = b.justifyV end
    if b.spacing then s.spacing = Num(b.spacing) end
    for _, k in ipairs(src[3]) do
        if k[1] == "Color" then f:SetTextColor(Color(k)) elseif k[1] == "Shadow" then handlers.Shadow(f, k) end
    end
end

function E.LoadXML(path, addon, ns)
    if path:lower():match("%.lua$") then return E.LoadLua(path, addon, ns) end       -- <Include> takes these too
    local root = HOST.xml(path)
    if not root then HOST.log("missing", "file " .. path) return end
    local dir = path:match("^(.*)/[^/]*$") or ""
    local function Walk(node)
        for _, k in ipairs(node[3]) do
            local tag, a = k[1], k[2]
            if tag == "Script" or tag == "Include" then
                if a.file then
                    local f = HOST.resolve(dir, a.file)
                    if tag == "Script" then E.LoadLua(f, addon, ns) else E.LoadXML(f, addon, ns) end
                elseif k[4] then
                    local fn, err = loadstring(k[4], "@" .. path)
                    if fn then E.Call(fn, addon, ns) else E.Error(err) end
                end
            elseif tag == "ScopedModifier" then Walk(k)
            elseif tag == "Font" or tag == "FontFamily" then MakeFont(k)
            elseif a.intrinsic == "true" then templates[a.name] = k; anyCase[a.name:lower()] = k; intrinsics[a.name] = k
            elseif a.virtual == "true" then templates[a.name] = k; anyCase[a.name:lower()] = k
            elseif E.lazy then
                if a.name then E.lazy[a.name] = { k, path } end      -- a Blizzard window: made if something asks for it
            elseif tag ~= "KeyValues" then
                E.xmlPath = path
                E.Begin()
                local o = Create(k, nil)
                E.End()
            end
        end
    end
    Walk(root)
end

-- C_XMLUtil.GetTemplateInfo: scroll lists ask it how tall a row is.
function E.TemplateInfo(name)
    local node = templates[name]
    if not node then return nil end
    local info = { type = node[1], width = 0, height = 0, keyValues = {}, inherits = node[2].inherits, sourceLocation = "" }
    local function Walk(n)
        for p in (n[2].inherits or ""):gmatch("[^,%s]+") do if templates[p] then Walk(templates[p]) end end
        for _, k in ipairs(n[3]) do
            if k[1] == "Size" then local w, h = XY(k); info.width, info.height = w > 0 and w or info.width, h > 0 and h or info.height
            elseif k[1] == "KeyValues" then for _, v in ipairs(k[3]) do info.keyValues[#info.keyValues + 1] = { key = v[2].key, value = v[2].value, type = v[2].type or "string" } end end
        end
    end
    Walk(node)
    return info
end
function E.LoadLua(path, addon, ns)
    local src = HOST.read(path)
    if not src then HOST.log("missing", "file " .. path) return end
    local fn, err = E.Compile(src, "@" .. path)
    if not fn then E.Error(err) return end
    -- Blizzard's files can be modules: what one returns is what import(".Name") gives another.
    local before, at = import, path:match("^(.*/)")
    function import(name) return E.modules[at .. name:gsub("^%.", ""):gsub("%.", "/")] end
    local ok, got = E.Call(fn, addon, ns)
    import = before
    if ok and got ~= nil then E.modules[(path:gsub("%.lua$", ""))] = got end
end
E.modules = {}

-- A template or mixin from a part of Blizzard's UI that isn't loaded: read the file that
-- makes it. Frames in it stay unmade.
local fetched = {}
function E.Fetch(kind, name)
    local path = E.canFetch and HOST.definer(kind, name)
    if not path or fetched[path] then return nil end
    fetched[path] = true
    local tracing, muted, lazy, file = E.tracing, E.muted, E.lazy, E.xmlPath
    E.tracing, E.muted, E.lazy = nil, true, {}
    -- For one function only new names are kept, so nothing already running is replaced.
    local had = {}
    if kind == "function" then for k, v in next, _G do had[k] = v end end
    E.BeginBlizzard()
    if path:lower():match("%.xml$") then E.LoadXML(path, path:match("AddOns/([^/]+)"), {}) else E.LoadLua(path, path:match("AddOns/([^/]+)"), {}) end
    E.EndBlizzard()
    for k, v in next, had do if rawget(_G, k) ~= v then rawset(_G, k, v) end end
    -- The rest of its part of the UI isn't there, so a function that needs it answers with nothing.
    if kind == "function" then
        for k, v in next, _G do
            if had[k] == nil and type(v) == "function" and type(k) == "string" then
                rawset(_G, k, function(...)
                    local got = { pcall(v, ...) }
                    if got[1] then return unpack(got, 2, table.maxn(got)) end
                    E.NoteUse(k)
                end)
            end
        end
    end
    E.tracing, E.muted, E.lazy, E.xmlPath = tracing, muted, lazy, file
    return true
end
setmetatable(templates, { __index = function(t, k)
    if type(k) ~= "string" then return nil end
    if anyCase[k:lower()] then return anyCase[k:lower()] end
    if E.Fetch("template", k) then return rawget(t, k) end
end })

-- Makes one of Blizzard's own windows by name.
function E.Summon(name)
    local e = E.lazy and E.lazy[name] or E.lazyDone and E.lazyDone[name]
    if not e or e.busy then return nil end
    e.busy = true
    local lazy = E.lazy
    E.lazy, E.xmlPath = nil, e[2]
    local tracing = E.tracing
    E.tracing = nil
    E.Begin()
    local o = Create(e[1], nil)
    E.End()
    E.lazy, E.tracing = lazy, tracing
    return o
end
