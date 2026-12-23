-- Stand-in professions and spells. Recipes, reagents, levels, categories and icons are the game's own
-- (trades.py); your skill in them is made up from your level.
local HOST, E = HOST, ENGINE
local S = E.standin
local floor, max, min = math.floor, math.max, math.min
local function Later(sec, event, ...) local a, n = { ... }, select("#", ...); C_Timer.After(sec, function() E.FireEvent(event, unpack(a, 1, n)) end) end

-- Skill line -> the client's own number for the profession, and the gathering or crafting one people take with it
local PROFESSION = { [129] = 0, [164] = 1, [165] = 2, [171] = 3, [182] = 4, [185] = 5, [186] = 6, [197] = 7, [202] = 8, [333] = 9, [356] = 10, [393] = 11, [755] = 12, [773] = 13 }
local PAIR = { [164] = 186, [165] = 393, [171] = 182, [197] = 333, [202] = 186, [333] = 197, [755] = 186, [773] = 182, [186] = 164, [393] = 165, [182] = 171 }
local GATHERS = { [182] = true, [186] = true, [393] = true, [356] = true }
local SUITS = { WARRIOR = 164, PALADIN = 164, DEATHKNIGHT = 164, HUNTER = 165, SHAMAN = 165, ROGUE = 165, DRUID = 165, MONK = 165, DEMONHUNTER = 165, EVOKER = 165, MAGE = 197, PRIEST = 197, WARLOCK = 197 }

-- Spells ----------------------------------------------------------------
local function Spell(v)
    local id = type(v) == "number" and v or type(v) == "string" and (tonumber(v:match("spell:(%d+)") or v:match("enchant:(%d+)") or v:match("trade:%d+:(%d+)")) or tonumber(v))
    if not id then return end
    local name, icon = HOST.spell(id)
    if not name and E.P.spells[id] then name, icon = E.P.spells[id], 136243 end
    if name then return id, name, icon end
end
local function SpellLink(id, name) return ("|cff71d5ff|Hspell:%d:0|h[%s]|h|r"):format(id, name) end

local function Spells()
    C_Spell = C_Spell or {}
    local P = C_Spell
    P.GetSpellName = function(v) local _, n = Spell(v); return n end
    P.GetSpellTexture = function(v) local _, _, i = Spell(v); return i, i end
    P.GetSpellLink = function(v) local id, n = Spell(v); return id and SpellLink(id, n) or nil end
    P.GetSpellInfo = function(v) local id, n, i = Spell(v); return id and { name = n, iconID = i, originalIconID = i, castTime = 0, minRange = 0, maxRange = 0, spellID = id } or nil end
    P.DoesSpellExist = function(v) return Spell(v) ~= nil end
    P.IsSpellDataCached = P.DoesSpellExist
    P.RequestLoadSpellData = function(v) local id = Spell(v); if id then Later(0, "SPELL_DATA_LOAD_RESULT", id, true) end end
    P.GetSpellSubtext = function() return "" end
    P.GetSpellDescription = function() return "" end
    P.GetSpellCooldown = function() return { startTime = 0, duration = 0, isEnabled = true, modRate = 1, isActive = false } end
    if E.P.classic then
        function GetSpellInfo(v) local id, n, i = Spell(v); if id then return n, nil, i, 0, 0, 0, id, i end end
        function GetSpellTexture(v) return P.GetSpellTexture(v) end
        function GetSpellLink(v) return P.GetSpellLink(v) end
    end
end

-- Your professions ------------------------------------------------------
local ClassicTrades
local list, open, slots, picked        -- in the order the client numbers them; the line whose window is up; their spells in the spellbook; the classic window's choice
local function Has() return S.windows.Professions or S.windows.Character or S.windows.Trainer or S.trade end
local function Trade(line) for _, t in ipairs(list) do if t.line == line or t.child == line then return t end end end

