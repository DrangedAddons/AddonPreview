-- What the character sheet, vendors, trainers and the other windows of Blizzard's ask the server for,
-- answered with made-up but likely values. Only the windows that were picked get answers.
local HOST, E = HOST, ENGINE
local S = E.standin
local floor, max, min = math.floor, math.max, math.min
local function Hash(n, m) return ((n * 7919 + 104729) * 31 + n % 97 * 1013) % m end
local function Later(sec, event, ...) local a, n = { ... }, select("#", ...); C_Timer.After(sec, function() E.FireEvent(event, unpack(a, 1, n)) end) end
local function None() return false end
local function Zero() return 0 end

if next(S.windows) then      -- asked for while the windows load
    function GetPetExperience() return 0, 0 end
    function GetFontInfo(f)
        if type(f) == "string" then f = _G[f] end
        local path, size, flags = (f or GameFontNormal):GetFont()
        return { height = size or 12, fontFile = path, outline = flags or "", color = { r = 1, g = 1, b = 1, a = 1 } }
    end
    function GuildControlGetNumRanks() return 0 end
    function GetSkillLineInfo() return "", false, true, 0, 0, 0, 1, false, 0, 0, 0, 0, "" end
end

-- Strength, agility, stamina, intellect, spirit at 60
local STATS = {
    WARRIOR = { 230, 135, 220, 35, 50 }, PALADIN = { 175, 85, 190, 135, 120 }, HUNTER = { 95, 260, 175, 95, 100 }, ROGUE = { 150, 280, 155, 40, 55 },
    PRIEST = { 40, 50, 140, 235, 240 }, SHAMAN = { 130, 90, 180, 195, 150 }, MAGE = { 35, 45, 140, 260, 180 }, WARLOCK = { 50, 60, 200, 230, 170 }, DRUID = { 110, 105, 175, 210, 205 },
}
local ARMOR = { MAGE = 850, PRIEST = 900, WARLOCK = 850, ROGUE = 1650, DRUID = 1500, HUNTER = 2700, SHAMAN = 3000, WARRIOR = 4900, PALADIN = 4600 }
local FACTIONS = {      -- name, id, standing 1-8, how far into it, header
    { "Alliance", 469, nil }, { "Stormwind", 72, 6, 8200 }, { "Ironforge", 47, 5, 4100 }, { "Darnassus", 69, 5, 1900 }, { "Gnomeregan", 54, 5, 5300 },
    { "Horde", 67, nil }, { "Orgrimmar", 76, 6, 8200 }, { "Thunder Bluff", 81, 5, 4100 }, { "Undercity", 68, 5, 1900 }, { "Darkspear Trolls", 530, 5, 5300 },
    { "Steamwheedle Cartel", 169, nil }, { "Booty Bay", 21, 5, 700 }, { "Everlook", 577, 4, 2400 }, { "Gadgetzan", 369, 5, 2100 },
    { "Other", 1118, nil }, { "Argent Dawn", 529, 6, 3300 }, { "Bloodsail Buccaneers", 87, 1, 9000 }, { "Cenarion Circle", 609, 5, 2600 }, { "Thorium Brotherhood", 59, 4, 1500 }, { "Timbermaw Hold", 576, 3, 900 },
}
local FROM = { -42000, -6000, -3000, 0, 3000, 9000, 21000, 42000, 43000 }

