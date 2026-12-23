-- Turns the frames into a list of quads and texts for the browser to draw,
-- and mouse and keyboard input from the browser into widget scripts.
local getinfo = debug.getinfo       -- addons use the name debug for their own things
local HOST, E = HOST, ENGINE
local Rect, EffScale, Visible, Fire, FP = E.Rect, E.EffScale, E.Visible, E.Fire, E.FP
local max, min, floor, sort, concat, format = math.max, math.min, math.floor, table.sort, table.concat, string.format
local STRATA = E.STRATA
local LAYER = { BACKGROUND = 1, BORDER = 2, ARTWORK = 3, OVERLAY = 4, HIGHLIGHT = 5 }

---------------------------------------------------------------------------
-- Drawing
---------------------------------------------------------------------------
local function Intersect(a, b)
    if not a then return b end
    return { max(a[1], b[1]), min(a[2], b[2]), min(a[3], b[3]), max(a[4], b[4]) }
end

-- Every visible frame in drawing order: { state, alpha, clip }.
local function Collect()
    local out = {}
    local function Walk(s, alpha, clip, strata, raised)
        if not s.shown or s.edHide then return end
        alpha = s.ignoreParentAlpha and s.alpha or alpha * s.alpha
        strata = s.strata and s.strata ~= "PARENT" and s.strata or strata
        if s.raised then raised = s.raised end
        out[#out + 1] = { s = s, a = alpha, clip = clip, st = STRATA[strata] or 3, r = raised or 0 }
        local kidClip = clip
        if s.clips then
            local l, t, r, b = Rect(s)
            if l then kidClip = Intersect(clip, { l, t, r, b }) end
        end
        for _, c in ipairs(s.children) do Walk(c, alpha, kidClip, strata, raised) end
    end
    Walk(E.root, 1, nil, "MEDIUM", 0)
    for s in pairs(E.orphans) do Walk(s, 1, nil, "MEDIUM", 0) end
    sort(out, function(x, y)
        if x.st ~= y.st then return x.st < y.st end
        if x.r ~= y.r then return x.r < y.r end
        if x.s.level ~= y.s.level then return x.s.level < y.s.level end
        return x.s.id < y.s.id
    end)
    return out
end
E.Collect = Collect

local function Num(v) return format("%.3f", v) end
local function Col(r, g, b, a) return format("[%.4f,%.4f,%.4f,%.4f]", r, g, b, a) end
local function ClipText(c) return c and format("[%.3f,%.3f,%.3f,%.3f]", c[1], c[2], c[3], c[4]) or "null" end

local function ButtonSlotShown(owner, s)
    local slot = s.buttonSlot
    if slot == "texHighlight" then return (owner.hovered or owner.hlLock) and not owner.disabled end
    if slot == "texChecked" then return owner.checked and not (owner.disabled and owner.texDisabledChecked) end
    if slot == "texDisabledChecked" then return owner.checked and owner.disabled end
    if slot == "texPushed" then return owner.pushed and not owner.disabled end
    if slot == "texDisabled" then return owner.disabled end
    if slot == "texNormal" then
        if owner.disabled and owner.texDisabled then return false end
        if owner.pushed and owner.texPushed and not owner.disabled then return false end
    end
    return true
end

local function TextureJSON(s, alpha, clip, owner)
    if not s.tex or s.kind == "MaskTexture" then return end
    local es = EffScale(s)
    if s.kind == "Line" then
        if not (s.p1 and s.p2) then return end
        local function At(p)
            local l, t, r, b = Rect(p[2]); if not l then return end
            local n = p[1]
            local x = n:find("LEFT") and l or n:find("RIGHT") and r or (l + r) / 2
            local y = n:find("TOP") and t or n:find("BOTTOM") and b or (t + b) / 2
            return x + p[3] * es, y + p[4] * es
        end
        local x1, y1 = At(s.p1); local x2, y2 = At(s.p2)
        if not (x1 and x2) then return end
        local c, v = s.color or { 1, 1, 1, 1 }, s.vc or { 1, 1, 1, 1 }
        return format('{"k":"l","id":%d,"t":%s,"p":[%.3f,%.3f,%.3f,%.3f],"w":%.3f,"c":%s,"clip":%s}', s.id, HOST.quote(s.tex), x1, y1, x2, y2,
            (s.thickness or 4) * es, Col(c[1] * v[1], c[2] * v[2], c[3] * v[3], c[4] * v[4] * alpha), ClipText(clip))
    end
    local l, t, r, b = Rect(s)
    if not l or r <= l or t <= b then return end
    local uv = s.uv or { 0, 0, 0, 1, 1, 0, 1, 1 }
    if s.barOf then
        local bar = s.barOf
        local lo, hi = bar.min or 0, bar.max or 1
        local f = hi > lo and max(0, min(1, ((bar.value or lo) - lo) / (hi - lo))) or 0
        if f <= 0 then return end
        l, t, r, b = Rect(bar)
        if not l then return end
        if (bar.orient or "HORIZONTAL") == "HORIZONTAL" then
            if bar.reverse then l = r - (r - l) * f else r = l + (r - l) * f end
            if not (s.tileH) then uv = { uv[1], uv[2], uv[3], uv[4], uv[1] + (uv[5] - uv[1]) * f, uv[6], uv[3] + (uv[7] - uv[3]) * f, uv[8] } end
        else
            if bar.reverse then b = t - (t - b) * f else t = b + (t - b) * f end
        end
    end
    local c, v = s.color or { 1, 1, 1, 1 }, s.vc or { 1, 1, 1, 1 }
    local extra = ""
    if s.gradient then
        local g = s.gradient
        extra = extra .. format(',"g":[%q,%s,%s]', g[1], Col(unpack(g[2])), Col(unpack(g[3])))
    end
    if (s.desat or 0) > 0 then extra = extra .. ',"ds":' .. Num(s.desat) end
    if s.rot and s.rot ~= 0 then extra = extra .. ',"rot":' .. Num(s.rot) end
    if s.blend == "ADD" then extra = extra .. ',"add":1' end
    if s.tileH then extra = extra .. ',"th":1' end
    if s.tileV then extra = extra .. ',"tv":1' end
    if s.wrapH or s.wrapV then extra = extra .. ',"rep":1' end
    if s.slice then extra = extra .. format(',"slice":[%g,%g,%g,%g]', unpack(s.slice)) end
    local mask = s.maskKey
    local mr
    for _, m in ipairs(s.masks or {}) do
        if m.shown and m.tex and m.tex ~= "missing" then
            local ml, mt, mrr, mb = Rect(m)
            if ml then mask, mr = m.tex, format("[%.3f,%.3f,%.3f,%.3f]", ml, mt, mrr, mb) end
        end
    end
    if mask then extra = extra .. ',"m":' .. HOST.quote(mask) .. ',"mr":' .. (mr or format("[%.3f,%.3f,%.3f,%.3f]", l, t, r, b)) end
    return format('{"k":"t","id":%d,"t":%s,"r":[%.3f,%.3f,%.3f,%.3f],"uv":[%.6f,%.6f,%.6f,%.6f,%.6f,%.6f,%.6f,%.6f],"c":%s,"s":%.5f,"clip":%s%s}',
        s.id, HOST.quote(s.tex), l, t, r, b, uv[1], uv[2], uv[3], uv[4], uv[5], uv[6], uv[7], uv[8],
        Col(c[1] * v[1], c[2] * v[2], c[3] * v[3], c[4] * v[4] * alpha), es, ClipText(clip), extra)
end

local function StringJSON(s, alpha, clip, dx, dy)
    if not s.text or s.text == "" then return end
    local l, t, r, b = Rect(s)
    if not l then return end
    local es = EffScale(s)
    local w = (r - l) / es
    local runs, _, h = E.LayoutText(s, (s.w ~= 0 or #s.points > 1) and w or 0)
    if runs == "[]" then return end
    if s.w == 0 and #s.points <= 1 then
        -- the box is as wide as its longest line; nothing to do
    end
    local jv = FP(s, "jv") or "MIDDLE"
    local box = (t - b) / es
    local top = jv == "TOP" and 0 or jv == "BOTTOM" and box - h or (box - h) / 2
    local c = FP(s, "tc") or { 1, 1, 1, 1 }
    local sh, so = FP(s, "shadow"), FP(s, "shadowOff")
    local extra = ""
    if sh and so and (so[1] ~= 0 or so[2] ~= 0) and sh[4] > 0 then
        extra = format(',"sh":[%s,%.3f,%.3f]', Col(sh[1], sh[2], sh[3], sh[4]), so[1], so[2])
    end
    return format('{"k":"s","id":%d,"x":%.3f,"y":%.3f,"s":%.5f,"f":%s,"z":%.3f,"fl":%s,"c":%s,"runs":%s,"clip":%s%s}',
        s.id, l + (dx or 0) * es, t - top * es + (dy or 0) * es, es, HOST.quote(FP(s, "font")), FP(s, "size"), HOST.quote(FP(s, "flags") or ""),
        Col(c[1], c[2], c[3], c[4] * alpha), runs, ClipText(clip), extra)
end

local function EditJSON(s, alpha, clip, out)
    local l, t, r, b = Rect(s)
    if not l then return end
    local es = EffScale(s)
    local ins = s.insets or { 0, 0, 0, 0 }
    local fs = E.EditText(s)
    for _, k in ipairs({ "font", "size", "flags", "tc", "shadow", "shadowOff", "spacing" }) do fs[k] = FP(s, k) end
    if not fs.font then return end
    fs.jh, fs.jv = FP(s, "jh") or "LEFT", s.multi and "TOP" or "MIDDLE"
    local v = s.value or ""
    if s.password then v = ("*"):rep(#v) end
    fs.text = v:gsub("|", "||")
    fs.wrap = s.multi and true or false
    local W = max(1, (r - l) / es - ins[1] - ins[2])
    local textW = s.multi and W or 0
    local runs, tw, h = E.LayoutText(fs, textW)
    local box = (t - b) / es - ins[3] - ins[4]
    local top = s.multi and 0 or (box - fs.size) / 2
    local cur = min(s.cursor or #v, #v)
    local focus = E.focus == s
    local function X(n) return HOST.width(fs.font, fs.size, v:sub(1, n), es * E.pixels) end
    local x0 = 0
    if not s.multi then
        if focus and X(cur) > W then x0 = W - X(cur) end
        if fs.jh == "CENTER" and tw < W then x0 = (W - tw) / 2 elseif fs.jh == "RIGHT" and tw < W then x0 = W - tw end
    end
    local boxClip = Intersect(clip, { l + ins[1] * es - 1, t, r - ins[2] * es + 1, b })
    local X0, Y0 = l + (ins[1] + x0) * es, t - (ins[3] + top) * es
    if focus and s.sel then
        if s.multi then
            out[#out + 1] = format('{"k":"t","id":%d,"t":"white","r":[%.3f,%.3f,%.3f,%.3f],"uv":[0,0,0,1,1,0,1,1],"c":[0.3,0.45,0.9,0.35],"s":1,"clip":%s}',
                fs.id, X0, Y0, X0 + W * es, Y0 - max(h, fs.size) * es, ClipText(boxClip))
        else
            local a, z = min(s.sel[1], s.sel[2]), max(s.sel[1], s.sel[2])
            out[#out + 1] = format('{"k":"t","id":%d,"t":"white","r":[%.3f,%.3f,%.3f,%.3f],"uv":[0,0,0,1,1,0,1,1],"c":[0.3,0.45,0.9,0.6],"s":1,"clip":%s}',
                fs.id, X0 + X(a) * es, Y0 + es, X0 + X(z) * es, Y0 - (fs.size + 1) * es, ClipText(boxClip))
        end
    end
    if runs ~= "[]" then
        local c = fs.tc or { 1, 1, 1, 1 }
        local sh, so, extra = fs.shadow, fs.shadowOff, ""
        if sh and so and sh[4] > 0 and (so[1] ~= 0 or so[2] ~= 0) then extra = format(',"sh":[%s,%.3f,%.3f]', Col(sh[1], sh[2], sh[3], sh[4]), so[1], so[2]) end
        out[#out + 1] = format('{"k":"s","id":%d,"x":%.3f,"y":%.3f,"s":%.5f,"f":%s,"z":%.3f,"fl":%s,"c":%s,"runs":%s,"clip":%s%s}',
            fs.id, X0, Y0, es, HOST.quote(fs.font), fs.size, HOST.quote(fs.flags or ""), Col(c[1], c[2], c[3], c[4] * alpha), runs, ClipText(boxClip), extra)
    end
    if focus and (E.now * 2) % 2 < 1 then
        local cx, cy = X(cur), 0
        if s.multi then
            local _, _, bh, lines = E.LayoutText(setmetatable({ text = (v:sub(1, cur) .. "."):gsub("|", "||") }, { __index = fs }), textW)
            cy = (max(1, lines) - 1) * (fs.size + (fs.spacing or 0))
            local last = v:sub(1, cur):match("[^\n]*$")
            cx = X(cur) - HOST.width(fs.font, fs.size, v:sub(1, cur - #last), es * E.pixels)
            if cx > W then cx = cx % W end
        end
        out[#out + 1] = format('{"k":"t","id":%d,"t":"white","r":[%.3f,%.3f,%.3f,%.3f],"uv":[0,0,0,1,1,0,1,1],"c":[1,1,1,0.9],"s":1,"clip":%s}',
            fs.id, X0 + cx * es, Y0 - cy * es + es, X0 + (cx + 1.5) * es, Y0 - (cy + fs.size + 1) * es, ClipText(boxClip))
    end
end

-- Frames on the same strata and level draw as one: all their BACKGROUND regions,
-- then all their BORDER ones and so on. A tooltip's backdrop depends on it.
function E.Scene()
    local out, list = {}, {}
    E.order = Collect()
    local order = E.order
    local function Flush(from, to)
        sort(list, function(x, y)
            if x.k ~= y.k then return x.k < y.k end
            if x.f ~= y.f then return x.f < y.f end
            return x.i < y.i
        end)
        for _, e in ipairs(list) do
            local f, r = order[e.f], e.r
            local s = f.s
            local a = (r.ignoreParentAlpha and 1 or f.a) * r.alpha
            if E.dim and not E.Own(r) and f.st < 8 then a = a * E.dim end
            local js
            if r.kind == "FontString" then
                local dx, dy
                if r.buttonText and s.pushed and s.pushOff then dx, dy = s.pushOff[1], s.pushOff[2] end
                js = StringJSON(r, a, e.clip, dx, dy)
            else js = TextureJSON(r, a, e.clip, s) end
            if js then out[#out + 1] = js end
        end
        for i = from, to do
            local f = order[i]
            if f.s.kind == "EditBox" and f.a > 0.001 and Rect(f.s) then EditJSON(f.s, E.dim and not E.Own(f.s) and f.a * E.dim or f.a, f.clip, out) end
        end
        list = {}
    end
    local first = 1
    for n, f in ipairs(order) do
        local g = order[first]
        if f.st ~= g.st or f.r ~= g.r or f.s.level ~= g.s.level then Flush(first, n - 1); first = n end
        local s = f.s
        if f.a > 0.001 and Rect(s) then
            local clip = f.clip
            if s.clips and not s.scrollChild then
                local l, t, r, b = Rect(s); clip = Intersect(clip, { l, t, r, b })
            end
            if s.thumb then E.PlaceThumb(s) end
            for i, r in ipairs(s.regions) do
                local layer = r.layer or "ARTWORK"
                if r.shown and not r.edHide and r.alpha > 0 and not r.editText and not (s.layersOff and s.layersOff[layer])
                    and (layer ~= "HIGHLIGHT" or s.hovered or s.hlLock) and (not r.buttonSlot or ButtonSlotShown(s, r)) then
                    list[#list + 1] = { r = r, k = (LAYER[layer] or 3) * 1000 + (r.sub or 0) * 10 + (r.kind == "FontString" and 5 or 0), f = n, i = i, clip = clip }
                end
            end
        end
    end
    if #order > 0 then Flush(first, #order) end
    return "[" .. concat(out, ",") .. "]"
end

---------------------------------------------------------------------------
-- What is under the mouse
---------------------------------------------------------------------------
local function Inside(s, clip, x, y)
    local l, t, r, b = Rect(s)
    if not l then return false end
    if clip and (x < clip[1] or x > clip[3] or y > clip[2] or y < clip[4]) then return false end
    local h, es = s.hit, EffScale(s)
    if h then l, r, t, b = l + (h[1] or 0) * es, r - (h[2] or 0) * es, t - (h[3] or 0) * es, b + (h[4] or 0) * es end
    return x >= l and x < r and y <= t and y > b
end
local function Under(x, y, test)
    local order = E.order or Collect()
    for i = #order, 1, -1 do
        local f = order[i]
        if test(f.s) and Visible(f.s) and Inside(f.s, f.clip, x, y) then return f.s end
    end
end
local function WantsMouse(s) return s.mouse or s.mouseMotion end
local function WantsClick(s) return s.mouse end
local function WantsWheel(s) return s.wheel end

function E.Pick(x, y)       -- the topmost drawn thing at a point, for the inspector
    local order = E.order or Collect()
    for i = #order, 1, -1 do
        local f = order[i]
        if f.a > 0.01 and Inside(f.s, f.clip, x, y) then
            local best, area
            for _, r in ipairs(f.s.regions) do
                if r.shown and not r.edHide and (r.tex or (r.text and r.text ~= "")) and r.kind ~= "MaskTexture" and not r.editText and (not r.buttonSlot or ButtonSlotShown(f.s, r))
                    and (r.layer ~= "HIGHLIGHT") and Inside(r, f.clip, x, y) then
                    local a = (r.r - r.l) * (r.t - r.b)
                    if not best or a <= area then best, area = r, a end
                end
            end
            if best then
                -- the art filling a widget means the widget
                local fa = (f.s.r - f.s.l) * (f.s.t - f.s.b)
                return (area > fa * 0.7 and best.kind ~= "FontString") and f.s or best
            end
            if WantsMouse(f.s) and f.s ~= E.root then return f.s end
        end
    end
end

---------------------------------------------------------------------------
-- Mouse
---------------------------------------------------------------------------
local mouse = E.mouse
mouse.down = {}
local function Hover()
    local s = mouse.x >= 0 and not E.moving and Under(mouse.x, mouse.y, WantsMouse) or (E.moving and E.hover) or nil
    if s == E.hover then return end
    local old = E.hover
    E.hover = s
    E.Paint()
    if old then
        old.hovered = nil
        if old.class.index.Click then E.ButtonFont(old) end
        if not old.disabled or old.motionDisabled then Fire(old, "OnLeave", true) end
    end
    if s then
        s.hovered = true
        if s.class.index.Click then E.ButtonFont(s) end
        if not s.disabled or s.motionDisabled then Fire(s, "OnEnter", true) end
    end
end

function E.StartMove(s)
    local l, t, r, b = Rect(s)
    if not l then return end
    E.moving = { s = s, mode = "move", x = mouse.x, y = mouse.y, l = l, t = t, r = r, b = b }
end
function E.StartSize(s, point)
    local l, t, r, b = Rect(s)
    if not l then return end
    E.moving = { s = s, mode = point, x = mouse.x, y = mouse.y, l = l, t = t, r = r, b = b }
end
local function Drag()
    local m = E.moving
    if not m then return end
    local s, es = m.s, EffScale(m.s)
    local dx, dy = mouse.x - m.x, mouse.y - m.y
    local l, t, r, b = m.l, m.t, m.r, m.b
    if m.mode == "move" then l, t = l + dx, t + dy
    else
        local bo = s.bounds or {}
        local minW, minH, maxW, maxH = (bo[1] or 1) * es, (bo[2] or 1) * es, (bo[3] and bo[3] > 0 and bo[3] or 1e6) * es, (bo[4] and bo[4] > 0 and bo[4] or 1e6) * es
        if m.mode:find("RIGHT") then r = l + max(minW, min(maxW, r + dx - l)) end
        if m.mode:find("LEFT") then l = r - max(minW, min(maxW, r - l - dx)) end
        if m.mode:find("BOTTOM") then b = t - max(minH, min(maxH, t - b - dy)) end
        if m.mode:find("TOP") then t = b + max(minH, min(maxH, t + dy - b)) end
        s.w, s.h = (r - l) / es, (t - b) / es
    end
    s.points = { { point = "TOPLEFT", rel = E.root, relPoint = "TOPLEFT", x = l / es, y = (t - E.screenH) / es } }
    if E.EditDragged then E.EditDragged(s) end
    E.Layout()
end

local function SlideTo(s)
    local l, t, r, b = Rect(s)
    if not l then return end
    local th = s.thumb
    local es = EffScale(s)
    local f
    if (s.orient or "VERTICAL") == "VERTICAL" then
        local h = (th and th.h or 0) * es
        f = (t - h / 2 - mouse.y) / max(1, t - b - h)
    else
        local w = (th and th.w or 0) * es
        f = (mouse.x - l - w / 2) / max(1, r - l - w)
    end
    s.o:SetValue((s.min or 0) + max(0, min(1, f)) * ((s.max or 0) - (s.min or 0)), true)
end

function E.MouseMove(x, y)
    mouse.x, mouse.y = x, y
    for button, d in pairs(mouse.down) do
        if not d.dragging and d.s and (math.abs(x - d.x) > 2 or math.abs(y - d.y) > 2) then
            d.dragging = true
            local s = d.s
            while s and not (s.drag and s.drag[button]) do s = s.isFrame and not s.drag and s.kind == "Frame" and s.parent or nil end
            if s then d.dragS = s; if s.pushed then s.pushed = nil end Fire(s, "OnDragStart", button) end
        end
    end
    Drag()
    if E.sliding then SlideTo(E.sliding) end
    if E.selecting then E.EditClick(E.selecting, x, y, true) end
    Hover()
end

local function ClickSet(s) return s.clicks or { leftbuttonup = true } end
local SHORT = { LeftButton = "leftbutton", RightButton = "rightbutton", MiddleButton = "middlebutton" }

function E.MouseDown(button)
    Hover()
    local s = Under(mouse.x, mouse.y, WantsClick)
    mouse.down[button] = { s = s, x = mouse.x, y = mouse.y, button = button }
    if E.focus and E.focus ~= s and E.focus.autoFocus == false then E.SetFocus(nil) end
    if not s then return end
    local top = s
    while top do if top.toplevel then top.o:Raise() break end top = top.parent end
    if s.kind == "EditBox" then
        if not s.disabled then E.SetFocus(s); E.EditClick(s, mouse.x, mouse.y); E.selecting = s end
    elseif s.kind == "Slider" and button == "LeftButton" and not s.disabled then
        E.sliding = s
        SlideTo(s)
    elseif s.class.index.Click and not s.disabled then
        s.pushed = true
        E.Paint()
        local c = ClickSet(s)
        if c[SHORT[button] .. "down"] or c.anydown then s.o:Click(button, true) end
    end
    if not s.disabled or s.motionDisabled then Fire(s, "OnMouseDown", button) end
end

function E.MouseUp(button)
    local d = mouse.down[button]
    mouse.down[button] = nil
    E.sliding, E.selecting = nil, nil
    if not d or not d.s then E.moving = nil return end
    local s = d.s
    if s.pushed and not s.pushLock then s.pushed = nil; E.Paint() end
    local over = Visible(s) and Under(mouse.x, mouse.y, WantsClick) == s
    if not s.disabled or s.motionDisabled then Fire(s, "OnMouseUp", button, over) end
    if d.dragS then
        Fire(d.dragS, "OnDragStop")
        local t = Under(mouse.x, mouse.y, WantsClick)
        if t and t ~= d.dragS then Fire(t, "OnReceiveDrag") end
    elseif over and s.class.index.Click and not s.disabled then
        local c = ClickSet(s)
        if c[SHORT[button] .. "up"] or c.anyup then
            local last = mouse.last
            if last and last.s == s and last.b == button and E.now - last.t < 0.35 and E.HasScriptSet(s, "OnDoubleClick") then
                mouse.last = nil
                Fire(s, "OnDoubleClick", button)
            else
                mouse.last = { s = s, b = button, t = E.now }
                s.o:Click(button, false)
            end
        end
    end
    E.moving = nil
    E.order = nil
    Hover()
end

-- What a click or the wheel would land on, as a path and how far across it: lets a
-- second session repeat the clicks even when an edit has moved things.
function E.MouseSpot(wheel)
    local s = Under(mouse.x, mouse.y, wheel and WantsWheel or WantsClick)
    local l, t, r, b
    if s then l, t, r, b = Rect(s) end
    if not l or r <= l or t <= b then return nil, mouse.x, mouse.y end
    return E.Path(s), (mouse.x - l) / (r - l), (mouse.y - b) / (t - b)
end
function E.MoveToSpot(path, x, y)
    local s = path and E.Find(path)
    if path and not s then return false end
    if s then
        local l, t, r, b = Rect(s)
        if not l then return false end
        x, y = l + x * (r - l), b + y * (t - b)
    end
    E.MouseMove(x, y)
    return true
end

function E.Wheel(delta)
    local s = Under(mouse.x, mouse.y, WantsWheel)
    if s then Fire(s, "OnMouseWheel", delta) end
    E.order = nil
    Hover()
end

---------------------------------------------------------------------------
-- Keyboard
---------------------------------------------------------------------------
function E.EditClick(s, x, y, extend)
    local l, t = Rect(s)
    local v, es = s.value or "", EffScale(s)
    local fs = E.EditText(s)
    if not fs.font then return end
    local ins = s.insets or { 0, 0, 0, 0 }
    local want = (x - l) / es - ins[1]
    if fs.jh == "CENTER" and not s.multi then
        local W = (s.r - s.l) / es - ins[1] - ins[2]
        want = want - max(0, (W - HOST.width(fs.font, fs.size, v, es * E.pixels)) / 2)
    end
    local from, to = 0, #v
    if s.multi then
        local row = floor(((t - y) / es - ins[3]) / (fs.size + (fs.spacing or 0)))
        for _ = 1, row do local n = v:find("\n", from + 1, true); if not n then break end from = n end
        to = (v:find("\n", from + 1, true) or #v + 1) - 1
    end
    local pos = from
    for n = 1, E.U8Len(v:sub(from + 1, to)) do
        local p = from + E.U8Pos(v:sub(from + 1, to), n)
        local mid = (HOST.width(fs.font, fs.size, v:sub(from + 1, p), es * E.pixels) + HOST.width(fs.font, fs.size, v:sub(from + 1, pos), es * E.pixels)) / 2
        if want < mid then break end
        pos = p
    end
    if extend then
        local a = s.anchorPos or s.cursor or 0
        s.sel = a ~= pos and { a, pos } or nil
    else s.anchorPos, s.sel = pos, nil end
    s.cursor = pos
    E.Paint()
end

function E.Char(text)
    if E.focus and not E.focus.disabled then E.TypeInto(E.focus, text, true) return true end
    return false
end

local function Step(v, p, d)
    p = p + d
    while p > 0 and p < #v do
        local b = v:byte(p + 1)
        if b < 128 or b >= 192 then break end
        p = p + d
    end
    return max(0, min(#v, p))
end

function E.Key(key, ctrl, shift)
    local s = E.focus
    if s then
        local v, c = s.value or "", s.cursor or 0
        Fire(s, "OnKeyDown", key)
        local function Move(p)
            if shift then s.anchorPos = s.sel and s.anchorPos or c; s.sel = s.anchorPos ~= p and { s.anchorPos, p } or nil else s.sel = nil end
            s.cursor = p; s.blink = 0; E.Paint()
        end
        if key == "ESCAPE" then Fire(s, "OnEscapePressed"); if E.focus == s and not E.HasScriptSet(s, "OnEscapePressed") then E.SetFocus(nil) end
        elseif key == "ENTER" then if s.multi then E.TypeInto(s, "\n", true) else Fire(s, "OnEnterPressed") end
        elseif key == "TAB" then Fire(s, "OnTabPressed")
        elseif key == "BACKSPACE" or key == "DELETE" then
            if not s.sel then local p = Step(v, c, key == "DELETE" and 1 or -1); if p == c then return true end s.sel = { c, p } end
            local n = s.numeric; s.numeric = nil
            E.TypeInto(s, "", true); s.numeric = n
        elseif key == "LEFT" then Move(Step(v, c, -1)); Fire(s, "OnArrowPressed", key)
        elseif key == "RIGHT" then Move(Step(v, c, 1)); Fire(s, "OnArrowPressed", key)
        elseif key == "HOME" then Move(0)
        elseif key == "END" then Move(#v)
        elseif key == "A" and ctrl then s.o:HighlightText()
        else Fire(s, "OnArrowPressed", key) end
        return true
    end
    for i = #(E.order or {}), 1, -1 do
        local f = E.order[i].s
        if f.keyboard and Visible(f) and E.HasScriptSet(f, "OnKeyDown") then
            f.propagate = f.propagate or false
            Fire(f, "OnKeyDown", key)
            if not f.propagate then return true end
        end
    end
    if key == "ESCAPE" then
        local closed = false
        if StaticPopup_EscapePressed then
            local ok, hit = E.Call(StaticPopup_EscapePressed)
            if ok and hit then return true end
        end
        for _, name in ipairs(UISpecialFrames or {}) do
            local f = _G[name]
            if f and f:IsShown() then f:Hide(); closed = true end
        end
        return closed
    end
end

---------------------------------------------------------------------------
-- One frame of the game
---------------------------------------------------------------------------
local sizes = {}
local function Sizes()      -- OnSizeChanged, for whatever ended up a different size
    for _ = 1, 4 do
        local again = false
        local order = Collect()
        for _, f in ipairs(order) do
            local s = f.s
            if s.scripts and s.scripts.OnSizeChanged or s.builtin and s.builtin.OnSizeChanged or s.scrollChild then
                local l, t, r, b = Rect(s)
                if l then
                    local es = EffScale(s)
                    local w, h = floor((r - l) / es * 100 + 0.5) / 100, floor((t - b) / es * 100 + 0.5) / 100
                    if s.lastW ~= w or s.lastH ~= h then
                        s.lastW, s.lastH = w, h
                        again = true
                        Fire(s, "OnSizeChanged", w, h)
                    end
                end
                if s.scrollChild then E.ScrollRange(s) end
            end
            if s.kind == "EditBox" and s.multi then      -- grows with its text
                local fs = E.EditText(s)
                if fs.font and s.o:GetWidth() > 0 then
                    local ins = s.insets or { 0, 0, 0, 0 }
                    fs.text, fs.wrap = (s.value or ""):gsub("|", "||"), true
                    local _, _, h = E.LayoutText(fs, max(1, s.o:GetWidth() - ins[1] - ins[2]))
                    h = max(h, fs.size) + ins[3] + ins[4]
                    if #s.points < 3 and math.abs((s.h or 0) - h) > 0.5 and (s.scrollOf or s.h == 0) then s.h = h; E.Layout(); again = true end
                end
            end
        end
        if not again then break end
    end
end

function E.Tick(dt)
    E.now = E.now + dt
    if #E.timers > 0 then
        local due = {}
        for i = #E.timers, 1, -1 do
            if E.timers[i].at <= E.now then due[#due + 1] = table.remove(E.timers, i) end
        end
        sort(due, function(a, b) if a.at ~= b.at then return a.at < b.at end return a.n < b.n end)
        for _, t in ipairs(due) do if not t.cancelled then E.Call(t.fn) end end
    end
    for s in pairs(E.pendingText or {}) do end
    local order = E.order or Collect()
    for _, f in ipairs(order) do
        if f.s.pendingChange then f.s.pendingChange = nil; E.EditChanged(f.s, false) end
    end
    local run = {}
    for s in pairs(E.updaters) do run[#run + 1] = s end
    for _, s in ipairs(run) do if Visible(s) then Fire(s, "OnUpdate", dt) end end
    if next(E.playing) then E.Animate(dt) end
    if E.focus then
        local phase = floor(E.now * 2)
        if phase ~= E.blinkPhase then E.blinkPhase = phase; E.Paint() end
    end
    if E.dirty or E.count ~= E.editCount then E.ApplyEdits() end
    if E.dirty then Sizes(); E.ApplyEdits() end
    if E.dirty then
        E.order = nil
        E.dirty = false
        local js = E.Scene()
        if mouse.x >= 0 then Hover() end
        return js
    end
end

function E.FireEvent(ev, ...)
    local l = {}
    for s in pairs(E.listeners) do if s.allEvents or (s.events and s.events[ev]) then l[#l + 1] = s end end
    sort(l, function(a, b) return a.id < b.id end)
    for _, s in ipairs(l) do Fire(s, "OnEvent", ev, ...) end
end

---------------------------------------------------------------------------
-- The inspector
---------------------------------------------------------------------------
local byID = setmetatable({}, { __mode = "v" })
E.byID = byID
local function Q(v) return HOST.quote(v) end
local function Label(s)
    if s.name then return s.name end
    if s.parentKey then return "." .. s.parentKey end
    local p = s.parent and s.parent.o
    if p then
        for k, v in pairs(p) do if v == s.o and type(k) == "string" then return "." .. k end end
    end
    if s.kind == "FontString" and s.text and s.text ~= "" then return '"' .. (s.text:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "")):sub(1, 40) .. '"' end
    if s.fs and s.fs.text then return '"' .. s.fs.text:sub(1, 40) .. '"' end
    return ""
end
E.Label = Label
-- Made by the addon being worked on, not by the ones shown with it? Something a shared
-- function made for it, on one of its own frames, counts.
function E.Own(s)
    local src = s.src
    if not src or not src[1] then return false end
    if not E.ownPrefix then return true end
    if s.own ~= nil then return s.own end
    local own = src[1]:sub(1, #E.ownPrefix) == E.ownPrefix
    if not own and s.parent and E.Own(s.parent) then
        for i = 2, #src do own = own or src[i]:sub(1, #E.ownPrefix) == E.ownPrefix end
    end
    s.own = own
    return own
end
local function FromAddon(s) return s.src and #s.src > 0 or E.gameWindows[s] end
E.gameWindows = {}      -- the game's own windows on show
-- Frames of yours, and what they sit in; of the rest, just the window itself.
local function HasOwn(s, seen)
    if seen[s] ~= nil then return seen[s] end
    local yes = E.Own(s)
    for _, list in ipairs({ s.regions or {}, s.children or {} }) do
        for _, c in ipairs(list) do if HasOwn(c, seen) then yes = true end end
    end
    seen[s] = yes
    return yes
end
function E.Tree()
    local out = {}
    local seen, mixed = {}, E.ownPrefix and E.others
    local function Walk(s, depth)
        if mixed and depth > 0 and not HasOwn(s, seen) then return end
        byID[s.id] = s
        out[#out + 1] = format('[%d,%d,%s,%s,%d,%d]', s.id, depth, Q(s.intrinsic or s.kind), Q(Label(s)), Visible(s) and 1 or 0, (not mixed or E.Own(s)) and 1 or 0)
        if s.isFrame then
            for _, r in ipairs(s.regions) do if not r.editText then Walk(r, depth + 1) end end
            for _, c in ipairs(s.children) do Walk(c, depth + 1) end
        end
    end
    for _, c in ipairs(E.root.children) do
        if FromAddon(c) and (c.w > 1 or #c.points > 0) or (c.shown and c.o == GameTooltip) then Walk(c, 0) end
    end
    return "[" .. concat(out, ",") .. "]"
end
function E.Describe(id)
    local s = byID[id]
    if not s then return "null" end
    local o = s.o
    local rows = {}
    local function Add(k, v) if v ~= nil then rows[#rows + 1] = "[" .. Q(k) .. "," .. Q(tostring(v)) .. "]" end end
    local function N(v) return v and (format("%.1f", v):gsub("%.0$", "")) or "?" end
    Add("Type", s.intrinsic or s.kind)
    Add("Name", s.name or (Label(s) ~= "" and Label(s) or nil))
    local l, t, r, b = Rect(s)
    if l then Add("Size", N(o:GetWidth()) .. " x " .. N(o:GetHeight())) end
    for _, p in ipairs(s.points) do
        local rel = p.rel == s.parent and "parent" or p.rel == E.root and "screen" or p.rel and (Label(p.rel) ~= "" and Label(p.rel) or p.rel.kind) or "screen"
        Add("Anchor", p.point .. " to " .. rel .. " " .. p.relPoint .. "  (" .. N(p.x + (p.dx or 0)) .. ", " .. N(p.y + (p.dy or 0)) .. ")")
        if p.src and p.src[1] then Add("  set at", p.src[1]) end
    end
    if s.isFrame then Add("Strata, level", E.Strata(s) .. ", " .. s.level) else Add("Layer", (s.layer or "ARTWORK") .. ", " .. (s.sub or 0)) end
    if s.text then
        Add("Text", s.text)
        Add("Font", (FP(s, "font") or "?") .. ", " .. N(FP(s, "size")) .. " " .. (FP(s, "flags") or ""))
        Add("Font object", s.fontObject and s.fontObject.name)
        local c = FP(s, "tc"); if c then Add("Colour", format("%.2f, %.2f, %.2f, %.2f", c[1], c[2], c[3], c[4])) end
    end
    if s.atlas then Add("Atlas", s.atlas) elseif s.file then Add("Texture", s.file) end
    if s.color then Add("Fill", format("%.2f, %.2f, %.2f, %.2f", unpack(s.color))) end
    if s.vc then Add("Tint", format("%.2f, %.2f, %.2f, %.2f", unpack(s.vc))) end
    if s.alpha ~= 1 then Add("Alpha", N(s.alpha)) end
    if s.scripts then
        local names = {}
        for k in pairs(s.scripts) do names[#names + 1] = k end
        sort(names)
        for _, k in ipairs(names) do
            local fn = s.scripts[k].main
            local i = fn and getinfo(fn, "S")
            local f = i and i.source:match("^@Interface/AddOns/(.+)$")
            Add(k, f and (f .. ":" .. i.linedefined) or "yes")
        end
    end
    local src = {}
    for i, v in ipairs(s.src or {}) do src[i] = Q(v) end
    local rect = l and format("[%.3f,%.3f,%.3f,%.3f]", l, t, r, b) or "null"
    return format('{"id":%d,"rows":[%s],"src":[%s],"rect":%s,%s}', s.id, concat(rows, ","), concat(src, ","), rect, E.DescribeEdit(s))
end
function E.PickAt(x, y, whole)
    local s = E.Pick(x, y)
    if not s then return "null" end
    if whole then s = E.Whole(s) end
    byID[s.id] = s
    return E.Describe(s.id)
end
-- The biggest addon window on screen: what "Fit" fits.
-- What Fit shows: the largest window; shown with others, all of yours and the game's.
function E.MainRect()
    local best, area, main
    for _, c in ipairs(E.root.children) do
        if FromAddon(c) and Visible(c) then
            local l, t, r, b = Rect(c)
            local a = l and (r - l) * (t - b) or 0
            if a > (area or 0) and r - l < E.screenW * 0.98 then best, area, main = { l, t, r, b }, a, c end
        end
    end
    if best and E.others then
        local function Join(list, least)
            for _, c in ipairs(list) do
                local l, t, r, b = Rect(c)
                if l and c ~= main and FromAddon(c) and (E.Own(c) or E.gameWindows[c]) and Visible(c) and (r - l) * (t - b) > area * least and r - l < E.screenW * 0.98 then
                    best = { math.min(best[1], l), math.max(best[2], t), math.max(best[3], r), math.min(best[4], b) }
                end
            end
        end
        Join(E.root.children, .1)
        Join(main.children, .03)
    end
    return best and format("[%.3f,%.3f,%.3f,%.3f]", unpack(best)) or "null"
end