local function Make()
    list, slots = {}, {}
    if not Has() then return end
    local pl, cap = E.P.player, nil
    if E.P.maxLevel > 60 and not E.P.classic then cap = 100        -- retail's are counted for each expansion
    else cap = pl.level >= 50 and 300 or pl.level >= 35 and 225 or pl.level >= 20 and 150 or 75 end
    if E.P.classic and E.P.expansion > 0 and pl.level > 60 then cap = 300 + 75 * E.P.expansion end
    local main = S.trade or SUITS[pl.class] or 164
    if HOST.trade(main) == nil then main = 164 end
    local at = 0
    for i, line in ipairs({ main, PAIR[main], 185, 356, 129 }) do
        local t = HOST.trade(line)
        if t then
            -- Short of the cap, so there are recipes of every colour and more left to learn.
            local rank = floor(cap * ({ 0.82, 0.9, 0.7, 0.55, 0.75 })[i])
            t.line, t.rank, t.cap, t.at, t.primary, t.offset = line, rank, cap, #list + 1, i < 3, at
            t.known, t.byID = {}, {}
            for _, r in ipairs(t.recipes) do
                r.learned = r.low <= rank + 8
                r.mid = floor((r.low + r.high) / 2)
                t.byID[r.spell] = r
            end
            if t.opener > 0 then at = at + 1; slots[at] = { spell = t.opener, line = line } end
            list[#list + 1] = t
            if i == 1 then picked = line end
        end
    end
end
local recipes = {}
local function Recipe(id)
    if recipes[id] == nil then
        for _, t in ipairs(list) do if t.byID[id] then recipes[id] = t.byID[id] return recipes[id], t end end
        recipes[id] = HOST.recipe(id) or false
    end
    local r = recipes[id]
    if r then return r, Trade(r.line) end
end
local function RecipeName(r) local item = r.made > 0 and E.Item(r.made); return item and item.name or (select(2, Spell(r.spell))) or "" end
local function RecipeIcon(r) local item = r.made > 0 and E.Item(r.made, true); return item and item.icon or (select(3, Spell(r.spell))) end
local function Craftable(r)
    local n = math.huge
    for _, x in ipairs(r.reagents) do n = min(n, floor(C_Item.GetItemCount(x[1]) / x[2])) end
    return n == math.huge and 0 or n
end
local function Difficulty(r, t)
    if not t then return 3 end
    return t.rank < r.low and 0 or t.rank < r.mid and 1 or t.rank < r.high and 2 or 3
end

-- What you carry, for the windows that show it: materials for your crafting, gear, and odds and ends
function S.Outfit()
    if not next(S.windows) or not (Has() or S.windows.Bags or S.windows.Bank or S.windows.Merchant or S.windows.Trade) then return end
    local P, pl = E.P, E.P.player
    local function Put(into, id, n) if E.Item(id) then into[#into + 1] = { id = id, count = n } end end
    if #P.bags == 0 then
        P.bags[1] = E.Item(6948) and { id = 6948 } or nil      -- a hearthstone
        local seen = {}
        for _, t in ipairs(list) do
            local best = {}
            for _, r in ipairs(t.recipes) do if r.learned and r.high > t.rank and #r.reagents < 4 then best[#best + 1] = r end end
            table.sort(best, function(a, b) if a.high ~= b.high then return a.high > b.high end return a.spell < b.spell end)
            for i = 1, min(3, #best) do
                for k, x in ipairs(best[i].reagents) do
                    if not seen[x[1]] and #P.bags < 24 then seen[x[1]] = true; Put(P.bags, x[1], x[2] * (i + k) + i) end
                end
            end
        end
        for n, id in ipairs(S.Items({ classes = { { 0 } }, high = pl.level, limit = 6 })) do Put(P.bags, id, n * 3) end
        for _, id in ipairs(S.Items({ classes = { { 4 }, { 2 } }, qualities = { 2 }, low = max(1, pl.level - 8), high = pl.level, limit = 6 })) do Put(P.bags, id, 1) end
    end
    if #P.bank == 0 and S.windows.Bank then
        for n, id in ipairs(S.Items({ classes = { { 7 }, { 0 } }, high = pl.level, limit = 18 })) do Put(P.bank, id, 1 + n * 7 % 20) end
    end
    if not next(P.equipped) and (S.windows.Character or S.windows.Bags) then
        local kind = ({ MAGE = 1, PRIEST = 1, WARLOCK = 1, ROGUE = 2, DRUID = 2, MONK = 2, DEMONHUNTER = 2, HUNTER = 3, SHAMAN = 3, EVOKER = 3 })[pl.class] or 4
        if pl.level < 40 and kind > 2 then kind = kind - 1 end
        for slot, inv in pairs({ 1, 2, 3, [5] = 5, [6] = 6, [7] = 7, [8] = 8, [9] = 9, [10] = 10, [11] = 11, [12] = 11, [13] = 12, [14] = 12, [15] = 16 }) do
            local any = inv == 2 or inv == 11 or inv == 12
            local got = S.Items({ classes = { { 4, not any and (inv == 16 and 1 or kind) or nil, inv } }, qualities = { 2, 3 }, low = max(1, pl.level - 12), high = pl.level, limit = 4 })
            local id = got[slot == 12 and 2 or slot == 14 and 2 or 1]
            if id then P.equipped[slot] = { id = id } end
        end
        local weapon = S.Items({ classes = { { 2, nil, 17 } }, qualities = { 2, 3 }, low = max(1, pl.level - 12), high = pl.level, limit = 2 })[1]
        if weapon then P.equipped[16] = { id = weapon } end
    end
end

-- The classic clients' own lists: rows by number, under headings that fold. Enchanting has a window apart.
function ClassicTrades()
    local shut, picks, filter, sub = {}, {}, "", 0
    local KIND = { [0] = "optimal", "medium", "easy", "trivial" }
    local function Group(r) local i = r.made > 0 and E.Item(r.made); return i and HOST.itemsubclass(i.cls, i.sub) or MISCELLANEOUS or "Miscellaneous" end
    local function Groups()
        local names, seen = {}, {}
        for _, r in ipairs(open and open.recipes or {}) do local g = r.learned and Group(r); if g and not seen[g] then seen[g] = true; names[#names + 1] = g end end
        table.sort(names)
        return names
    end
    local function Rows()
        local o = {}
        for n, g in ipairs(Groups()) do
            if sub == 0 or sub == n then
                local mine = {}
                for _, r in ipairs(open.recipes) do if r.learned and Group(r) == g and RecipeName(r):lower():find(filter:lower(), 1, true) then mine[#mine + 1] = r end end
                table.sort(mine, function(a, b) if a.high ~= b.high then return a.high > b.high end return a.spell < b.spell end)
                if #mine > 0 then
                    if open.line ~= 333 then o[#o + 1] = { header = g } end
                    if not shut[g] or open.line == 333 then for _, r in ipairs(mine) do o[#o + 1] = r end end
                end
            end
        end
        return o
    end
    local function Row(i) local r = open and Rows()[i]; return r and not r.header and r or nil, r end
    local function First() for i, r in ipairs(open and Rows() or {}) do if not r.header then return i end end return 0 end
    local function Line() if open then return open.name, open.rank, open.cap end return "UNKNOWN", 0, 0 end
    local function Name(i) local r, h = Row(i); if h and h.header then return h.header, "header", 0, not shut[h.header] end if r then return RecipeName(r), KIND[Difficulty(r, open)], Craftable(r), false end end
    local function Icon(i) local r = Row(i); return r and RecipeIcon(r) end
    local function Made(i) local r = Row(i); return r and r.count or 1, r and r.count or 1 end
    local function Number(i) local r = Row(i); return r and #r.reagents or 0 end
    local function Reagent(i, n) local r = Row(i); local x = r and r.reagents[n]; local item = x and E.Item(x[1], true); if item then return item.name, item.icon, x[2], C_Item.GetItemCount(x[1]) end end
    local function ReagentLink(i, n) local r = Row(i); local x = r and r.reagents[n]; local item = x and E.Item(x[1]); return item and item.link end
    local function Link(i) local r = Row(i); local item = r and r.made > 0 and E.Item(r.made); return item and item.link or r and ("|cffffd000|Henchant:%d|h[%s]|h|r"):format(r.spell, RecipeName(r)) or nil end
    local function RecipeLink(i) local r = Row(i); return r and ("|cffffd000|Henchant:%d|h[%s]|h|r"):format(r.spell, RecipeName(r)) or nil end
    local function Tools(i) local r = Row(i); if r and r.needs then return r.needs, true end end
    local function Fold(event, on) return function(i) if i == 0 then for _, g in ipairs(Groups()) do shut[g] = on end else local _, h = Row(i); if h and h.header then shut[h.header] = on end end Later(0, event) end end
    local function Select(i) picks[open] = i end
    local function Selected() return open and picks[open] or 0 end
    GetTradeSkillLine, GetNumTradeSkills, GetFirstTradeSkill, GetTradeSkillInfo, GetTradeSkillIcon, GetTradeSkillNumMade = Line, function() return open and #Rows() or 0 end, First, Name, Icon, Made
    GetTradeSkillNumReagents, GetTradeSkillReagentInfo, GetTradeSkillReagentItemLink, GetTradeSkillItemLink, GetTradeSkillRecipeLink, GetTradeSkillTools = Number, Reagent, ReagentLink, Link, RecipeLink, Tools
    ExpandTradeSkillSubClass, CollapseTradeSkillSubClass = Fold("TRADE_SKILL_UPDATE", nil), Fold("TRADE_SKILL_UPDATE", true)
    SelectTradeSkill, GetTradeSkillSelectionIndex, GetTradeSkillSubClasses = Select, Selected, function() return unpack(Groups()) end
    function GetTradeSkillSubClassFilter(i) return sub == i end
    function SetTradeSkillSubClassFilter(i) sub = i; Later(0, "TRADE_SKILL_UPDATE") end
    function SetTradeSkillItemNameFilter(t) filter = t or ""; Later(0, "TRADE_SKILL_UPDATE") end
    function GetTradeSkillInvSlots() end
    function GetTradeSkillInvSlotFilter(i) return i == 0 end
    function GetTradeskillRepeatCount() return 1 end
    IsTradeSkillLinked, IsTradeSkillGuild, IsTradeSkillReady = function() return false end, function() return false end, function() return true end
    GetTradeSkillCooldown, GetTradeSkillDescription, SetTradeSkillInvSlotFilter, SetTradeSkillItemLevelFilter, GetTradeSkillListLink = nop, nop, nop, nop, nop
    function DoTradeSkill(i, n) local r = Row(i); if r then HOST.log("chat", "[craft] " .. (n or 1) .. " x " .. RecipeName(r)) end end
    function CloseTradeSkill() if open and open.line ~= 333 then open = nil; Later(0, "TRADE_SKILL_CLOSE") end end
    GetCraftDisplaySkillLine, GetCraftName, GetNumCrafts = Line, function() return open and open.name end, GetNumTradeSkills
    function GetCraftInfo(i) local name, kind, n, on = Name(i); return name, "", kind, n, on, 0, 0 end
    GetCraftIcon, GetCraftNumMade, GetCraftNumReagents, GetCraftReagentInfo, GetCraftReagentItemLink, GetCraftItemLink, GetCraftRecipeLink, GetCraftSpellFocus = Icon, Made, Number, Reagent, ReagentLink, Link, RecipeLink, Tools
    ExpandCraftSkillLine, CollapseCraftSkillLine, SelectCraft, GetCraftSelectionIndex = nop, nop, Select, Selected
    GetCraftDescription, GetCraftCooldown, GetCraftSlots, SetCraftFilter = nop, nop, nop, nop
    function GetCraftFilter(i) return i == 0 end
    function GetCraftButtonToken() return "ENSCRIBE" end
    function DoCraft(i) local r = Row(i); if r then HOST.log("chat", "[craft] " .. RecipeName(r)) end end
    function CloseCraft() if open and open.line == 333 then open = nil; Later(0, "CRAFT_CLOSE") end end
    local function Tip(i, n) local r = Row(i); if not r then return end if n then return r.reagents[n] and r.reagents[n][1] end if r.made > 0 then return r.made end return nil, r.spell end
    E.tips.SetTradeSkillItem, E.tips.SetCraftItem, E.tips.SetCraftSpell = Tip, Tip, Tip
    function S.ClassicTrade(t, was)
        local craft = t.line == 333 and E.P.expansion < 2 and CraftFrame
        local f, other = craft or TradeSkillFrame, craft and TradeSkillFrame or CraftFrame
        if was ~= t then filter, sub = "", 0 end
        if other and other:IsShown() then local keep = open; other:Hide(); open = keep end
        if f:GetNumPoints() == 0 then f:SetPoint("CENTER") end
        E.gameWindows[f[0]] = true
        if picks[t] == nil then picks[t] = First() end
        E.FireEvent(craft and "CRAFT_SHOW" or "TRADE_SKILL_SHOW")
        if not f:IsShown() then ShowUIPanel(f) end
        E.FireEvent(craft and "CRAFT_UPDATE" or "TRADE_SKILL_UPDATE")
    end
end

function E.Trades()
    Spells()
    recipes = {}
    Make()
    -- Nobody has a profession until a window that shows them is picked.
    function GetProfessions()
        local at = {}
        for _, t in ipairs(list) do at[t.line] = t.at end
        local a, b
        for _, t in ipairs(list) do if t.primary then if a then b = t.at else a = t.at end end end
        if E.P.expansion == 0 and not E.P.classic then return a, b, at[129], at[356], at[185] end      -- first aid where retail has archaeology
        return a, b, nil, at[356], at[185]
    end
    function GetProfessionInfo(i)
        local t = list[i]
        if t then return t.name, t.icon, t.rank, t.cap, t.opener > 0 and 1 or 0, t.offset, t.line, 0, 0, 0, t.name end
    end

    -- The spellbook's profession spells: the ones that open a window
    local B = C_SpellBook
    if B then
        local Info = function(i)
            local x = slots[i]
            local id, name, icon = Spell(x and x.spell)
            if id then return { spellID = id, actionID = id, name = name, subName = "", iconID = icon, isPassive = false, isOffSpec = false, itemType = Enum.SpellBookItemType and Enum.SpellBookItemType.Spell or 1, skillLineIndex = 1 } end
        end
        B.GetSpellBookItemInfo = Info
        B.GetSpellBookItemName = function(i) local x = Info(i); if x then return x.name, "" end end
        B.GetSpellBookItemTexture = function(i) local x = Info(i); return x and x.iconID end
        B.GetSpellBookItemType = function(i) local x = Info(i); if x then return x.itemType, x.spellID, x.spellID end end
        B.GetSpellBookItemCooldown = function() return { startTime = 0, duration = 0, isEnabled = true, modRate = 1, isActive = false } end
        B.IsSpellBookItemPassive = function() return false end
        B.CastSpellBookItem = function(i) if slots[i] then S.OpenTrade(slots[i].line) end end
    end
    CastSpell = function(i) if slots[i] then S.OpenTrade(slots[i].line) end end
    function CastSpellByName(n) for _, t in ipairs(list) do if t.name == n then S.OpenTrade(t.line) end end end

    function S.OpenTrade(line)
        local t = Trade(line)
        if not t or not S.windows.Professions or #t.recipes == 0 then return false end
        local was = open
        open = t
        if E.P.classic then
            S.ClassicTrade(t, was)
        else
            if was ~= t then Later(0, "TRADE_SKILL_DATA_SOURCE_CHANGING"); Later(0.05, "TRADE_SKILL_DATA_SOURCE_CHANGED") end
            C_Timer.After(0.06, function()
                if open ~= t then return end
                E.FireEvent("TRADE_SKILL_SHOW")
                if ProfessionsFrame and not ProfessionsFrame:IsShown() then ShowUIPanel(ProfessionsFrame) end
                E.FireEvent("TRADE_SKILL_LIST_UPDATE")
            end)
        end
        return true
    end
    S.MainTrade = function() return picked end
    if not next(list) then return end
    if E.P.classic then ClassicTrades() end
    E.tips.SetRecipeResultItem = function(id) local r = Recipe(id); if r and r.made > 0 then return r.made end return nil, r and r.spell end
    E.tips.SetRecipeReagentItem = function(id, slot) local r = Recipe(id); local x = r and r.reagents[slot]; return x and x[1] end

    local T = C_TradeSkillUI
    if not T or E.P.classic then return end
    local filter, favourites, tracked, unlearned, learned = "", {}, {}, true, true
    local onlySkill, onlyMake = false, false
    local function Update() Later(0, "TRADE_SKILL_LIST_UPDATE") end
    local function Info(t, child)
        if not t then return { profession = nil, professionID = 0, sourceCounter = 0, professionName = "", expansionName = "", skillLevel = 0, maxSkillLevel = 0, skillModifier = 0, isPrimaryProfession = false } end
        return { profession = PROFESSION[t.line], professionID = child and t.child > 0 and t.child or t.line, sourceCounter = t.line, professionName = t.name, expansionName = "", skillLevel = t.rank, maxSkillLevel = t.cap,
            skillModifier = 0, isPrimaryProfession = t.primary, parentProfessionID = child and t.child > 0 and t.line or nil, parentProfessionName = child and t.child > 0 and t.name or nil }
    end
    T.OpenTradeSkill = function(line) return S.OpenTrade(line) end
    T.OpenRecipe = function(id) local r, t = Recipe(id); if t and S.OpenTrade(t.line) then Later(0.1, "OPEN_RECIPE_RESPONSE", id, t.line, t.child) end end
    T.CloseTradeSkill = function() if open then open = nil; Later(0, "TRADE_SKILL_CLOSE") end end
    T.IsTradeSkillReady = function() return open ~= nil end
    T.IsDataSourceChanging = function() return false end
    T.IsNPCCrafting, T.IsRuneforging, T.IsTradeSkillGuild, T.IsTradeSkillGuildMember, T.IsTradeSkillLinked = T.IsDataSourceChanging, T.IsDataSourceChanging, T.IsDataSourceChanging, T.IsDataSourceChanging, T.IsDataSourceChanging
    T.CanTradeSkillShowCraftingUI = function(spell) for _, t in ipairs(list) do if t.opener == spell then return #t.recipes > 0 end end return false end
    T.GetBaseProfessionInfo = function() return Info(open) end
    T.GetChildProfessionInfo = function() return Info(open, true) end
    T.GetChildProfessionInfos = function() return open and { Info(open, true) } or {} end
    T.GetProfessionInfoBySkillLineID = function(line)
        local t = Trade(line)
        if t then return Info(t, line == t.child and line ~= t.line) end
        t = HOST.trade(line)
        if t then t.line, t.rank, t.cap, t.primary = line, 0, 0, not (line == 185 or line == 356 or line == 129); return Info(t) end
        return Info()
    end
    T.GetProfessionInfoByRecipeID = function(id) local r = Recipe(id); return T.GetProfessionInfoBySkillLineID(r and r.line or 0) end
    T.GetProfessionChildSkillLineID = function() return open and (open.child > 0 and open.child or open.line) or 0 end
    T.SetProfessionChildSkillLineID = function() end
    T.GetProfessionSlots = function() return {} end
    T.GetTradeSkillTexture = function(line) local t = Trade(line); return t and t.icon end
    T.GetTradeSkillDisplayName = function(line) local t = Trade(line) or HOST.trade(line); return t and t.name or "" end
    T.GetAllProfessionTradeSkillLines = function() local o = {}; for _, t in ipairs(list) do o[#o + 1] = t.line end return o end
    T.GetTradeSkillLineForRecipe = function(id) local r = Recipe(id); if r then local t = Trade(r.line) or HOST.trade(r.line); return r.child > 0 and r.child or r.line, t and t.name, r.line end end

    -- The cast bar the window borrows while you craft
    OverlayPlayerCastingBarFrame = { StartReplacingPlayerBarAt = nop, EndReplacingPlayerBar = nop }

    -- Recipes
    T.GetAllRecipeIDs = function() local o = {}; for i, r in ipairs(open and open.recipes or {}) do o[i] = r.spell end return o end
    T.GetFilteredRecipeIDs = function()
        local o, text = {}, filter:lower()
        for _, r in ipairs(open and open.recipes or {}) do
            if (r.learned and learned or not r.learned and unlearned) and (text == "" or RecipeName(r):lower():find(text, 1, true)) and (not onlySkill or Difficulty(r, open) < 3) and (not onlyMake or Craftable(r) > 0) then
                o[#o + 1] = r.spell
            end
        end
        return o
    end
    T.GetRecipeInfo = function(id)
        local r, t = Recipe(id)
        if not r then return nil end
        local item = r.made > 0 and E.Item(r.made)
        local d = Difficulty(r, t)
        return { categoryID = r.category, name = RecipeName(r), relativeDifficulty = d, maxTrivialLevel = r.high, itemLevel = item and item.level or 0, alternateVerb = r.enchant and ENSCRIBE or nil, numSkillUps = 1, canSkillUp = d < 3, firstCraft = false,
            learned = r.learned and t ~= nil or false, disabled = false, favorite = favourites[id] or false, supportsQualities = false, craftable = true, recipeID = id, skillLineAbilityID = r.row, icon = RecipeIcon(r),
            hyperlink = T.GetRecipeLink(id), supportsCraftingStats = false, hasSingleItemOutput = item and r.count == 1 or false, alwaysUsesLowestQuality = false, canCreateMultiple = not r.enchant, isRecraft = false, isDummyRecipe = false,
            isGatheringRecipe = false, isEnchantingRecipe = r.enchant or false, isSalvageRecipe = false, numAvailable = Craftable(r) }
    end
    T.GetRecipeInfoForSkillLineAbility = function(row) for _, t in ipairs(list) do for _, r in ipairs(t.recipes) do if r.row == row then return T.GetRecipeInfo(r.spell) end end end end
    T.GetRecipeSchematic = function(id, recraft)
        local r = Recipe(id)
        if not r then return nil end
        local K, made = Enum.TradeskillRecipeType or {}, {}
        for i, x in ipairs(r.reagents) do
            made[i] = { reagents = { { itemID = x[1] } }, reagentType = Enum.CraftingReagentType.Basic, variableQuantities = {}, quantityRequired = x[2], dataSlotType = Enum.TradeskillSlotDataType and Enum.TradeskillSlotDataType.Reagent or 1,
                dataSlotIndex = i, slotIndex = i, required = true, hiddenInCraftingForm = false }
        end
        return { recipeID = id, icon = RecipeIcon(r), quantityMin = r.count, quantityMax = r.count, name = RecipeName(r), recipeType = r.enchant and K.Enchant or K.Item or 1, outputItemID = r.made > 0 and r.made or nil, reagentSlotSchematics = made,
            isRecraft = recraft or false, hasCraftingOperationInfo = false }
    end
    T.GetRecipeOutputItemData = function(id) local r = Recipe(id); if r then local i = r.made > 0 and E.Item(r.made); return { icon = RecipeIcon(r), hyperlink = i and i.link or nil, itemID = i and i.id or nil } end end
    T.GetRecipeRequirements = function(id) local r = Recipe(id); return r and r.needs and { { name = r.needs, met = true, type = Enum.RecipeRequirementType and Enum.RecipeRequirementType.SpellFocus or 0 } } or {} end
    T.GetRecipeNumReagents = function(id) local r = Recipe(id); return r and #r.reagents or 0 end
    T.GetRecipeNumItemsProduced = function(id) local r = Recipe(id); return r and r.count or 1, r and r.count or 1 end
    T.GetRecipeLink = function(id) local r = Recipe(id); return r and ("|cffffd000|Henchant:%d|h[%s]|h|r"):format(id, RecipeName(r)) or nil end
    T.GetRecipeItemLink = function(id) local r = Recipe(id); local i = r and r.made > 0 and E.Item(r.made); return i and i.link or T.GetRecipeLink(id) end
    T.GetRecipeDescription = function() return "" end
    T.GetRecipeSourceText = function() return "Trainer" end
    T.GetCraftableCount = function(id) local r = Recipe(id); return r and Craftable(r) or 0 end
    T.IsRecipeInSkillLine = function(id, line) local r = Recipe(id); return r ~= nil and (r.child == line or r.line == line) or false end
    T.IsOriginalCraftRecipeLearned = function(id) local r = Recipe(id); return r and r.learned or false end
    T.GetOriginalCraftRecipeID = function(id) return id end
    T.IsRecipeFavorite = function(id) return favourites[id] or false end
    T.SetRecipeFavorite = function(id, on) favourites[id] = on or nil; Update() end
    T.IsRecipeTracked = function(id) return tracked[id] or false end
    T.SetRecipeTracked = function(id, on) tracked[id] = on or nil; Later(0, "TRACKED_RECIPE_UPDATE", id, on) end
    T.GetRecipesTracked = function() local o = {}; for id in pairs(tracked) do o[#o + 1] = id end return o end
    T.GetRecipeCooldown = function() return nil, false, 0, 0 end
    T.IsNearProfessionSpellFocus = function() return true end
    T.IsRecipeFirstCraft = function() return false end
    T.GetReagentDifficultyText = function() return "" end
    T.CraftRecipe = function(id, n) local r = Recipe(id); if r then HOST.log("chat", "[craft] " .. (n or 1) .. " x " .. RecipeName(r)) end end
    for _, n in ipairs({ "GetRecipeItemQualityInfo", "GetItemReagentQualityInfo", "GetItemCraftedQualityByItemInfo", "GetCraftingOperationInfo", "GetGatheringOperationInfo", "GetRecipeQualityItemIDs", "GetFactionSpecificOutputItem", "GetRemainingRecasts" }) do T[n] = function() end end
    for _, n in ipairs({ "GetQualitiesForRecipe", "GetRecraftItems", "GetDependentReagents", "GetCraftingReagentBonusText", "GetItemSlotModifications", "GetEnchantItems", "GetCraftingTargetItems", "GetSalvagableItemIDs", "GetRecraftRemovalWarnings", "GetHideUnownedFlags" }) do T[n] = function() return {} end end

    -- Categories and the filters above the list
    T.GetCategories = function() local o = {}; for _, c in ipairs(open and open.categories or {}) do o[#o + 1] = c end return unpack(o) end
    T.GetSubCategories = function(id) local o = {}; for _, c in ipairs(open and open.categories or {}) do local x = HOST.tradecategory(c); if x and x.parent == id then o[#o + 1] = c end end return unpack(o) end
    T.GetCategoryInfo = function(id)
        local c = HOST.tradecategory(id)
        return c and { categoryID = id, name = c.name, uiOrder = c.order, parentCategoryID = c.parent > 0 and c.parent or nil, type = "subheader", hasProgressBar = false, enabled = true, numIndents = c.parent > 0 and 1 or 0 } or nil
    end
    T.GetRecipeItemNameFilter = function() return filter end
    T.SetRecipeItemNameFilter = function(text) filter = text or ""; Update() end
    T.SetRecipeItemLevelFilter = function() end
    T.GetShowUnlearned, T.SetShowUnlearned = function() return unlearned end, function(on) if unlearned ~= on then unlearned = on; Update() end end
    T.GetShowLearned, T.SetShowLearned = function() return learned end, function(on) if learned ~= on then learned = on; Update() end end
    T.GetOnlyShowSkillUpRecipes, T.SetOnlyShowSkillUpRecipes = function() return onlySkill end, function(on) if onlySkill ~= on then onlySkill = on; Update() end end
    T.GetOnlyShowMakeableRecipes, T.SetOnlyShowMakeableRecipes = function() return onlyMake end, function(on) if onlyMake ~= on then onlyMake = on; Update() end end
    for _, n in ipairs({ "GetOnlyShowFirstCraftRecipes", "IsRecipeSourceTypeFiltered", "IsInventorySlotFiltered", "AnyRecipeCategoriesFiltered", "AreAnyInventorySlotsFiltered", "IsAnyRecipeFromSource", "HasFavoriteOrderRecipes", "CanTradeSkillListLink", "GetOnlyShowAvailableForOrders",
        "HasNoReagentCost", "GetReagentSlotStatus", "IsRecraftItemEquipped", "CanStoreEnchantInItem" }) do T[n] = function() return false end end
    T.GetConcentrationCurrencyID = function() return 0 end
    T.GetAllFilterableInventorySlotsCount = function() return 0 end
    T.GetSourceTypeFilter = function() return 0 end
    if C_CraftingOrders then C_CraftingOrders.ShouldShowCraftingOrderTab, C_CraftingOrders.GetClaimedOrder = function() return false end, function() end end
    if C_ProfSpecs then
        for _, n in ipairs({ "ShouldShowSpecTab", "ShouldShowPointsReminderForSkillLine", "SkillLineHasSpecialization", "ShouldShowPointsReminder" }) do C_ProfSpecs[n] = function() return false end end
        C_ProfSpecs.GetSpecTabInfo = function() return { enabled = false, errorReason = "" } end
        C_ProfSpecs.GetDefaultSpecSkillLine = function() end
    end
end