local function Sheet(pl)
    local share = max(0.1, min(1, pl.level / 60))
    local base = STATS[pl.class] or STATS.WARRIOR
    local function Stat(i) return floor((base[i] or 0) * share) end
    local str, agi, spi = Stat(1), Stat(2), Stat(5)
    local caster = base[4] > base[1] and base[4] > base[2]
    local power = floor(max(str * 2, agi * 2) + pl.level * 2)
    local spell = caster and floor(220 * share) or 0
    local swing = pl.class == "ROGUE" and 1.8 or 3.2
    local function You(u) return u == nil or u == "player" end
    function UnitStat(u, i) if not You(u) then return 0, 0, 0, 0 end local v = Stat(i); local gear = floor(v * 0.4); return v, v, gear, 0 end
    function UnitArmor(u) local v = You(u) and floor((ARMOR[pl.class] or 3000) * share) or 0; return v, v, v, 0, 0 end
    function UnitResistance(u, i) local v = You(u) and i > 0 and ({ 10, 25, 15, 20, 15, 10 })[i] or 0; return 0, v, v, v end
    function UnitAttackPower() return power, floor(power * 0.1), 0 end
    function UnitRangedAttackPower() return power, 0, 0 end
    function UnitAttackSpeed() return swing, nil end
    function UnitDamage() local d = (30 + power / 14) * share * swing; return d * 0.85, d * 1.15, 0, 0, 0, 0, 1 end
    function UnitRangedDamage() local d = (24 + power / 14) * share * 2.8; return 2.8, d * 0.85, d * 1.15, 0, 0, 1 end
    function UnitAttackBothHands() return pl.level * 5, 0, 0, 0 end
    function UnitRangedAttack() return pl.level * 5, 0 end
    function UnitDefense() return pl.level * 5, 0 end
    UnitDefenseSkill = UnitDefense
    function UnitSpellHaste() return 0 end
    function UnitHasRelicSlot() return pl.class == "PALADIN" or pl.class == "SHAMAN" or pl.class == "DRUID" end
    function UnitUsesAmmo() return pl.class == "HUNTER" end
    function UnitHPPerStamina() return 10 end
    function GetUnitSpeed() return 0, 7, 7, 4.7 end
    function GetSpellBonusDamage() return spell end
    function GetSpellBonusHealing() return caster and floor(spell * 1.6) or 0 end
    function GetManaRegen() return spi / 5, spi / 15 end
    function GetPowerRegen() return spi / 5, spi / 15 end
    function GetCritChance() return 5 + agi / 20 end
    GetRangedCritChance = GetCritChance
    function GetSpellCritChance() return 4 + Stat(4) / 60 end
    function GetDodgeChance() return 3 + agi / 25 end
    function GetParryChance() return (pl.class == "WARRIOR" or pl.class == "PALADIN" or pl.class == "ROGUE") and 5 or 0 end
    function GetBlockChance() return (pl.class == "WARRIOR" or pl.class == "PALADIN") and 5 or 0 end
    function GetExpertise() return 0, 0, 0 end
    function GetHitModifier() return 3 end
    function GetSpellHitModifier() return caster and 2 or 0 end
    GetExpertisePercent = GetExpertise
    function GetRangedHaste() return 0, 0 end
    function GetAverageItemLevel() local n, sum = 0, 0; for _, x in pairs(E.P.equipped) do local i = E.Item(x.id); if i then n, sum = n + 1, sum + i.level end end n = n > 0 and sum / n or 0; return n, n, n end
    for _, n in ipairs({ "GetCombatRating", "GetCombatRatingBonus", "GetHaste", "GetMeleeHaste", "GetMasteryEffect", "GetVersatilityBonus", "GetSpeed", "GetLifesteal", "GetAvoidance", "GetShieldBlock", "GetSpellPenetration", "GetArmorPenetration", "GetOverrideSpellPowerByAP",
        "GetOverrideAPBySpellPower", "GetRangedHitModifier", "GetOffhandHitModifier", "GetEnemyDodgeChance", "GetEnemyParryChance", "GetEnemyCritChance", "GetEnemyChanceToMiss", "GetEnemyCrushingBlowChance", "GetGlancingBlowChance", "GetGlancingBlowPenalty", "GetCritChanceFromStat",
        "GetSpellCritChanceFromStat", "GetDodgeChanceFromAttribute", "GetAttackPowerForStat", "GetRangedAttackPowerForStat", "GetHealthRegen", "GetHealthRegenFromSpirit", "GetManaRegenFromSpirit", "GetPetMeleeHaste", "GetPetSpellBonusDamage", "GetPetCritChance", "GetPetDodgeChance",
        "GetPetHitChanceModifier", "GetPetSpellHitChanceModifier", "GetModResilienceDamageReduction", "GetNumTitles", "GetCurrentTitle", "GetUnitMaxHealthModifier", "GetInventoryItemCooldown", "GetPVPLifetimeStats" }) do _G[n] = Zero end
    for _, n in ipairs({ "GetPVPGearStatRules", "GetInventoryItemBroken", "GetInventoryItemEquippedUnusable", "HasPetUI", "IsDualWielding", "IsRangedWeapon", "UnitHasMana", "IsInventoryItemLocked", "IsInventoryItemProfessionBag", "HasAPEffectsSpellPower", "HasSPEffectsAttackPower" }) do _G[n] = None end
    function UnitHasMana() return UnitPowerType("player") == 0 end
    function GetUnitHealthRegenRateFromSpirit() return Stat(5) / 10 end
    function GetUnitManaRegenRateFromSpirit() return Stat(5) / 12 end
    function GetCritChanceFromAgility() return agi / 20 end
    function GetSpellCritChanceFromIntellect() return Stat(4) / 60 end
    UpdateMicroButtons, MicroButtonPulseStop, MicroButtonPulse = nop, nop, nop
    function GetInventoryItemDurability(slot) if E.P.equipped[slot] then return 70, 70 end end
    function GetInventoryItemCount(_, slot) return E.P.equipped[slot] and 1 or 0 end
    function GetKnownTitles() return {} end
    function UnitXP() return pl.level >= E.P.maxLevel and 0 or 41000 end
    function UnitXPMax() return 100000 end
    local D = C_PaperDollInfo
    if D then
        D.GetArmorEffectiveness = function(a, l) return a / (a + 85 * (l or pl.level) + 400) end
        D.GetArmorEffectivenessAgainstTarget = D.GetArmorEffectiveness
        D.GetMinItemLevel, D.GetStaggerPercentage = function() end, Zero
        D.IsRangedSlotShown = function() return not UnitHasRelicSlot() end
        D.OffhandHasWeapon, D.OffhandHasShield, D.AmmoNeeded = None, None, UnitUsesAmmo
    end
    -- The bars of the unit frame, which the sheet turns the numbers on for
    if rawget(_G, "PlayerFrame_GetHealthBar") == nil or not PlayerFrame_GetHealthBar() then
        local bar = CreateFrame("StatusBar")
        bar:Hide()
        bar.ShowStatusBarText, bar.HideStatusBarText = nop, nop
        PlayerFrame_GetHealthBar = function() return bar end
        PlayerFrame_GetManaBar = PlayerFrame_GetHealthBar
        PlayerFrame_GetAlternatePowerBar = nop
        StatusTrackingBarManager = { SetTextLocked = nop, UpdateBarsShown = nop }
        PlayerFrameHealthBar, PlayerFrameManaBar, PetFrameHealthBar, PetFrameManaBar = bar, bar, bar, bar
    end
