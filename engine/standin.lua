-- Stand-ins: what the server would send. Items, prices, players, auctions, mail and groups all
-- come from here, so every window and addon sees the same made-up world. Item names, maps,
-- categories and dungeons are the game's own (standin.py); people and prices are invented.
-- Nothing is random between runs: a preview looks the same each time it loads.
local HOST, E = HOST, ENGINE
local S = {}
E.standin = S
S.windows, S.trade = PROFILE.windows, PROFILE.trade      -- the game's windows that were picked, and your profession
local floor, tinsert = math.floor, table.insert
local function Hash(n, m) return ((n * 7919 + 104729) * 31 + n % 97 * 1013) % m end
local function Later(sec, event, ...) local a, n = { ... }, select("#", ...); C_Timer.After(sec, function() E.FireEvent(event, unpack(a, 1, n)) end) end

-- Players ---------------------------------------------------------------
local FIRST = { "Thaldrin", "Miravel", "Brakka", "Oswin", "Kelthar", "Sunnyvale", "Dornick", "Ysolde", "Grimtooth", "Pellan", "Marwyn", "Zuljen", "Tarbok", "Liselle",
    "Fenwick", "Orrin", "Bramblefoot", "Caelith", "Hollis", "Jorunn", "Vexley", "Nimsy", "Rookwood", "Sefira", "Ulgrim", "Wrenna", "Aldous", "Beatrix", "Cogsworth", "Druella",
    "Eomund", "Fizzbolt", "Garrick", "Hestia", "Ivarr", "Junipera", "Kragmar", "Lunette", "Mossback", "Nethys" }
local CLASS = { WARRIOR = { "Warrior", 1, "TANK", "Protection", "Fury" }, PALADIN = { "Paladin", 2, "HEALER", "Holy", "Retribution" }, HUNTER = { "Hunter", 3, "DAMAGER", "Marksmanship", "Beast Mastery" },
    ROGUE = { "Rogue", 4, "DAMAGER", "Combat", "Assassination" }, PRIEST = { "Priest", 5, "HEALER", "Holy", "Shadow" }, SHAMAN = { "Shaman", 7, "HEALER", "Restoration", "Enhancement" },
    MAGE = { "Mage", 8, "DAMAGER", "Frost", "Fire" }, WARLOCK = { "Warlock", 9, "DAMAGER", "Affliction", "Destruction" }, DRUID = { "Druid", 11, "HEALER", "Restoration", "Balance" } }
local RACE = { Alliance = { WARRIOR = "Human", PALADIN = "Dwarf", HUNTER = "Night Elf", ROGUE = "Gnome", PRIEST = "Dwarf", MAGE = "Gnome", WARLOCK = "Human", DRUID = "Night Elf" },
    Horde = { WARRIOR = "Orc", SHAMAN = "Troll", HUNTER = "Tauren", ROGUE = "Undead", PRIEST = "Undead", MAGE = "Troll", WARLOCK = "Orc", DRUID = "Tauren" } }
