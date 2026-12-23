-- What GearList finds in the game: your items, its data addons, prices, two specs.
local P, saved, look, load, E = ...

-- The items the saved lists say you're wearing or carrying.
local SLOT = { HEAD = 1, NECK = 2, SHOULDERS = 3, CHEST = 5, WAIST = 6, LEGS = 7, FEET = 8, WRISTS = 9, HANDS = 10, FINGER_1 = 11, FINGER_2 = 12,
    TRINKET_1 = 13, TRINKET_2 = 14, BACK = 15, MAIN_HAND = 16, OFF_HAND = 17, RANGED = 18 }
local db = saved.GearListDB or {}
local bag = 0
for who, sets in pairs(db.sets or {}) do
    local order, active = {}, (db.active or {})[who]        -- the list on screen decides what's worn
    for _, set in ipairs(sets) do table.insert(order, set.name == active and 1 or #order + 1, set) end
    for _, set in ipairs(order) do
        for _, it in ipairs(set.items or {}) do
            if it.id and it.name then
                -- Some items' names are locked in the client files until the server sends them.
                P.items[it.id] = P.items[it.id] or { name = it.name, quality = 4, icon = nil }
            end
            local have = { id = it.id, ench = it.est and it.ench and it.ench.id or nil }
            if it.st == "equipped" and SLOT[it.slot] then P.equipped[SLOT[it.slot]] = P.equipped[SLOT[it.slot]] or have
            elseif it.st == "bags" then bag = bag + 1; P.bags[bag] = have
            elseif it.st == "bank" then P.bank[#P.bank + 1] = have end
        end
    end
end

-- Two spec groups, as on the character.
P.player.specs = 2
C_SpecializationInfo.GetCombatConfigIDForSpecGroup = function(g) return g end
C_SpecializationInfo.GetActiveSpecGroup = function() return 1 end
C_Traits.GetConfigInfo = function(c) return { ID = c, treeIDs = { 1 } } end
C_Traits.GetGroupDisplayInfoByTreeID = function()
    return { { groupID = 1, orderIndex = 1, displayName = "Balance" }, { groupID = 2, orderIndex = 2, displayName = "Feral Combat" },
        { groupID = 3, orderIndex = 3, displayName = "Restoration" } }
end
C_Traits.GetGroupCurrencyInfo = function(c)
    local r = c == 1 and { 11, 0, 40 } or { 40, 0, 11 }
    return { { traitNodeGroupID = 1, currencyInfos = { { spent = r[1] } } }, { traitNodeGroupID = 2, currencyInfos = { { spent = r[2] } } },
        { traitNodeGroupID = 3, currencyInfos = { { spent = r[3] } } } }
end

-- The real data addons, when installed.
E.DataOnly(load, "CraftRoute")
E.DataOnly(load, "ForeverDungeonJournal")

-- Made-up prices: the same item always costs the same.
E.Note("Auction prices are made up")
Auctionator = { API = { v1 = {
    GetAuctionPriceByItemID = function(_, id) return (id * 7919 % 997 + 3) * 731 end,
    GetVendorPriceByItemID = function() end,
    RegisterForDBUpdate = function() end,
} } }