end

-- Lists with headings that fold: skills and reputations
local function Folding(rows)
    local shut = {}
    local self = {}
    function self.List() local o, hide = {}, false; for _, r in ipairs(rows) do if r.isHeader then hide = shut[r]; o[#o + 1] = r elseif not hide then o[#o + 1] = r end end return o end
    function self.At(i)
        local r = self.List()[i]
        if not r then return end
        local c = {}
        for k, v in pairs(r) do c[k] = v end
        c.isCollapsed = shut[r] or false
        return c
    end
    function self.Fold(i, on, event) if i == 0 then for _, r in ipairs(rows) do if r.isHeader then shut[r] = on end end else local r = self.List()[i]; if r then shut[r] = on end end Later(0, event) end
    return self
end

local function Skills(pl)
    local rows, cap = {}, pl.level * 5
    local function Header(name) rows[#rows + 1] = { name = name, isHeader = true, skillID = -#rows - 100 } end
    local function Row(name, id, rank, top, lose) rows[#rows + 1] = { name = name, skillID = id, rank = rank, maxRank = top, isAbandonable = lose } end
    local t = { GetProfessions() }
    local first = {}
    for i = 1, 5 do if t[i] then local n, _, r, m, _, _, line = GetProfessionInfo(t[i]); first[#first + 1] = { n, line, r, m, not (line == 185 or line == 356 or line == 129) } end end
    for _, primary in ipairs({ true, false }) do
        local any
        for _, x in ipairs(first) do if x[5] == primary then
            if not any then any = true; Header(primary and (PROFESSIONS or "Professions") or (SECONDARY_SKILLS or "Secondary Skills")) end
            Row(x[1], x[2], x[3], x[4], primary)
        end end
    end
    Header(WEAPON_SKILLS or "Weapon Skills")
    local W = { WARRIOR = { 43, 44, 54, 55 }, PALADIN = { 43, 54, 55, 160 }, HUNTER = { 44, 45, 46, 229 }, ROGUE = { 43, 54, 173 }, PRIEST = { 54, 136, 173, 228 }, SHAMAN = { 44, 54, 136, 173 }, MAGE = { 43, 136, 173, 228 }, WARLOCK = { 43, 136, 173, 228 }, DRUID = { 54, 136, 160, 173 } }
    local NAMES = { [43] = "Swords", [44] = "Axes", [45] = "Bows", [46] = "Guns", [54] = "Maces", [55] = "Two-Handed Swords", [136] = "Staves", [160] = "Two-Handed Maces", [173] = "Daggers", [228] = "Wands", [229] = "Polearms" }
    Row("Defense", 95, cap, cap)
    for i, id in ipairs(W[pl.class] or W.WARRIOR) do Row(NAMES[id], id, i < 3 and cap or floor(cap * 0.8), cap) end
    Row("Unarmed", 162, floor(cap * 0.4), cap)
    Header(LANGUAGES_LABEL or "Languages")
    Row(pl.faction == "Horde" and "Orcish" or "Common", pl.faction == "Horde" and 109 or 98, 300, 300)
    for _, r in ipairs(rows) do
        r.isHeader = r.isHeader or false
        r.rank, r.maxRank, r.modifier, r.numTempPoints, r.parentSkillLineID, r.skillLineCategoryID = r.rank or 0, r.maxRank or 1, 0, 0, 0, 0
        r.isAbandonable, r.isChild, r.description, r.stepCost, r.rankCost, r.minLevel, r.skillCostType = r.isAbandonable or false, false, "", 0, 0, 0, 0
    end
    local L, picked = Folding(rows), 0
    local I = C_SkillInfo
    if I then
        I.GetNumSkillLines, I.GetSkillLineInfo = function() return #L.List() end, L.At
        I.GetSkillLineInfoByID = function(id) for _, r in ipairs(rows) do if r.skillID == id then return r end end end
        I.GetSelectedSkill, I.SetSelectedSkill = function() return picked end, function(i) picked = i end
        I.ExpandSkillHeader, I.CollapseSkillHeader = function(i) L.Fold(i, nil, "SKILL_LINES_CHANGED") end, function(i) L.Fold(i, true, "SKILL_LINES_CHANGED") end
    end
    function GetNumSkillLines() return #L.List() end
    function GetSkillLineInfo(i) local r = L.At(i); if r then return r.name, r.isHeader, not r.isCollapsed, r.rank, 0, 0, r.maxRank, r.isAbandonable, 0, 0, 0, 0, r.description end end
    function GetSelectedSkill() return picked end
    function SetSelectedSkill(i) picked = i end
    function ExpandSkillHeader(i) L.Fold(i, nil, "SKILL_LINES_CHANGED") end
    function CollapseSkillHeader(i) L.Fold(i, true, "SKILL_LINES_CHANGED") end
end

local function Reputations(pl)
    local rows, skip = {}, nil
    for _, f in ipairs(FACTIONS) do
        if not f[3] then skip = f[1] == (pl.faction == "Horde" and "Alliance" or "Horde") end
        if not skip then
            local s = f[3] or 4
            rows[#rows + 1] = { factionID = f[2], name = f[1], description = "", reaction = s, currentReactionThreshold = FROM[s], nextReactionThreshold = FROM[s + 1], currentStanding = FROM[s] + (f[4] or 0), atWarWith = s < 3, canToggleAtWar = s < 4,
                isChild = false, isHeader = not f[3], isHeaderWithRep = false, isWatched = false, hasBonusRepGain = false, canSetInactive = f[3] ~= nil, isAccountWide = false }
        end
    end
    local L, picked = Folding(rows), 0
    local R = C_Reputation
    if R then
        R.GetNumFactions, R.GetFactionDataByIndex = function() return #L.List() end, L.At
        R.GetFactionDataByID = function(id) for _, r in ipairs(rows) do if r.factionID == id then return r end end end
        R.GetSelectedFaction, R.SetSelectedFaction = function() return picked end, function(i) picked = i end
        R.ExpandFactionHeader, R.CollapseFactionHeader = function(i) L.Fold(i, nil, "UPDATE_FACTION") end, function(i) L.Fold(i, true, "UPDATE_FACTION") end
        R.IsFactionActive = function() return true end
        for _, n in ipairs({ "IsMajorFaction", "IsAccountWideReputation", "IsFactionParagon", "IsFactionParagonForCurrentPlayer", "AreLegacyReputationsShown" }) do R[n] = None end
        R.GetReputationSortType = Zero
    end
    if C_GossipInfo then C_GossipInfo.GetFriendshipReputation = function() return { friendshipFactionID = 0, standing = 0, maxRep = 0, text = "", texture = 0, reaction = "", reactionThreshold = 0 } end end
    function GetNumFactions() return #L.List() end
    function GetFactionInfo(i) local r = L.At(i); if r then return r.name, "", r.reaction, r.currentReactionThreshold, r.nextReactionThreshold, r.currentStanding, r.atWarWith, r.canToggleAtWar, r.isHeader, r.isCollapsed, not r.isHeader, false, false, r.factionID, false, false end end
    function GetSelectedFaction() return picked end
    function SetSelectedFaction(i) picked = i end
    function ExpandFactionHeader(i) L.Fold(i, nil, "UPDATE_FACTION") end
    function CollapseFactionHeader(i) L.Fold(i, true, "UPDATE_FACTION") end
    IsFactionInactive = None
end

local function Vendor(pl)
    local goods = {}
    for _, l in ipairs({ S.Items({ classes = { { 0 } }, qualities = { 1 }, high = pl.level, limit = 6 }), S.Items({ classes = { { 7 } }, qualities = { 1 }, high = pl.level, limit = 6 }),
        S.Items({ classes = { { 4 }, { 2 } }, qualities = { 1, 2 }, low = max(1, pl.level - 10), high = pl.level, limit = 6 }) }) do for _, id in ipairs(l) do goods[#goods + 1] = id end end
    local function At(i)
        local x = E.Item(goods[i])
        if x then return { name = x.name, texture = x.icon, price = max(5, floor((S.Price(x.id) or 1000) / 4)), stackCount = x.cls == 0 and 5 or 1, numAvailable = i % 7 == 0 and 2 or -1, isPurchasable = true, isUsable = true, hasExtendedCost = false, isQuestStartItem = false } end
    end
    C_MerchantFrame = C_MerchantFrame or {}
    local M = C_MerchantFrame
    M.GetItemInfo = At
    M.GetMerchantCurrencies = function() return {} end
    M.GetNumJunkItems, M.IsSellAllJunkEnabled, M.IsMerchantItemRefundable = Zero, function() return true end, None
    function GetMerchantNumItems() return #goods end
    function GetMerchantItemInfo(i) local x = At(i); if x then return x.name, x.texture, x.price, x.stackCount, x.numAvailable, true, true, false end end
    E.tips.SetMerchantItem = function(i) return goods[i] end
    function GetMerchantItemLink(i) local x = E.Item(goods[i]); return x and x.link end
    function GetMerchantItemID(i) return goods[i] end
    function GetMerchantItemMaxStack() return 20 end
    GetMerchantItemCostInfo, GetNumBuybackItems = Zero, Zero
    function GetBuybackItemInfo() end
    function GetMerchantCurrencies() end
    function CanAffordMerchantItem() return -1 end
    function CanMerchantRepair() return true end
    function GetRepairAllCost() return 12345, true end
    function GetMerchantFilter() return LE_LOOT_FILTER_ALL or 1 end
    CanGuildBankRepair, InRepairMode = None, None
    for _, n in ipairs({ "SetMerchantFilter", "ResetSetMerchantFilter", "CloseMerchant", "ShowRepairCursor", "HideRepairCursor" }) do _G[n] = nop end
    function BuyMerchantItem(i, n) HOST.log("chat", "[buy] " .. (n or 1) .. " x " .. (At(i) or {}).name) end
end

local function Trainer(pl)
    local line = S.MainTrade()
    local t = line and HOST.trade(line)
    local mine, rank, cap = {}, 0, 0
    for i = 1, 5 do local a = select(i, GetProfessions()); if a then local _, _, r, m, _, _, l = GetProfessionInfo(a); if l == line then rank, cap = r, m end end end
    local on = { available = true, unavailable = true, used = false }
    for _, r in ipairs(t and t.recipes or {}) do
        -- What drops in the world isn't on offer: only what makes something ordinary or better is guessed to be.
        local i = r.made > 0 and E.Item(r.made)
        if (i or r.enchant) and r.low > 0 then
            mine[#mine + 1] = { name = i and i.name or HOST.spell(r.spell), icon = i and i.icon or select(2, HOST.spell(r.spell)), need = r.low, kind = r.low <= rank - 10 and "used" or r.low <= rank and "available" or "unavailable", item = r.made, spell = r.spell, cost = r.low * r.low * 3 + 50 }
        end
    end
    local function Shown() local o = {}; for _, x in ipairs(mine) do if on[x.kind] then o[#o + 1] = x end end return o end
    local function At(i) return Shown()[i] end
    local picked = 1
    C_Trainer = C_Trainer or {}
    C_Trainer.GetTrainerType = function() return Enum.TrainerType and Enum.TrainerType.Tradeskill or 2 end
    C_Trainer.GetCategorizeTrainerUI = None
    function GetNumTrainerServices() return #Shown() end
    if E.P.classic then function GetTrainerServiceInfo(i) local x = At(i); if x then return x.name, "", x.kind, true end end
    else function GetTrainerServiceInfo(i) local x = At(i); if x then return x.name, x.kind, x.icon, 0, "", "" end end end
    function GetTrainerServiceStepIndex() end
    E.tips.SetTrainerService = function(i) local x = At(i); if x then if x.item > 0 then return x.item end return nil, x.spell end end
    function GetTrainerServiceIcon(i) local x = At(i); return x and x.icon end
    function GetTrainerServiceSkillReq(i) local x = At(i); if x then return t.name, x.need, x.need <= rank end end
    function GetTrainerServiceCost(i) local x = At(i); return x and x.cost or 0, false end
    function GetTrainerServiceItemLink(i) local x = At(i); local item = x and x.item > 0 and E.Item(x.item); return item and item.link end
    function GetTrainerServiceSkillLine() return t and t.name end
    function GetTrainerServiceDescription() return "" end
    function GetTrainerTradeskillRankValues() return rank, cap, 0 end
    function GetTrainerServiceTypeFilter(k) return on[k] end
    function SetTrainerServiceTypeFilter(k, v) on[k] = v and v ~= 0 or false; Later(0, "TRAINER_UPDATE") end
    function GetTrainerSelectionIndex() return picked end
    function SelectTrainerService(i) picked = i end
    function GetTrainerGreetingText() return "Greetings! Can I teach you how to work a trade?" end
    function IsTradeskillTrainer() return true end
    function GetTrainerSkillLines() end
    GetTrainerServiceNumAbilityReq, GetTrainerServiceLevelReq, GetNumTrainerSkillLines = Zero, Zero, Zero
    IsTrainerServiceLearnSpell, IsTrainerServiceSkillStep = None, None
    BuyTrainerService, CloseTrainer = nop, nop
end

local function Talk()
    QuestCache = QuestCache or { Get = function(_, id) return { questID = id, IsCampaign = None, IsLegendary = None, IsImportant = None, IsMeta = None, IsComplete = None, IsRepeatableQuest = None, IsDaily = None } end }
    local QUESTS = { { "Sharp Teeth", 24, 901 }, { "A Letter Unsent", 26, 902 } }
    local options = { { name = "I would like to browse your goods.", icon = 132060 }, { name = "What do you know about this place?", icon = 132053 }, { name = "Make this inn your home.", icon = 132052 } }
    for i, o in ipairs(options) do o.gossipOptionID, o.rewards, o.status, o.flags, o.orderIndex, o.selectOptionWhenOnlyOption = i, {}, 0, 0, i - 1, false end
    C_GossipInfo = C_GossipInfo or {}
    local G = C_GossipInfo
    G.GetText = function() return "Well met, " .. UnitName("player") .. ". What brings you here?" end
    G.GetOptions, G.GetNumOptions = function() return options end, function() return #options end
    local function Quest(q, done) return { title = q[1], questLevel = q[2], questID = q[3], isTrivial = false, frequency = 0, repeatable = false, isComplete = done, isLegendary = false, isIgnored = false, isImportant = false, isMeta = false, questInfoID = 0 } end
    G.GetAvailableQuests = function() return { Quest(QUESTS[1], false) } end
    G.GetActiveQuests = function() return { Quest(QUESTS[2], true) } end
    G.GetNumAvailableQuests, G.GetNumActiveQuests = function() return 1 end, function() return 1 end
    G.GetFriendshipReputation = G.GetFriendshipReputation and function() return { friendshipFactionID = 0, standing = 0, maxRep = 0, text = "", texture = 0, reaction = "", reactionThreshold = 0 } end
    G.SelectOption, G.SelectOptionByIndex, G.SelectAvailableQuest, G.SelectActiveQuest, G.CloseGossip = nop, nop, nop, nop, nop
end

local function Quest(pl)
    local reward = S.Items({ classes = { { 4 } }, qualities = { 2 }, low = max(1, pl.level - 10), high = pl.level, limit = 3 })
    E.tips.SetQuestItem = function(_, i) return reward[i] end
    function GetQuestID() return 901 end
    function GetTitleText() return "Sharp Teeth" end
    function GetQuestText() return "The wolves have grown bold since the winter. They come down to the road at night, and they no longer run from torches.\n\nThin them out, and bring me proof of it. I'll see that you're paid." end
    function GetObjectiveText() return "Bring 8 Sharp Teeth to the huntsman." end
    function GetProgressText() return "Have you dealt with the wolves?" end
    function GetRewardText() return "The road will be quieter tonight. Take your pick." end
    function GetGreetingText() return "Yes?" end
    function GetNumQuestChoices() return #reward end
    function GetQuestItemInfo(_, i) local x = E.Item(reward[i]); if x then return x.name, x.icon, 1, x.quality, true, x.id, 0 end end
    function GetQuestItemLink(_, i) local x = E.Item(reward[i]); return x and x.link end
    function GetQuestItemInfoLootType() return 0 end
    function GetRewardMoney() return 4500 end
    function GetRewardXP() return pl.level < E.P.maxLevel and 1350 or 0 end
    function GetQuestBackgroundMaterial() return nil end
    function GetQuestPortraitGiver() return 0, 0, 0, "", "" end
    function GetQuestPortraitTurnIn() return 0, 0, 0, "", "" end
    function GetSpellReward() end
    function GetRewardTitle() end
    for _, n in ipairs({ "GetNumQuestRewards", "GetNumQuestItems", "GetNumQuestCurrencies", "GetNumRewardCurrencies", "GetNumRewardSpells", "GetQuestMoneyToGet", "GetSuggestedGroupSize", "GetSuggestedGroupNum", "GetRewardSkillPoints", "GetRewardHonor", "GetRewardArenaPoints", "GetRewardArtifactXP", "GetNumActiveQuests", "GetNumAvailableQuests", "GetNumQuestLogRewardSpells" }) do _G[n] = Zero end
    for _, n in ipairs({ "QuestIsFromAdventureMap", "QuestIsFromAreaTrigger", "QuestGetAutoAccept", "QuestFlagsPVP", "IsQuestItemHidden", "QuestCanHaveWarModeBonus", "QuestHasQuestSessionBonus" }) do _G[n] = None end
    function IsQuestCompletable() return true end
    AcceptQuest, DeclineQuest, CloseQuest, CompleteQuest, GetQuestReward = nop, nop, nop, nop, nop
    if C_QuestOffer then C_QuestOffer.GetQuestOfferMajorFactionReputationRewards, C_QuestOffer.GetQuestRewardCurrencyInfo, C_QuestOffer.GetHideRequiredItems = function() return {} end, nop, None end
    if C_QuestInfoSystem then C_QuestInfoSystem.GetQuestRewardSpells, C_QuestInfoSystem.HasQuestRewardSpells, C_QuestInfoSystem.GetQuestRewardCurrencies = function() return {} end, None, function() return {} end end
    if C_QuestLog then C_QuestLog.GetRequiredMoney, C_QuestLog.GetQuestDetailsTheme, C_QuestLog.QuestContainsFirstTimeRepBonusForPlayer, C_QuestLog.ShouldShowQuestRewards = Zero, nop, None, function() return true end end
end

local function Trading(pl)
    local bags, theirs = E.P.bags, S.Items({ classes = { { 7 } }, high = pl.level, limit = 3 })
    local function Mine(i) local x = i < 3 and bags[i + 1]; return x and E.Item(x.id), x and x.count or 1 end
    function GetTradePlayerItemInfo(i) local x, n = Mine(i); if x then return x.name, x.icon, n, x.quality, nil, false, false, x.id end return nil, nil, 0, E.P.classic and 1 or nil, nil, false, false, 0 end
    function GetTradePlayerItemLink(i) local x = Mine(i); return x and x.link end
    function GetTradeTargetItemInfo(i) local x = E.Item(theirs[i]); if x then return x.name, x.icon, i * 4, x.quality, true, nil, x.id end return nil, nil, 0, E.P.classic and 1 or nil, true, nil, 0 end
    function GetTradeTargetItemLink(i) local x = E.Item(theirs[i]); return x and x.link end
    E.tips.SetTradePlayerItem = function(i) local x = Mine(i); return x and x.id end
    E.tips.SetTradeTargetItem = function(i) return theirs[i] end
    function GetTargetTradeMoney() return 25000 end
    GetPlayerTradeMoney, GetCursorMoney = Zero, Zero
    CloseTrade, AcceptTrade, CancelTradeAccept, ClickTradeButton, SetTradeMoney = nop, nop, nop, nop, nop
    C_TradeInfo = C_TradeInfo or {}
    C_TradeInfo.ShouldShowTradeOfferWarning, C_TradeInfo.SetTradeMoney = None, nop
end

local function Social()
    QuickJoinToastButton = QuickJoinToastButton or {}
    QuickJoinToastButton.UpdateDisplayedFriendCount = nop        -- by the chat window, which isn't here
    local many = C_FriendList.GetNumFriends() == 0
    if many then       -- alone, the list is still worth seeing with people in it
        C_FriendList.GetNumFriends, C_FriendList.GetNumOnlineFriends = function() return 12 end, function() local n = 0; for i = 1, 12 do if S.Player(i + 50).online then n = n + 1 end end return n end
        C_FriendList.GetFriendInfoByIndex = function(i)
            if i < 1 or i > 12 then return end
            local w = S.Player(i + 50)
            return { name = w.name, level = w.level, className = w.className, area = w.zone, connected = w.online, guid = w.guid, notes = "", rafLinkType = 0, mobile = false, afk = false, dnd = false }
        end
    end
    C_FriendList.IsLegacyFriendSystemEnabled = function() return true end
    C_FriendList.GetNumIgnores, C_FriendList.GetSelectedFriend, C_FriendList.GetSelectedIgnore = Zero, Zero, Zero
    function BNGetNumFriends() return 0, 0, 0, 0 end
    BNGetNumFriendInvites, BNGetNumBlocked, BNGetSelectedFriend, BNGetSelectedBlock = Zero, Zero, Zero, Zero
    function BNGetInfo() return nil, nil, nil, "", false, false, false end
    BNFeaturesEnabled, BNFeaturesEnabledAndConnected, BNConnected = None, None, None
end

local function Banking()
    if E.P.classic then E.P.bankBag = -1 return end
    local B = C_Bank
    local own = Enum.BankType and Enum.BankType.Character or 0
    B.AreAnyBankTypesViewable, B.CanViewBank, B.CanUseBank = function() return true end, function(t) return t == own end, function(t) return t == own end
    B.CloseBankFrame, B.FetchBankLockedReason = nop, nop
    local bag = Enum.BagIndex and Enum.BagIndex.CharacterBankTab_1 or 6
    E.P.bankBag = bag
    B.ShouldUsePlayerBagsInBank = function() return true end
    B.FetchMaxNumBankTabs = function(t) return t == own and 6 or 0 end
    B.BankBagTypeAndIDToInvSlot = function(_, i) return 63 + i end
    B.FetchPurchasedBankTabData = function(t) return t == own and { { ID = bag, bankType = own, name = "Bank", icon = 133633, depositFlags = 0, tabNameEditBoxHeader = "", tabCleanupConfirmation = "" } } or {} end
    B.FetchPurchasedBankTabIDs = function(t) return t == own and { bag } or {} end
    B.FetchNumPurchasedBankTabs = function(t) return t == own and 1 or 0 end
    B.HasMaxBankTabs, B.CanPurchaseBankTab, B.FetchDepositedMoney = None, function(t) return t == own end, Zero
    B.FetchNextPurchasableBankTabData = function() return { tabCost = 100000, canAfford = true, purchasePromptTitle = "", purchasePromptBody = "", purchasePromptConfirmation = "" } end
    B.DoesBankTypeSupportAutoDeposit, B.DoesBankTypeSupportMoneyTransfer = None, None
end

local function Macros()
    -- An account with none written yet
    GetNumMacros, GetMacroIndexByName = function() return 0, 0 end, Zero
    MAX_ACCOUNT_MACROS, MAX_CHARACTER_MACROS = MAX_ACCOUNT_MACROS or 120, MAX_CHARACTER_MACROS or 18
end

function E.Panels()
    local pl, w = E.P.player, S.windows
    if not next(w) then return end
    S.npc = { name = "Aldren Fletcher", className = "Warrior", class = "WARRIOR", classID = 1, race = "Human", level = 30, guid = "Creature-0-1-0-1-1423-0000000001", sex = 2, health = 2000, now = 2000, online = true, role = "NONE", rank = 0, n = 0 }
    IsAccountSecured = function() return true end
    -- Faces are 3D models, which nothing here draws: the game's own blank one stands in.
    SetPortraitTexture = function(t) if not t then return end t:SetTexture("Interface\\CharacterFrame\\TempPortrait"); t:SetTexCoord(0, 1, 0, 1) end
    if w.Character or w.Professions or w.Bags then Sheet(pl); Skills(pl); Reputations(pl) end
    if w.Bags or w.Bank then
        EditModeUtil = EditModeUtil or {}
        EditModeUtil.GetRightActionBarWidth, EditModeUtil.GetBottomActionBarHeight = Zero, Zero       -- no action bars to make room for
        E.P.cvars.combinedBags = E.P.cvars.combinedBags or "1"
    end
    if w.Merchant then Vendor(pl) end
    if w.Trainer then Trainer(pl) end
    if w.Gossip then Talk() end
    if w.Quest then Quest(pl) end
    if w.Trade then Trading(pl) end
    if w.Friends then Social() end
    if w.Bank then Banking() end
    if w.Macros then Macros() end
end