local ZONES = { "Orgrimmar", "Winterspring", "Eastern Plaguelands", "Tanaris", "Un'Goro Crater", "Felwood", "Burning Steppes", "Silithus" }
-- One tank, one healer and three others, again and again, so any run of five is a real party.
local ORDER = { "WARRIOR", "PRIEST", "MAGE", "ROGUE", "HUNTER", "DRUID", "WARRIOR", "WARLOCK", "HYBRID", "MAGE" }
function S.Player(n)        -- 1, 2, 3...: always the same person
    S.people = S.people or {}
    local p = S.people[n]
    if p then return p end
    local me = E.P.player
    local side = me.faction == "Horde" and "Horde" or "Alliance"
    local class = ORDER[(n - 1) % #ORDER + 1]
    if class == "HYBRID" then class = side == "Horde" and "SHAMAN" or "PALADIN" end
    local c = CLASS[class]
    local name = FIRST[(n - 1) % #FIRST + 1]
    if n > #FIRST then name = name:sub(1, 5) .. FIRST[(n * 7) % #FIRST + 1]:sub(-4) end
    local role = (class ~= "WARRIOR" or n % 10 == 1) and c[3] or "DAMAGER"
    p = { n = n, name = name, class = class, className = c[1], classID = c[2], role = role, spec = role == c[3] and c[4] or c[5], race = RACE[side][class],
        level = math.max(1, math.min(E.P.maxLevel, me.level - (me.level >= E.P.maxLevel and n % 7 == 0 and 2 or me.level < E.P.maxLevel and n % 5 or 0))), sex = n % 2 + 2,
        guid = ("Player-1-%08X"):format(n + 4096), zone = side == "Alliance" and n % 8 == 0 and "Ironforge" or ZONES[n % #ZONES + 1], online = n % 6 ~= 5,
        health = 3000 + Hash(n, 3000), rank = n == 1 and 0 or n < 5 and 1 or n < 30 and 2 or 3 }
    p.now = floor(p.health * (n % 4 == 3 and 0.55 or n % 5 == 2 and 0.8 or 1))
    S.people[n] = p
    return p
end
function S.Price(id) return HOST.price(id) end
function S.Items(filter) return HOST.finditems(filter or {}) end

-- What the client has that nothing here simulates ------------------------
-- Every function Blizzard's own code calls exists in the game, so a missing one answers
-- with nothing (or 0, for a count) instead of stopping the addon.
local function Nothing(label, name)
    local zero = name:match("^%u*Get%w*Num") or name:match("^GetMax") or name:match("Count$") or name:match("^Get%w*Price$") or name:match("^Get%w*Cost$") or name:match("^Get%w*Money$")
    return function() E.NoteUse(label) if zero then return 0 end end
end
function E.KnownGlobals()
    E.canFetch = true
    for _, n in ipairs(HOST.names("tooltip")) do if E.Tooltip[n] == nil then E.Tooltip[n] = Nothing("GameTooltip:" .. n, n) end end
    -- In the client, but used by none of Blizzard's own files.
    for n in ("IsMounted MuteSoundFile UnmuteSoundFile BNSendGameData BNSendWhisper CombatLogGetCurrentEventInfo IsMouselooking MouselookStop GetCameraZoom IsEncounterInProgress GetShapeshiftForm"):gmatch("%S+") do
        if rawget(_G, n) == nil and not HOST.known(n) then rawset(_G, n, Nothing(n, n)) end
    end
    -- No gamepad is plugged in: everything about one does nothing.
    local quiet = { __index = function() return nop end }
    GamepadMode = setmetatable(rawget(_G, "GamepadMode") or {}, quiet)
    GamepadMode.CreateBindingGroup = function() return setmetatable({}, quiet) end
    local compartment = rawget(_G, "AddonCompartmentFrame")
    if compartment and not compartment.RegisterAddon then compartment.RegisterAddon = function() end end
    local old = getmetatable(_G)
    local seen = {}
    setmetatable(_G, { __index = function(t, k)
        if type(k) ~= "string" or seen[k] then return nil end
        seen[k] = true
        local how = HOST.known(k)
        if not how then
            local names = k:sub(1, 2) == "C_" and HOST.definer("space", k)
            if names then
                local space = {}
                for n in names:gmatch("%S+") do space[n] = Nothing(k .. "." .. n, n) end
                rawset(t, k, space)
                return space
            end
            if E.Fetch("table", k) then return rawget(t, k) end
            -- A window of a part that isn't loaded: hidden, with the functions its code gives it.
            -- One this app could have loaded is missing the way it is in the game, where the code that asks is Blizzard's.
            local frame = not E.muted and not (next(S.windows) and E.windowFrames[k]) and (E.tracing or E.inWindows) and HOST.definer("frame", k)
            if frame then
                local kind, mixins = frame:match("^(%w+) ?(.*)$")
                local ok, f = pcall(CreateFrame, kind, k, UIParent)
                if not ok then return nil end
                f:Hide()
                f[0].placeholder, f[0].src = true, nil
                for m in mixins:gmatch("[^,%s]+") do if type(_G[m]) == "table" then for n, v in pairs(_G[m]) do if rawget(f, n) == nil then f[n] = v end end end end
                rawset(t, k, f)
                if type(f.OnLoad) == "function" then       -- sets up the lists its other functions use; the rest of it may not be here
                    local muted = E.muted
                    E.muted = true
                    pcall(f.OnLoad, f)
                    E.muted = muted
                    f:Hide()
                end
                E.NoteUse(k)
                return f
            end
            return nil
        end
        -- Blizzard's own function: a game window gets the real one, out of its file.
        if how == "ui" and E.inWindows ~= nil and E.Fetch("function", k) and rawget(t, k) ~= nil then return rawget(t, k) end
        rawset(t, k, Nothing(k, k))
        return rawget(t, k)
    end })
end

-- The same for the client's own C_ tables: the ones that are documented lack some of what Blizzard calls.
local function FillSpaces()
    for k, t in next, _G do
        local names = type(t) == "table" and type(k) == "string" and k:sub(1, 2) == "C_" and HOST.definer("space", k)
        if names then for n in names:gmatch("%S+") do if t[n] == nil then t[n] = Nothing(k .. "." .. n, n) end end end
    end
end

function E.Standins()
    FillSpaces()
    E.Trades()
    if C_UIFileAsset then C_UIFileAsset.IsKnownFile = function(f) return HOST.hasfile(f) end end
    local P, pl, Item = E.P, E.P.player, E.Item
    local size = P.group or 0       -- how many are in your group, you included; 0 for alone

    -- Units: "player" is you, then party1-4 or raid1-40 out of the roster.
    local me = setmetatable({ guid = "Player-1-00000001", sex = 2, health = 4000, now = 4000, online = true, role = CLASS[pl.class] and CLASS[pl.class][3] or "DAMAGER", rank = 1, n = 0, zone = pl.zone }, { __index = pl })
    local function Who(u)
        if u == nil then return me end
        if type(u) ~= "string" then return nil end
        u = u:lower()
        if u == "player" or u == pl.name:lower() or size > 5 and u == "raid1" then return me end
        if u == "npc" then return S.npc end      -- whoever the game's window is talking to
        if size == 0 then return nil end
        local n = tonumber(u:match("^party(%d)$"))
        if n then return n < math.min(size, 5) and n > 0 and S.Player(n) or nil end
        n = tonumber(u:match("^raid(%d+)$"))
        if n and size > 5 then return n > 1 and n <= size and S.Player(n - 1) or nil end
        for i = 1, size - 1 do if S.Player(i).name:lower() == u then return S.Player(i) end end
    end
    S.Who = Who
    function UnitName(u) local w = Who(u); if w then return w.name, nil end end
    UnitNameUnmodified, UnitPVPName = UnitName, UnitName
    function UnitFullName(u) local w = Who(u); if w then return w.name, w == me and (pl.realm:gsub("[%s%-]", "")) or nil end end
    function GetUnitName(u) return (UnitName(u)) end
    function UnitExists(u) return u ~= nil and Who(u) ~= nil end
    function UnitIsUnit(a, b) return a == b or Who(a) ~= nil and a ~= nil and b ~= nil and Who(a) == Who(b) end
    function UnitIsPlayer(u) return u ~= nil and Who(u) ~= nil end
    function UnitClass(u) local w = Who(u); if w then return w.className, w.class, w.classID end end
    function UnitClassBase(u) local w = Who(u); if w then return w.class, w.classID end end
    function UnitRace(u) local w = Who(u); if w then return w.race, (w.race:gsub(" ", "")), 4 end end
    function UnitSex(u) local w = Who(u); return w and w.sex or 2 end
    function UnitLevel(u) local w = Who(u); return w and w.level or 0 end
    UnitEffectiveLevel = UnitLevel
    function UnitGUID(u) local w = u and Who(u); return w and w.guid or nil end
    function UnitHealth(u) local w = Who(u); return w and w.now or 0 end
    function UnitHealthMax(u) local w = Who(u); return w and w.health or 0 end
    function UnitIsConnected(u) local w = Who(u); return w and w.online or false end
    function UnitIsVisible(u) return Who(u) ~= nil end
    function UnitInRange(u) return Who(u) ~= nil, true end
    function UnitGroupRolesAssigned(u) local w = Who(u); return size > 0 and w and w.role or "NONE" end
    function UnitInParty(u) return size > 0 and Who(u) ~= nil end
    function UnitInRaid(u) local w = Who(u); if size > 5 and w then return w.n + 1 end end
    function UnitIsGroupLeader(u) return size > 0 and Who(u) == me end
    function UnitIsGroupAssistant() return false end
    function UnitIsDeadOrGhost() return false end
    UnitIsDead, UnitIsGhost, UnitIsAFK, UnitIsDND = UnitIsDeadOrGhost, UnitIsDeadOrGhost, UnitIsDeadOrGhost, UnitIsDeadOrGhost
    function UnitPowerType(u) local w = Who(u); local c = w and w.class; if c == "WARRIOR" then return 1, "RAGE" elseif c == "ROGUE" then return 3, "ENERGY" end return 0, "MANA" end
    function UnitPowerMax(u) local t = UnitPowerType(u); return t == 0 and 6000 or 100 end
    function UnitPower(u) local w = Who(u); return floor(UnitPowerMax(u) * (w and w ~= me and (60 + Hash(w.n, 40)) / 100 or 1)) end
    function IsInGroup() return size > 0 end
    function IsInRaid() return size > 5 end
    function GetNumGroupMembers() return size end
    function GetNumSubgroupMembers() return size > 0 and math.min(size, 5) - 1 or 0 end
    function GetRaidRosterInfo(i)
        local w = Who("raid" .. i) or size <= 5 and (i == 1 and me or Who("party" .. (i - 1)))
        if size == 0 or not w then return end
        return w.name, w == me and 2 or 0, floor((i - 1) / 5) + 1, w.level, w.className, w.class, w.zone, w.online, false, nil, false, w.role
    end
    function GetPlayerInfoByGUID(guid)
        for i = 0, 80 do local w = i == 0 and me or S.Player(i); if w.guid == guid then return w.className, w.class, w.race, w.race:gsub(" ", ""), w.sex, w.name, "" end end
    end

    -- Guild and friends come with a group: alone, an addon sees neither.
    local guild = size > 0 and 45 or 0
    local RANKS = { [0] = "Guild Master", "Officer", "Member", "Initiate" }
    function IsInGuild() return guild > 0 end
    function GetGuildInfo(u) if guild > 0 and Who(u) then return "The Placeholders", RANKS[Who(u).rank], Who(u).rank end end
    function GetNumGuildMembers() local on = 0; for i = 1, guild do if S.Player(i).online then on = on + 1 end end return guild, on, on end
    function GetGuildRosterInfo(i)
        if i < 1 or i > guild then return end
        local w = S.Player(i)
        return w.name .. "-" .. (pl.realm:gsub("[%s%-]", "")), RANKS[w.rank], w.rank, w.level, w.className, w.zone, "", "", w.online, 0, w.class, 0, 0, false, false, 5, w.guid
    end
    C_FriendList = C_FriendList or {}
    local friends = size > 0 and 12 or 0
    C_FriendList.GetNumFriends = function() return friends end
    C_FriendList.GetNumOnlineFriends = function() return friends > 0 and 10 or 0 end
    C_FriendList.GetFriendInfoByIndex = function(i)
        if i < 1 or i > friends then return end
        local w = S.Player(i + 50)
        return { name = w.name, level = w.level, className = w.className, area = w.zone, connected = w.online, guid = w.guid, notes = "", rafLinkType = 0, mobile = false, afk = false, dnd = false }
    end
    local who = 0
    C_FriendList.SendWho = function() who = 24; Later(0.2, "WHO_LIST_UPDATE") end
    C_FriendList.GetNumWhoResults = function() return who, who end
    C_FriendList.GetWhoInfo = function(i)
        local w = S.Player(i + 60)
        return { fullName = w.name, fullGuildName = i % 3 > 0 and "The Placeholders" or "", level = w.level, raceStr = w.race, classStr = w.className, area = w.zone, filename = w.class, gender = w.sex }
    end

    -- Item categories, by their real names
    local I = C_Item
    I.GetItemClassInfo = function(c) return HOST.itemclass(c) end
    I.GetItemSubClassInfo = function(c, s) return HOST.itemsubclass(c, s), true end
    GetItemClassInfo, GetItemSubClassInfo = I.GetItemClassInfo, I.GetItemSubClassInfo
    I.DoesItemExistByID = function(v) return Item(v, true) ~= nil end
    I.IsItemDataCachedByID = I.DoesItemExistByID
    I.RequestLoadItemDataByID = function(v) local i = Item(v); if i then Later(0, "ITEM_DATA_LOAD_RESULT", i.id, true) end end
    Kiosk = { IsEnabled = function() return false end, AllowedMapIDs = {} }     -- trade-show machines
    local SLOTS = { [0] = "INVTYPE_NON_EQUIP", "INVTYPE_HEAD", "INVTYPE_NECK", "INVTYPE_SHOULDER", "INVTYPE_BODY", "INVTYPE_CHEST", "INVTYPE_WAIST", "INVTYPE_LEGS", "INVTYPE_FEET", "INVTYPE_WRIST",
        "INVTYPE_HAND", "INVTYPE_FINGER", "INVTYPE_TRINKET", "INVTYPE_WEAPON", "INVTYPE_SHIELD", "INVTYPE_RANGED", "INVTYPE_CLOAK", "INVTYPE_2HWEAPON", "INVTYPE_BAG", "INVTYPE_TABARD",
        "INVTYPE_ROBE", "INVTYPE_WEAPONMAINHAND", "INVTYPE_WEAPONOFFHAND", "INVTYPE_HOLDABLE", "INVTYPE_AMMO", "INVTYPE_THROWN", "INVTYPE_RANGEDRIGHT", "INVTYPE_QUIVER", "INVTYPE_RELIC" }
    I.GetItemInventorySlotInfo = function(v) return SLOTS[v] and (rawget(_G, SLOTS[v]) or SLOTS[v]) end

    -- The auction house of the classic clients: pages of 50, asked for by number.
    if E.P.classic then
        local found, page = {}, 0
        function CanSendAuctionQuery() return true, true end
        function QueryAuctionItems(text, low, high, at, _, quality, _, _, filters)
            local classes = {}
            for _, f in ipairs(filters or {}) do classes[#classes + 1] = { f.classID, f.subClassID, f.inventoryType } end
            local qualities = {}
            if quality and quality > 0 then for q = quality, 5 do qualities[#qualities + 1] = q end end
            found, page = S.Items({ text = text or "", classes = classes, qualities = qualities, low = tonumber(low) or 0, high = tonumber(high) or 0, limit = 200 }), at or 0
            Later(0.15, "AUCTION_ITEM_LIST_UPDATE")
        end
        local function At(list, i) return list == "list" and found[page * 50 + i] or nil end
        function GetNumAuctionItems(list) if list ~= "list" then return 0, 0 end return max(0, min(50, #found - page * 50)), #found end
        function GetAuctionItemInfo(list, i)
            local id = At(list, i)
            local it = id and Item(id)
            if not it then return end
            local n = it.cls ~= 2 and it.cls ~= 4 and it.cls ~= 1 and it.cls ~= 9 and 1 + Hash(id, 20) or 1
            local price, who = S.Price(id) * n, S.Player(Hash(id, 70) + 1).name
            return it.name, it.icon, n, it.quality, true, it.level, "REQ_LEVEL_ABBR", floor(price * 0.8), 0, price, 0, false, nil, who, who, 0, id, true
        end
        function GetAuctionItemLink(list, i) local id = At(list, i); return id and Item(id).link end
        function GetAuctionItemTimeLeft(list, i) return At(list, i) and 2 + Hash(i, 3) or nil end
        function GetAuctionItemBattlePetInfo() end
        function GetAuctionDeposit() return 0 end
        function GetAuctionSellItemInfo() end
        local picked = {}
        function GetSelectedAuctionItem(list) return picked[list] or 0 end
        function SetSelectedAuctionItem(list, i) picked[list] = i end
    end

    -- Auction house. A browse searches the whole item table, so typing a name finds it.
    local AH = C_AuctionHouse
    if AH then
        local function Key(id) return { itemID = id, itemLevel = 0, itemSuffix = 0, battlePetSpeciesID = 0 } end
        local function Commodity(id) local i = Item(id); return i ~= nil and i.cls ~= 2 and i.cls ~= 4 and i.cls ~= 1 and i.cls ~= 9 end
        local browse, favourites = {}, {}
        local function Compare(sorts, get)
            return function(a, b)
                for _, s in ipairs(sorts or {}) do
                    local x, y = get(a, s.sortOrder), get(b, s.sortOrder)
                    if x and y and x ~= y then if s.reverseSort then return x > y end return x < y end
                end
                return a.at < b.at
            end
        end
        local O = Enum.AuctionHouseSortOrder or {}
        local function Fill(ids, sorts)
            browse = {}
            for n, id in ipairs(ids) do
                browse[n] = { at = n, itemKey = Key(id), totalQuantity = Commodity(id) and 5 + Hash(id, 900) or 1 + Hash(id, 4), minPrice = S.Price(id), containsOwnerItem = false }
            end
            if sorts and #sorts > 0 then
                table.sort(browse, Compare(sorts, function(r, o)
                    if o == O.Name then return Item(r.itemKey.itemID).name elseif o == O.Level then return Item(r.itemKey.itemID).level elseif o == O.Price or o == O.Buyout then return r.minPrice end
                end))
            end
            Later(0.15, "AUCTION_HOUSE_BROWSE_RESULTS_UPDATED")
        end
        AH.SendBrowseQuery = function(q)
            local classes, qualities = {}, {}
            for _, f in ipairs(q.itemClassFilters or {}) do classes[#classes + 1] = { f.classID, f.subClassID, f.inventoryType } end
            local F = Enum.AuctionHouseFilter or {}
            for _, f in ipairs(q.filters or {}) do
                for n, v in pairs({ [F.CommonQuality or -1] = 1, [F.UncommonQuality or -2] = 2, [F.RareQuality or -3] = 3, [F.EpicQuality or -4] = 4 }) do if f == n then qualities[#qualities + 1] = v end end
            end
            Fill(S.Items({ text = q.searchString or "", classes = classes, qualities = qualities, low = q.minLevel or 0, high = q.maxLevel or 0 }), q.sorts)
        end
        AH.SearchForFavorites = function(sorts) local ids = {}; for id in pairs(favourites) do ids[#ids + 1] = id end table.sort(ids); Fill(ids, sorts) end
        AH.HasFavorites = function() return next(favourites) ~= nil end
        AH.FavoritesAreAvailable = function() return true end
        AH.IsFavoriteItem = function(k) return favourites[k.itemID] or false end
        AH.SetFavoriteItem = function(k, on) favourites[k.itemID] = on or nil; E.FireEvent("AUCTION_HOUSE_FAVORITES_UPDATED") end
        AH.GetBrowseResults = function() return browse end
        AH.HasFullBrowseResults = function() return true end
        AH.IsThrottledMessageSystemReady = function() return true end
        AH.MakeItemKey = function(id, level, suffix, pet) return { itemID = id, itemLevel = level or 0, itemSuffix = suffix or 0, battlePetSpeciesID = pet or 0 } end
        AH.GetItemKeyInfo = function(k)
            local i = Item(k.itemID)
            return i and { itemID = i.id, itemName = i.name, quality = i.quality, iconFileID = i.icon, isPet = false, isCommodity = Commodity(i.id), isEquipment = i.cls == 2 or i.cls == 4 } or nil
        end
        AH.GetItemKeyRequiredLevel = function(k) local i = Item(k.itemID); return i and i.level or 0 end
        AH.GetItemKeySampleLink = function(k) local i = Item(k.itemID); return i and i.link end
        AH.GetFilterGroups = function()
            local F, C = Enum.AuctionHouseFilter, Enum.AuctionHouseFilterCategory
            if not (F and C) then return {} end
            return { { category = C.Rarity, filters = { F.PoorQuality, F.CommonQuality, F.UncommonQuality, F.RareQuality, F.EpicQuality } } }
        end
        AH.GetTimeLeftBandInfo = function(b) local t = { [0] = { 0, 1800 }, { 1800, 7200 }, { 7200, 43200 }, { 43200, 172800 } }; t = t[b] or t[3]; return t[1], t[2] end
        AH.SupportsCopperValues = function() return true end
        AH.HasSearchResults = function() return true end
        AH.HasFullItemSearchResults, AH.HasFullCommoditySearchResults = AH.HasSearchResults, AH.HasSearchResults
        AH.HasFullOwnedAuctionResults, AH.HasFullBidResults = AH.HasSearchResults, AH.HasSearchResults

        -- One item's auctions: several sellers, dearer down the list.
        local function Listings(id)
            local out, base = {}, S.Price(id)
            for n = 1, 6 + Hash(id, 9) do
                local price = floor(base * (1 + (n - 1) * 0.04 + Hash(id + n, 5) / 100))
                out[n] = { itemKey = Key(id), itemID = id, owners = { S.Player(Hash(id + n * 3, 70) + 1).name }, totalNumberOfOwners = 1, timeLeft = 3 - n % 3, timeLeftSeconds = 3600 * (4 + n * 3),
                    auctionID = id * 100 + n, quantity = Commodity(id) and 1 + Hash(id * n, 40) or 1, itemLink = Item(id).link, containsOwnerItem = false, containsAccountItem = false,
                    containsSocketedItem = false, minBid = floor(price * 0.8), buyoutAmount = price, unitPrice = price, numOwnerItems = 0 }
            end
            return out
        end
        local made = {}
        local function For(k) local id = type(k) == "table" and k.itemID or k; if not Item(id) then return {} end made[id] = made[id] or Listings(id); return made[id] end
        local function Total(k) local n = 0; for _, r in ipairs(For(k)) do n = n + r.quantity end return n end
        AH.SendSearchQuery = function(k) if Commodity(k.itemID) then Later(0.15, "COMMODITY_SEARCH_RESULTS_UPDATED", k.itemID) else Later(0.15, "ITEM_SEARCH_RESULTS_UPDATED", k) end end
        AH.SendSellSearchQuery, AH.RefreshItemSearchResults = AH.SendSearchQuery, AH.SendSearchQuery
        AH.RefreshCommoditySearchResults = function(id) Later(0.15, "COMMODITY_SEARCH_RESULTS_UPDATED", id) end
        AH.RequestMoreItemSearchResults, AH.RequestMoreCommoditySearchResults = function() return true end, function() return true end
        AH.GetNumItemSearchResults = function(k) return #For(k) end
        AH.GetItemSearchResultInfo = function(k, i) return For(k)[i] end
        AH.GetNumCommoditySearchResults = function(id) return #For(id) end
        AH.GetCommoditySearchResultInfo = function(id, i) return For(id)[i] end
        AH.GetItemSearchResultsQuantity, AH.GetCommoditySearchResultsQuantity = Total, Total
        local function Dearest(k) local r = For(k); return r[#r] and r[#r].buyoutAmount or 0 end
        AH.GetMaxItemSearchResultBuyout, AH.GetMaxItemSearchResultBid, AH.GetMaxCommoditySearchResultPrice = Dearest, Dearest, Dearest

        -- Your own auctions and bids
        local mine, bids
        local function Mine()
            if mine then return mine end
            mine, bids = {}, {}
            for n, id in ipairs(S.Items({ classes = { { 7 }, { 2 }, { 4 } }, limit = 12 })) do
                local r = { auctionID = 9000 + n, itemKey = Key(id), itemLink = Item(id).link, status = n == 2 and 1 or 0, quantity = Commodity(id) and 5 * n or 1, timeLeft = n % 4, timeLeftSeconds = 5400 * n,
                    buyoutAmount = S.Price(id), bidAmount = n % 3 == 0 and floor(S.Price(id) * 0.7) or nil, bidder = n % 3 == 0 and S.Player(n).guid or nil, minBid = floor(S.Price(id) * 0.6) }
                if n <= 7 then mine[#mine + 1] = r else r.bidAmount, r.bidder = r.minBid, me.guid; bids[#bids + 1] = r end
            end
            return mine
        end
        AH.QueryOwnedAuctions = function() Later(0.15, "OWNED_AUCTIONS_UPDATED") end
        AH.QueryBids = function() Later(0.15, "BIDS_UPDATED") end
        AH.GetNumOwnedAuctions = function() return #Mine() end
        AH.GetOwnedAuctionInfo = function(i) return Mine()[i] end
        AH.GetOwnedAuctions = Mine
        AH.GetNumOwnedAuctionTypes = AH.GetNumOwnedAuctions
        AH.GetOwnedAuctionType = function(i) return Mine()[i] and Mine()[i].itemKey end
        AH.GetNumBids = function() Mine(); return #bids end
        AH.GetNumBidTypes = AH.GetNumBids
        AH.GetBidInfo = function(i) Mine(); return bids[i] end
        AH.GetBids = function() Mine(); return bids end
        AH.GetBidType = function(i) Mine(); return bids[i] and bids[i].itemKey end
        AH.GetMaxOwnedAuctionBuyout, AH.GetMaxOwnedAuctionBid = function() return 1000000 end, function() return 1000000 end
        AH.GetMaxBidItemBuyout, AH.GetMaxBidItemBid = AH.GetMaxOwnedAuctionBuyout, AH.GetMaxOwnedAuctionBid
        AH.GetAuctionInfoByID = function(id) return For(floor(id / 100))[id % 100] end
        if C_WowTokenPublic then C_WowTokenPublic.GetCommerceSystemStatus = function() return false, 0, 0 end end
    end

    -- Mail: one of each kind that looks different
    local house = pl.faction == "Horde" and "Orgrimmar Auction House" or "Stormwind Auction House"
    local cloth, gear, pots = S.Items({ classes = { { 7 } }, limit = 8 }), S.Items({ classes = { { 4 }, { 2 } }, limit = 8 }), S.Items({ classes = { { 0, 1 } }, limit = 8 })
    local mails = {}
    local function Mail(t) local i = t.items and Item(t.items[1][1]); t.icon = i and i.icon; if not t.items or i then mails[#mails + 1] = t end end
    if #cloth > 3 and #gear > 3 and #pots > 1 then
        Mail({ from = house, subject = "Auction successful: " .. Item(gear[1]).name, money = floor(S.Price(gear[1]) * 0.95), days = 29.6, invoice = { "seller", Item(gear[1]).name, S.Player(6).name, S.Price(gear[1]) } })
        Mail({ from = house, subject = "Auction won: " .. Item(gear[2]).name, items = { { gear[2], 1 } }, days = 29.2 })
        Mail({ from = S.Player(2).name, subject = "Mats for tonight", text = "Here's what I could farm. Save me a spot!", items = { { cloth[1], 20 }, { cloth[2], 14 }, { pots[1], 5 } }, days = 27, reply = true })
        Mail({ from = S.Player(9).name, subject = Item(gear[3]).name, items = { { gear[3], 1 } }, cod = S.Price(gear[3]), days = 2.4, reply = true })
        Mail({ from = house, subject = "Auction expired: " .. Item(cloth[3]).name, items = { { cloth[3], 10 } }, days = 12, read = true })
        Mail({ from = S.Player(4).name, subject = "Raid on Thursday", text = "Invites go out at 7:45. Bring resistance potions.", days = 0.6, read = true, reply = true })
        Mail({ from = S.Player(1).name, subject = "Your share", money = 250000, text = "From the last run.", days = 18, reply = true })
        Mail({ from = house, subject = "Outbid on " .. Item(cloth[4]).name, money = S.Price(cloth[4]), days = 28 })
    end
    function GetInboxNumItems() return #mails, #mails end
    function CheckInbox() Later(0.1, "MAIL_INBOX_UPDATE") end
    function HasNewMail() return #mails > 0 end
    function GetInboxHeaderInfo(i)
        local m = mails[i]
        if not m then return end
        local first = m.items and m.items[1]
        return m.icon, m.money and 133784 or 134327, m.from, m.subject, m.money or 0, m.cod or 0, m.days, m.items and #m.items or nil, m.read or false, false, false, m.reply or false, false,
            first and first[2] or nil, first and Item(first[1]).link or nil
    end
    function GetInboxText(i) local m = mails[i]; if m then m.read = true; return m.text or "", "Interface\\Stationery\\StationeryTest1", "Interface\\Stationery\\StationeryTest2", true, m.invoice ~= nil, false end end
    function GetInboxInvoiceInfo(i) local v = mails[i] and mails[i].invoice; if v then return v[1], v[2], v[3], 0, v[4], 1000, floor(v[4] * 0.05), 0, 0, 0, 1, false end end
    function GetInboxItem(i, n) local x = mails[i] and mails[i].items and mails[i].items[n]; local it = x and Item(x[1]); if it then return it.name, it.id, it.icon, x[2], it.quality, true, false end end
    function GetInboxItemLink(i, n) local x = mails[i] and mails[i].items and mails[i].items[n]; return x and Item(x[1]).link end
    function InboxItemCanDelete(i) return not (mails[i] and mails[i].reply) end
    if C_Mail then C_Mail.HasInboxMoney = function(i) return mails[i] and mails[i].money ~= nil or false end end

    -- Group finder: the game's own list of dungeons, raids and zones, with groups for them
    local L = C_LFGList
    if L then
        local world = HOST.activities()
        local acts, results = world.activities, {}
        L.GetPremadeGroupFinderStyle = function() return Enum.PremadeGroupFinderStyle and Enum.PremadeGroupFinderStyle.Vanilla or 1 end
        if C_LFGInfo then C_LFGInfo.CanPlayerUsePremadeGroup = function() return true end end
        L.GetAvailableCategories = function() local t = {}; for _, c in ipairs(world.order) do t[#t + 1] = c end return t end
        L.GetLfgCategoryInfo = function(c) local x = world.categories[c]; return x and { name = x, separateRecommended = false, autoChooseActivity = false, preferCurrentArea = false, showPlaystyleDropdown = true, allowCrossFaction = false } end
        L.GetAvailableActivities = function(c, g) local t = {}; for _, id in ipairs(world.list) do local a = acts[id]; if (not c or a.category == c) and (not g or a.group == g) then t[#t + 1] = id end end return t end
        L.GetAvailableActivityGroups = function(c) local t, has = {}, {}; for _, id in ipairs(world.list) do local a = acts[id]; if a.category == c and a.group > 0 and not has[a.group] then has[a.group] = true; t[#t + 1] = a.group end end return t end
        L.GetActivityGroupInfo = function(g) local x = world.groups[g]; if x then return x.name, x.order end end
        L.GetActivityInfoTable = function(id)
            local a = acts[id]
            return a and { fullName = a.name, shortName = a.name, categoryID = a.category, groupFinderActivityGroupID = a.group, ilvlSuggestion = 0, filters = 0, minLevel = a.low, minLevelSuggestion = a.low,
                maxLevelSuggestion = a.high, maxNumPlayers = a.size, displayType = a.display, orderIndex = a.order, mapID = a.map, difficultyID = a.difficulty, redirectedDifficultyID = a.difficulty,
                allowCrossFaction = false, isNormalActivity = true, useDungeonRoleExpectations = a.display == 1 } or nil
        end
        local SAY = { "Need a tank, then good to go", "Full run, all bosses", "Quests and gear, no rush", "One more healer!", "Smooth run please", "", "Know the fights", "Will summon" }
        local function Search(category, wanted)
            results = {}
            local pick = {}
            for _, id in ipairs(wanted and #wanted > 0 and wanted or L.GetAvailableActivities(category)) do
                local a = acts[id]
                if a and a.low <= pl.level and (a.high == 0 or a.high >= pl.level - 5) then pick[#pick + 1] = id end
            end
            if #pick == 0 then for _, id in ipairs(L.GetAvailableActivities(category)) do pick[#pick + 1] = id end end
            if #pick == 0 then return end
            for n = 1, 14 do
                local id = pick[(n * 5) % #pick + 1]
                local full = math.max(acts[id].size, 5)
                local solo = n > 8
                local have = solo and 1 or math.max(2, floor(full * (n % 4 + 1) / 5))
                local lead, members = n * 6, {}
                for i = 1, have do members[i] = S.Player(lead + i - 1) end
                local listed = { id }
                if solo and #pick > 2 then listed = { id, pick[(n * 5 + 1) % #pick + 1] } end
                results[n] = { members = members, info = { searchResultID = n, activityIDs = listed, leaderName = members[1].name, name = acts[id].name, comment = SAY[n % #SAY + 1], voiceChat = "", voiceMode = 0,
                    censored = false, requiredItemLevel = 0, requiredHonorLevel = 0, hasSelf = false, numMembers = have, numBNetFriends = 0, numCharFriends = 0, numGuildMates = 0, isDelisted = false, autoAccept = false,
                    isWarMode = false, age = 60 * n, generalPlaystyle = n % 4, playstyle = 0, crossFactionListing = false, newPlayerFriendly = n % 5 == 0, partyGUID = ("Party-%d-%08X"):format(n % 3 == 0 and 6936 or 6801, n), leaderDungeonScoreInfo = {}, leaderPvpRatingInfo = {} } }
            end
        end
        local function Member(p, lead)
            if not p then return nil end
            return { name = p.name, level = p.level, areaName = p.zone, className = p.className, classFilename = p.class, specName = p.spec, assignedRole = p.role, isLeader = lead, isLeaver = false,
                lfgRoles = { tank = p.role == "TANK", healer = p.role == "HEALER", dps = p.role == "DAMAGER" or p.n % 3 == 0 } }
        end
        L.Search = function(c, _, _, _, _, _, wanted) Search(c, wanted); Later(0.3, "LFG_LIST_SEARCH_RESULTS_RECEIVED") end
        L.GetFilteredSearchResults = function() local t = {}; for n in ipairs(results) do t[n] = n end return #t, t end
        L.GetSearchResults = L.GetFilteredSearchResults
        L.GetSearchResultInfo = function(id) return results[id] and results[id].info end
        L.HasSearchResultInfo = function(id) return results[id] ~= nil end
        L.GetSearchResultPlayerInfo = function(id, i) local r = results[id]; return r and Member(r.members[i], i == 1) end
        L.GetSearchResultLeaderInfo = function(id) return L.GetSearchResultPlayerInfo(id, 1) end
        L.GetSearchResultMemberCounts = function(id)
            local r = results[id]
            if not r then return end
            local t = { TANK = 0, HEALER = 0, DAMAGER = 0, NOROLE = 0 }
            for class in pairs(CLASS) do t[class] = 0 end
            for _, p in ipairs(r.members) do t[p.role] = t[p.role] + 1; t[p.class] = t[p.class] + 1 end
            local size = math.max(L.GetActivityInfoTable(r.info.activityIDs[1]).maxNumPlayers, 5)
            t.TANK_REMAINING, t.HEALER_REMAINING, t.DAMAGER_REMAINING = math.max(0, 1 - t.TANK), math.max(0, 1 - t.HEALER), math.max(0, size - 2 - t.DAMAGER)
            return t
        end
        L.IsPlayerAuthenticatedForLFG = function() return true end
        L.HasActiveEntryInfo = function() return false end
        L.GetActiveEntryInfo = function() return nil end
        L.GetApplications = function() return {} end
        L.GetAvailableRoles = function() return true, true, true end
        if C_LFGListRoles then
            local roles = { tank = false, healer = me.role == "HEALER", dps = me.role ~= "HEALER" }
            C_LFGListRoles.GetRoles = function() return roles end
            C_LFGListRoles.GetSavedRoles = C_LFGListRoles.GetRoles
            C_LFGListRoles.SetRoles = function(r) if type(r) == "table" then roles = r; E.FireEvent("LFG_LIST_ROLE_UPDATE") end end
        end
    end

    -- Maps: the client's own art, all explored, with you standing in the middle of your zone
    local M = C_Map
    if M then
        local cache = {}
        local function Map(id) if cache[id] == nil then cache[id] = HOST.map(id) or false end return cache[id] or nil end
        local function Info(id) local m = Map(id); return m and { mapID = id, name = m.name, mapType = m.type, parentMapID = m.parent, flags = m.flags } or nil end
        M.GetMapInfo = Info
        M.GetBestMapForUnit = function(u) if Who(u) then return HOST.mapnamed(Who(u).zone) end end
        M.MapHasArt = function(id) local m = Map(id); return m ~= nil and #m.layers > 0 end
        M.GetFallbackWorldMapID = function() return 947 end
        M.GetMapArtID = function(id) local m = Map(id); return m and m.art or nil end
        M.GetMapArtBackgroundAtlas = function() return "" end
        M.GetMapArtLayers = function(id)
            local out, m = {}, Map(id)
            for i, l in ipairs(m and m.layers or {}) do out[i] = { layerWidth = l[1], layerHeight = l[2], tileWidth = l[3], tileHeight = l[4], minScale = l[5], maxScale = l[6], additionalZoomSteps = l[7] } end
            return out
        end
        M.GetMapArtLayerTextures = function(id, i) local m = Map(id); return m and m.layers[i] and m.layers[i][8] or {} end
        M.GetMapChildrenInfo = function(id, kind, deep)
            local out = {}
            local function Add(p) for _, c in ipairs(HOST.mapkids(p)) do local x = Info(c); if x and (kind == nil or x.mapType == kind) then out[#out + 1] = x end if deep then Add(c) end end end
            Add(id)
            return out
        end
        M.GetMapRectOnMap = function(id, top) local a, b, c, d = HOST.maprect(id, top); if a then return a, b, c, d end return 0, 0, 0, 0 end
        local function At(id, x, y) return HOST.mapat(id, x, y) end
        M.GetMapInfoAtPosition = function(id, x, y) local z = At(id, x, y); return z and Info(z) or Info(id) end
        M.GetMapHighlightInfoAtPosition = function(id, x, y)
            local z = At(id, x, y)
            local m = z and Map(z)
            if not m or (m.highlight or 0) == 0 then return end
            local a, b, c, d = HOST.maprect(z, id)
            if a then return m.highlight, "", 1, 1, b - a, d - c, a, c end
        end
        M.GetPlayerMapPosition = function(id, u)
            local w = Who(u)
            if not w then return end
            local at, home = CreateVector2D(0.5 + (w.n % 5) * 0.03, 0.5 + (w.n % 3) * 0.04), HOST.mapnamed(w.zone)
            if id == home then return at end
            local a, b, c, d
            if home then a, b, c, d = HOST.maprect(home, id) end
            if a then return CreateVector2D(a + (b - a) * at.x, c + (d - c) * at.y) end
        end
        M.GetWorldPosFromMapPos = function(id, at)
            local x, y = at:GetXY()
            local continent, wx, wy = HOST.mapworld(id, x, y)
            return continent or 0, CreateVector2D(wx or 0, wy or 0)
        end
        M.GetMapWorldSize = function(id) local a, b = HOST.mapsize(id); return a or 1000, b or 1000 end
        if C_GameRules then C_GameRules.GetGameRuleAsFrameStrata = function() return "UNKNOWN" end end
        if C_PvP then C_PvP.GetOutdoorPvPWaitTime = function() end end
        M.IsMapValidForNavBarDropdown = function() return true end
        M.CanSetUserWaypointOnMap = function() return true end
        if C_MapExplorationInfo then
            C_MapExplorationInfo.GetExploredMapTextures = function(id)
                local out, m = {}, Map(id)
                for i, o in ipairs(m and m.overlays or {}) do
                    out[i] = { textureWidth = o[1], textureHeight = o[2], offsetX = o[3], offsetY = o[4], isShownByMouseOver = false, isDrawOnTopLayer = false, fileDataIDs = o[5], hitRect = { top = 0, bottom = 0, left = 0, right = 0 } }
                end
                return out
            end
        end
    end
end
