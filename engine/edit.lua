-- The editor. An edit never calls into the addon: it's a layer on top of what the addon
-- set, put back after every redraw, so undo gives back whatever the addon wants now.
--
-- E.edits is a list of { path =, all =, label =, props }: `path` finds the piece again
-- after a reload, `all` means every piece the same line of code made (all rows of a list).
-- props: p = { TOPLEFT = { dx, dy } } offsets on top of the addon's anchors, and
-- w, h, text, font, size, flags, jh, tc, color, vc, alpha, bg, bc, hide.
local HOST, E = HOST, ENGINE
local Rect, EffScale, FP, Label = E.Rect, E.EffScale, E.FP, E.Label
local floor, concat, format, sort = math.floor, table.concat, string.format, table.sort
local RAW = { "w", "h", "text", "font", "size", "flags", "jh", "tc", "color", "vc", "alpha" }
local ONLY = { text = true, color = true }      -- only where the addon has one
local PIECES = { "TopLeftCorner", "TopRightCorner", "BottomLeftCorner", "BottomRightCorner", "TopEdge", "BottomEdge", "LeftEdge", "RightEdge" }

local function Q(v) return HOST.quote(v) end
local function J(v)
    local t = type(v)
    if t == "table" then
        local out = {}
        if #v > 0 or next(v) == nil then for i, x in ipairs(v) do out[i] = J(x) end return "[" .. concat(out, ",") .. "]" end
        for k, x in pairs(v) do out[#out + 1] = Q(k) .. ":" .. J(x) end
        return "{" .. concat(out, ",") .. "}"
    elseif t == "number" then return format("%.10g", v)
    elseif t == "boolean" then return tostring(v)
    elseif t == "nil" then return "null" end
    return Q(v)
end
local function Round(v) return floor(v + 0.5) end
local function N(v) return (format("%.2f", v):gsub("%.?0+$", "")) end

---------------------------------------------------------------------------
-- Finding a piece again
---------------------------------------------------------------------------
local function Field(s)     -- the name its parent keeps it under
    local p = s.parent and s.parent.o
    if not p then return end
    if s.parentKey and p[s.parentKey] == s.o then return s.parentKey end
    local best
    for k, v in pairs(p) do if v == s.o and type(k) == "string" and (not best or k < best) then best = k end end
    return best
end
local function List(s, parent) return s.isFrame and parent.children or parent.regions end
local function Path(s)
    local out = {}
    while s do
        if s.name and rawget(_G, s.name) == s.o then table.insert(out, 1, "$" .. s.name) return concat(out, " > ") end
        local p = s.parent
        if not p then return nil end
        local key = Field(s)
        if key then table.insert(out, 1, "." .. key)
        else
            local n = 0
            for _, c in ipairs(List(s, p)) do
                if c.kind == s.kind then n = n + 1 end
                if c == s then break end
            end
            table.insert(out, 1, (s.isFrame and "f:" or "r:") .. s.kind .. ":" .. n)
        end
        s = p
    end
end
E.Path = Path
local function Find(path)
    local s
    for part in (path .. " > "):gmatch("(.-) > ") do
        local c, rest = part:sub(1, 1), part:sub(2)
        local o
        if c == "$" then o = rawget(_G, rest)
        elseif not s then return nil
        elseif c == "." then o = rawget(s.o, rest)
        else
            local kind, n = part:match("^%a:(.-):(%d+)$")
            local left = tonumber(n)
            for _, x in ipairs((c == "f" and s.children or s.regions) or {}) do
                if x.kind == kind then left = left - 1; if left == 0 then o = x.o break end end
            end
        end
        s = type(o) == "table" and type(o[0]) == "table" and o[0] or nil
        if not s then return nil end
    end
    return s
end
E.Find = Find

local function Same(a, b)       -- made by the same line, in the same place of its own parent
    if a == b then return true end
    if not a or not b or not a.src or not b.src or E.SrcKey(a) ~= E.SrcKey(b) then return false end
    if a.parent == b.parent then return Field(a) == Field(b) or not Field(a) or not Field(b) end
    return Same(a.parent, b.parent)
end
local function Twins(s)
    local out = {}
    for _, o in ipairs(E.bySrc[E.SrcKey(s) or ""] or {}) do if Same(s, o) then out[#out + 1] = o end end
    if #out == 0 then out[1] = s end
    return out
end
E.Twins = Twins

local function Locked(s)
    if not s.src or #s.src == 0 then return "Made by Blizzard's code, so there's nothing in the addon to change." end
    if not E.Own(s) then return "Part of " .. s.src[1]:match("^[^/]+") .. ". Only your own addon's pieces can be changed." end
    if s.kind == "GameTooltip" then return "The game sizes tooltips from their text." end
end
-- A click on a button's label or art means the button.
function E.Whole(s)
    while s.parent and s.parent ~= E.root do
        local p = s.parent
        local piece = s.buttonText or s.buttonSlot
        if not piece and not s.isFrame and s.src and p.src then
            piece = #s.src > 0 and concat(s.src, "|") == concat(p.src, "|")
            if not piece and p.o.backdropInfo then
                piece = p.o.Center == s.o
                for _, k in ipairs(PIECES) do piece = piece or p.o[k] == s.o end
            end
        end
        if not piece then break end
        s = p
    end
    return s
end

---------------------------------------------------------------------------
-- Applying
---------------------------------------------------------------------------
E.edits = {}
local target, hits, applied, base = {}, {}, {}, {}

local function Merge(s, from)
    local t = target[s] or { p = {} }
    target[s] = t
    for k, v in pairs(from) do
        if k == "p" then for point, d in pairs(v) do t.p[point] = d end
        elseif k == "bg" or k == "bc" then
            for _, name in ipairs(k == "bg" and { "Center" } or PIECES) do
                local r = s.o[name]
                if type(r) == "table" and r[0] then Merge(r[0], { vc = v }) end
            end
            t[k] = v
        elseif k ~= "path" and k ~= "all" and k ~= "label" then t[k] = v end
    end
end
local function Resolve()
    target, hits, E.editCount = {}, {}, E.count
    for pass = 1, 2 do      -- a change to one piece beats a change to all of them
        for i, e in ipairs(E.edits) do
            if (e.all and 1 or 2) == pass then
                local rep = Find(e.path)
                hits[i] = rep and (e.all and Twins(rep) or { rep }) or {}
                for _, s in ipairs(hits[i]) do Merge(s, e) end
            end
        end
    end
end
function E.ApplyEdits()
    if E.count ~= E.editCount then Resolve() end
    local changed
    for s, t in pairs(target) do
        local on = applied[s] or {}
        applied[s], base[s] = on, base[s] or {}
        for _, k in ipairs(RAW) do
            local want = t[k]
            if want ~= nil and s[k] ~= want and not (ONLY[k] and s[k] == nil) then
                base[s][k] = { v = s[k] }
                s[k], on[k], changed = want, want, true
            end
        end
        for _, p in ipairs(s.points) do
            local d = t.p[p.point]
            local x, y = d and d[1] or 0, d and d[2] or 0
            if (p.dx or 0) ~= x or (p.dy or 0) ~= y then p.dx, p.dy, changed = x, y, true end
        end
        if (s.edHide or false) ~= (t.hide or false) then s.edHide, changed = t.hide or nil, true end
    end
    if changed then E.Layout() end
end
function E.SetEdits(list)
    for s, on in pairs(applied) do
        for k, v in pairs(on) do if s[k] == v then s[k] = base[s][k].v end end
        for _, p in ipairs(s.points) do p.dx, p.dy = nil, nil end
        s.edHide = nil
    end
    applied, base = {}, {}
    E.edits = list
    Resolve()
    E.ApplyEdits()
    E.Layout()
end
-- Dragging a window in Use mode sets fresh anchors: keep them clear of the edit's offset.
function E.EditDragged(s)
    local t = target[s]
    for _, p in ipairs(s.points) do
        local d = t and t.p[p.point]
        if d then p.x, p.y, p.dx, p.dy = p.x - d[1], p.y - d[2], d[1], d[2] end
    end
end

---------------------------------------------------------------------------
-- Editing
---------------------------------------------------------------------------
local function Entry(s, all)
    all = all and #Twins(s) > 1 or false
    for i, e in ipairs(E.edits) do
        if (e.all or false) == all then for _, o in ipairs(hits[i] or {}) do if o == s then return e end end end
    end
    local path = Path(s)
    if not path then return nil end
    local label = Label(s.parent and s.parent.fs == s and s.parent or s)      -- a button's text goes by the button
    local e = { path = path, all = all, label = label ~= "" and label or s.intrinsic or s.kind }
    E.edits[#E.edits + 1] = e
    return e
end
local function SetsWidth(s, axis)       -- do the anchors alone give the size on this axis?
    local lo, hi, mid
    for _, p in ipairs(s.points) do
        local n = p.point
        if axis == "w" then
            if n:find("LEFT") then lo = true elseif n:find("RIGHT") then hi = true else mid = true end
        else
            if n:find("TOP") then lo = true elseif n:find("BOTTOM") then hi = true else mid = true end
        end
    end
    return lo and hi or (mid and (lo or hi) and s[axis] == 0)
end
-- Moves the four edges by whole units of the piece's own scale (y up).
function E.EditRect(id, all, dl, dt, dr, db)
    local s = E.byID[id]
    if not s or Locked(s) then return false end
    local l, t, r, b = Rect(s)
    if not l then return false end
    local es = EffScale(s)
    dl, dt, dr, db = Round(dl / es), Round(dt / es), Round(dr / es), Round(db / es)
    local w, h = (r - l) / es, (t - b) / es
    if w + dr - dl < 1 then if dl ~= 0 then dl = Round(w - 1) + dr else dr = 1 - Round(w) end end
    if h + dt - db < 1 then if db ~= 0 then db = Round(h - 1) + dt else dt = 1 - Round(h) end end
    if dl == 0 and dt == 0 and dr == 0 and db == 0 then return false end
    local e = Entry(s, all)
    if not e then return false end
    if #s.points > 0 and not (s.scrollOf and s.scrollOf.scrollChild == s) then
        e.p = e.p or {}
        local now = target[s] and target[s].p or {}
        for _, p in ipairs(s.points) do
            local n = p.point
            local x = n:find("LEFT") and dl or n:find("RIGHT") and dr or (dl + dr) / 2
            local y = n:find("TOP") and dt or n:find("BOTTOM") and db or (dt + db) / 2
            local d = now[n] or { 0, 0 }
            if x ~= 0 or y ~= 0 then e.p[n] = { d[1] + x, d[2] + y } end
        end
    end
    if dr ~= dl and not SetsWidth(s, "w") then e.w = Round(w + dr - dl) end
    if dt ~= db and not SetsWidth(s, "h") then e.h = Round(h + dt - db) end
    return true
end
function E.EditSet(id, all, key, value)
    local s = E.byID[id]
    if not s or Locked(s) then return false end
    local axis, point = key:match("^([xy]):(%u+)$")
    if (key == "w" or key == "h") and SetsWidth(s, key) then
        local es = EffScale(s)
        local l, t, r, b = Rect(s)
        if not l then return false end
        if key == "w" then return E.EditRect(id, all, 0, 0, value * es - (r - l), 0) end
        return E.EditRect(id, all, 0, 0, 0, (t - b) - value * es)
    end
    local e = Entry(s, all)
    if not e then return false end
    if axis then
        for _, p in ipairs(s.points) do
            if p.point == point then
                local now = target[s] and target[s].p[point] or { 0, 0 }
                e.p = e.p or {}
                e.p[point] = axis == "x" and { value - p.x, now[2] } or { now[1], value - p.y }
            end
        end
    elseif key == "hide" then e.hide = value or nil
    else e[key] = value end
    return true
end

function E.EditReset(id, key)
    local s = E.byID[id]
    local axis, point = key:match("^([xy]):(%u+)$")
    for i, e in ipairs(E.edits) do
        for _, o in ipairs(hits[i] or {}) do
            if o == s then
                if not axis then e[key] = nil
                elseif e.p and e.p[point] then e.p[point] = axis == "x" and { 0, e.p[point][2] } or { e.p[point][1], 0 } end
                break
            end
        end
    end
end

---------------------------------------------------------------------------
-- What the page shows
---------------------------------------------------------------------------
local function At(s, key) return s.at and s.at[key] end
local function Colour(c) return c and { c[1], c[2], c[3], c[4] or 1 } end
local function RelName(s, p)
    if p.rel == s.parent then return "parent" elseif p.rel == E.root or not p.rel then return "screen" end
    local n = Label(p.rel)
    return n ~= "" and n or p.rel.kind
end
local function Fields(s)
    local out = {}
    local function Add(o, sec, key, label, type, value, src)
        if value == nil then return end
        E.byID[o.id] = o
        local t = target[o]
        local point = key:match("^[xy]:(%u+)$")
        local edited = false
        if t then
            if point then
                local d = t.p[point]
                edited = d and d[key:sub(1, 1) == "x" and 1 or 2] ~= 0 or false
            else edited = t[key] ~= nil end
        end
        out[#out + 1] = { id = o.id, sec = sec, key = key, label = label, type = type, value = value, src = src or {}, edited = edited }
    end
    local o = s.o
    local l, t, r, b = Rect(s)
    if not (s.scrollOf and s.scrollOf.scrollChild == s) then
        for _, p in ipairs(s.points) do
            local sec = p.point .. " to " .. RelName(s, p) .. " " .. p.relPoint
            Add(s, sec, "x:" .. p.point, "X", "number", p.x + (p.dx or 0), p.src)
            Add(s, sec, "y:" .. p.point, "Y", "number", p.y + (p.dy or 0), p.src)
        end
    end
    if l then
        local es = EffScale(s)
        Add(s, "Size", "w", "Width", "number", floor((r - l) / es * 10 + 0.5) / 10, At(s, "w"))
        Add(s, "Size", "h", "Height", "number", floor((t - b) / es * 10 + 0.5) / 10, At(s, "h"))
    end
    local fs = s.kind == "FontString" and s or s.fs
    if fs and fs.text and not Locked(fs) then
        Add(fs, "Text", "text", "Text", "text", fs.text, At(fs, "text"))
        Add(fs, "Text", "font", "Font", "font", FP(fs, "font"), At(fs, "font"))
        Add(fs, "Text", "size", "Size", "number", FP(fs, "size"), At(fs, "font"))
        Add(fs, "Text", "flags", "Outline", "outline", FP(fs, "flags") or "", At(fs, "font"))
        Add(fs, "Text", "tc", "Colour", "colour", Colour(FP(fs, "tc")) or { 1, 1, 1, 1 }, At(fs, "tc") or At(fs, "font"))
        if fs == s then Add(fs, "Text", "jh", "Align", "align", FP(fs, "jh") or "CENTER", At(fs, "jh")) end
    end
    if s.color then Add(s, "Look", "color", "Fill", "colour", Colour(s.color), At(s, "color"))
    elseif not s.isFrame and s.kind ~= "FontString" then Add(s, "Look", "vc", "Tint", "colour", Colour(s.vc) or { 1, 1, 1, 1 }, At(s, "vc")) end
    if s.isFrame and o.backdropInfo then
        local c, e = o.Center, o.TopEdge
        if type(c) == "table" and c[0] then Add(s, "Look", "bg", "Background", "colour", Colour(c[0].vc) or { 1, 1, 1, 1 }, At(c[0], "vc")) end
        if type(e) == "table" and e[0] then Add(s, "Look", "bc", "Border", "colour", Colour(e[0].vc) or { 1, 1, 1, 1 }, At(e[0], "vc")) end
    end
    Add(s, "Look", "alpha", "Opacity", "percent", s.alpha, At(s, "alpha"))
    Add(s, "Look", "hide", "Hide", "check", s.edHide or false, {})
    return out
end
function E.DescribeEdit(s)
    local locked = Locked(s)
    local parents, near = {}, {}
    local p = s
    while p and p ~= E.root do
        E.byID[p.id] = p
        local n = Label(p)
        table.insert(parents, 1, { p.id, n ~= "" and n or p.intrinsic or p.kind })
        p = p.parent
    end
    if s.parent then
        for _, list in ipairs({ s.parent.regions or {}, s.parent.children or {} }) do
            for _, c in ipairs(list) do
                if c ~= s and c.shown and not c.edHide and #near < 300 and (c.isFrame or c.tex or (c.text and c.text ~= "")) then
                    local l, t, r, b = Rect(c)
                    if l then near[#near + 1] = { l, t, r, b } end
                end
            end
        end
        if s.parent ~= E.root then local l, t, r, b = Rect(s.parent); if l then near[#near + 1] = { l, t, r, b } end end
    end
    local others = {}
    if not locked then
        for _, o in ipairs(Twins(s)) do
            if o ~= s and #others < 100 and E.Visible(o) then local l, t, r, b = Rect(o); if l then others[#others + 1] = { l, t, r, b } end end
        end
    end
    local one = false
    for i, e in ipairs(E.edits) do if not e.all then for _, o in ipairs(hits[i] or {}) do one = one or o == s end end end
    return '"scale":' .. J(EffScale(s)) .. ',"locked":' .. J(locked or false) .. ',"twins":' .. (locked and 1 or #Twins(s)) .. ',"one":' .. J(one)
        .. ',"parents":' .. J(parents) .. ',"near":' .. J(near) .. ',"others":' .. J(others) .. ',"fields":' .. J(locked and {} or Fields(s))
end

local NAMES = { w = "Width", h = "Height", text = "Text", font = "Font", size = "Font size", flags = "Outline", jh = "Align", tc = "Text colour", color = "Fill",
    vc = "Tint", alpha = "Opacity", bg = "Background", bc = "Border", hide = "Hidden" }
local ORDER = { "w", "h", "text", "font", "size", "flags", "tc", "jh", "color", "vc", "bg", "bc", "alpha", "hide" }
local function Show(k, v)
    if v == nil then return "not set" end
    if type(v) == "table" then return format("%s, %s, %s, %s", N(v[1]), N(v[2]), N(v[3]), N(v[4] or 1)) end
    if type(v) == "number" then return N(v) end
    if v == "" and k == "flags" then return "none" end
    return tostring(v)
end
function E.Changes()
    local out = {}
    for i, e in ipairs(E.edits) do
        local s = hits[i] and hits[i][1]
        if s then E.byID[s.id] = s end
        local rows = {}
        local points = {}
        for n in pairs(e.p or {}) do points[#points + 1] = n end
        sort(points)
        for _, n in ipairs(points) do
            local d, from, to, src = e.p[n], "?", N(e.p[n][1]) .. ", " .. N(e.p[n][2]) .. " further", {}
            for _, p in ipairs(s and s.points or {}) do
                if p.point == n then from, to, src = N(p.x) .. ", " .. N(p.y), N(p.x + d[1]) .. ", " .. N(p.y + d[2]), p.src or {} end
            end
            if d[1] ~= 0 or d[2] ~= 0 then rows[#rows + 1] = { key = "p:" .. n, name = "Position (" .. n .. ")", from = from, to = to, src = src } end
        end
        for _, k in ipairs(ORDER) do
            if e[k] ~= nil then
                local o, bk = s, k
                if s and k == "bg" then o, bk = s.o.Center[0], "vc" elseif s and k == "bc" then o, bk = s.o.TopEdge[0], "vc" end
                local b = o and base[o] and base[o][bk]
                local from = b and b.v
                if o and b and from == nil then from = FP(o, bk) ~= e[k] and FP(o.fontObject, bk) or nil end
                if (k == "w" or k == "h") and (from or 0) == 0 then from = nil end
                rows[#rows + 1] = { key = k, name = NAMES[k], from = k == "hide" and "shown" or from == nil and (k == "w" or k == "h") and "fits its text" or Show(k, from),
                    to = k == "hide" and "hidden" or Show(k, e[k]), src = o and (At(o, bk) or (k == "size" or k == "flags") and At(o, "font") or k == "tc" and At(o, "font")) or {} }
            end
        end
        out[#out + 1] = { id = s and s.id or 0, label = e.label, path = e.path, all = e.all or false, of = s and #Twins(s) or 1, n = hits[i] and #hits[i] or 0, rows = rows, made = s and s.src or {} }
    end
    return #out > 0 and J(out) or "[]"
end
-- Drops edits that no longer change anything.
function E.TidyEdits()
    for i = #E.edits, 1, -1 do
        local e, any = E.edits[i], false
        for n, d in pairs(e.p or {}) do if d[1] == 0 and d[2] == 0 then e.p[n] = nil end end
        if e.p and next(e.p) == nil then e.p = nil end
        for k in pairs(e) do any = any or (k ~= "path" and k ~= "all" and k ~= "label") end
        if not any then table.remove(E.edits, i) end
    end
end

---------------------------------------------------------------------------
-- Saving
---------------------------------------------------------------------------
-- What saver.py needs to find each change in the source: old and new value, the lines
-- that set it, and the lines that made the piece.
function E.SaveInfo()
    local out = {}
    for i, e in ipairs(E.edits) do
        local list = hits[i] or {}
        local s, ids, rows = list[1], {}, {}
        for n, o in ipairs(list) do
            ids[n] = o.id
            if e.bg or e.bc then for _, k in ipairs(PIECES) do local p = o.o[k]; if p and p[0] then ids[#ids + 1] = p[0].id end end end
        end
        local touched, seen = {}, {}
        local function Touch(src) if src and src[1] and not seen[src[1]] then seen[src[1]] = true; touched[#touched + 1] = src[1] end end
        for _, p in ipairs(s and s.points or {}) do Touch(p.src) end
        for _, k in ipairs({ "text", "jh", "font", "tc", "w", "h", "vc", "color", "alpha" }) do Touch(s and At(s, k)) end
        local function Row(key, name, from, to, old, new, src, more)
            local p = s and s.parent
            local row = { points = s and #s.points or 0, touched = touched, key = key, name = name, from = from, to = to, old = old, new = new, src = src or {}, made = s and s.src or {},
                field = s and Field(s) or false, label_of = p and p.fs == s and not Field(s) or false, screen = p == E.root or not p }
            if s and FP(s, "size") then row.fonts = { size = e.size or FP(s, "size"), flags = e.flags or FP(s, "flags") or "" } end
            for k, v in pairs(more or {}) do row[k] = v end
            rows[#rows + 1] = row
        end
        local points = {}
        for n in pairs(e.p or {}) do points[#points + 1] = n end
        sort(points)
        for _, n in ipairs(points) do
            local d, found = e.p[n]
            for _, p in ipairs(s and s.points or {}) do
                if p.point == n then
                    found = true
                    Row("p", "Position (" .. n .. ")", N(p.x) .. ", " .. N(p.y), N(p.x + d[1]) .. ", " .. N(p.y + d[2]), { p.x, p.y }, { p.x + d[1], p.y + d[2] }, p.src, { point = n, at = p.xi or 99 })
                end
            end
            if not found then Row("p", "Position (" .. n .. ")", "?", N(d[1]) .. ", " .. N(d[2]) .. " further", { 0, 0 }, d, nil, { point = n, at = 99 }) end
        end
        for _, k in ipairs(ORDER) do
            if e[k] ~= nil then
                local o, bk = s, k
                if s and k == "bg" then o, bk = s.o.Center[0], "vc" elseif s and k == "bc" then o, bk = s.o.TopEdge[0], "vc" end
                local b = o and base[o] and base[o][bk]
                local old = b and b.v
                if old == nil and o and o.fontObject then old = FP(o.fontObject, bk) end
                if (k == "w" or k == "h") and (old or 0) == 0 then old = nil end
                local font = k == "size" or k == "flags"
                Row(k, NAMES[k], k == "hide" and "shown" or old == nil and (k == "w" or k == "h") and "fits its text" or Show(k, old), k == "hide" and "hidden" or Show(k, e[k]),
                    old, e[k], o and (At(o, bk) or font and At(o, "font")) or nil)
            end
        end
        out[#out + 1] = { index = i, label = e.label, all = e.all or false, of = s and #Twins(s) or 1, n = #list, ids = ids, rows = rows }
    end
    return out
end
-- Every piece the addon made, shown or not, for comparing two sessions.
-- How the addon's own pieces look now, by the order its code made them: {n: [name, id, ...]}
function E.Snapshot()
    local out = {}
    for _, list in pairs(E.bySrc) do
        for _, s in ipairs(list) do if s.nth then
            local l, t, r, b = Rect(s)
            local v = { Label(s) ~= "" and Label(s) or s.intrinsic or s.kind, s.id, s.kind, s.shown and not s.edHide or false, l and { l, t, r, b } or false, s.text or false, s.alpha or 1,
                s.color or false, s.vc or { 1, 1, 1, 1 }, s.text and { FP(s, "font") or "", FP(s, "size") or 0, FP(s, "flags") or "", FP(s, "jh") or "", FP(s, "tc") or false } or false }
            out[#out + 1] = Q(tostring(s.nth)) .. ":" .. J(v)
        end end
    end
    return "{" .. concat(out, ",") .. "}"
end
