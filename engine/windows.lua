-- The game's own windows, for addons that sit on them. Each opens the way the client does
-- it: the addon is announced as loaded, then its events fire, then the window shows.
local HOST, E = HOST, ENGINE
E.windows = {}
-- Windows an NPC or mailbox opens tell the client which function shows them.
local S = E.standin
S.talks = {}
function E.WindowHooks()
    function RegisterPlayerInteraction(kind, info) S.talks[kind] = info end
    function ShowUIPanel(f) if f then f:Show() end end
    function HideUIPanel(f) if f then f:Hide() end end
    function RegisterUIPanel() end
    C_XMLUtil = C_XMLUtil or {}
    C_XMLUtil.GetTemplateInfo = E.TemplateInfo
end
function E.OpenWindow(name)
    local w = E.windows[name]
    if not w then return end
    local f = _G[w.frame]
    if not f then HOST.log("error", "The game's " .. name .. " window didn't load.") return end
    if not w.announced then
        w.announced = true
        if w.setup then E.Call(w.setup, f) end
        if w.addon then E.FireEvent("ADDON_LOADED", w.addon) end
    end
    E.gameWindows[f[0]] = true
    if f:IsShown() then f:Hide() return end
    if f:GetNumPoints() == 0 then f:SetPoint("CENTER") end
    if w.open then return E.Call(w.open, f) end
    local talk = w.talk and S.talks[Enum.PlayerInteractionType[w.talk]]
    if talk and talk.showFunc then E.Call(talk.showFunc) end
    f:Show()
    if w.event then E.FireEvent(w.event) end
    if w.shown then E.Call(w.shown, f) end
end
E.windows.AuctionHouse = { frame = "AuctionHouseFrame", addon = "Blizzard_AuctionHouseUI", talk = "Auctioneer", event = "AUCTION_HOUSE_SHOW",
    shown = function(f) if f.SendBrowseQuery then f:SendBrowseQuery("", 0, 0, {}) end end }
if PROFILE.classic then      -- the window before the one retail has now
    E.windows.AuctionHouse = { frame = "AuctionFrame", addon = "Blizzard_AuctionUI", event = "AUCTION_HOUSE_SHOW", shown = function() QueryAuctionItems("", 0, 0, 0) end }
end
E.windows.Professions = { frame = "ProfessionsFrame", addon = "Blizzard_Professions", open = function() S.OpenTrade(S.MainTrade()) end }
E.windows.Character = { frame = "CharacterFrame", open = function(f) if f.UpdateTabLayout then f:UpdateTabLayout() end if ToggleCharacter and not f:IsShown() then ToggleCharacter("PaperDollFrame") end if not f:IsShown() then f:Show() end end }
E.windows.Bags = { frame = "ContainerFrameCombinedBags", addon = "Blizzard_TokenUI", open = function() OpenAllBags() end }
E.windows.Bank = { frame = "BankFrame", talk = "Banker", event = "BANKFRAME_OPENED" }
E.windows.Merchant = { frame = "MerchantFrame", talk = "Merchant", event = "MERCHANT_SHOW" }
E.windows.Trainer = { frame = "ClassTrainerFrame", addon = "Blizzard_TrainerUI", talk = "Trainer", event = "TRAINER_SHOW" }
E.windows.Gossip = { frame = "GossipFrame", talk = "Gossip", event = "GOSSIP_SHOW" }
E.windows.Quest = { frame = "QuestFrame", event = "QUEST_DETAIL" }
E.windows.Trade = { frame = "TradeFrame", event = "TRADE_SHOW" }
E.windows.Friends = { frame = "FriendsFrame", addon = "Blizzard_FriendsFrame" }
E.windows.Macros = { frame = "MacroFrame", addon = "Blizzard_MacroUI" }
if PROFILE.classic then
    E.windows.Professions = { frame = "TradeSkillFrame", addon = "Blizzard_TradeSkillUI", open = E.windows.Professions.open }
    E.windows.Bags = { frame = "ContainerFrame1", open = function() OpenAllBags() end }
end
E.windows.Mail = { frame = "MailFrame", addon = "Blizzard_MailFrame", talk = "MailInfo", event = "MAIL_SHOW", shown = function() CheckInbox() end }
E.windows.GroupFinder = { frame = "LFGParentFrame", addon = "Blizzard_GroupFinder_VanillaStyle",
    shown = function() LFGParentFrameTab2_OnClick(); LFGBrowseFrame.CategoryDropdown:SetValue(285); LFGBrowse_DoSearch() end }
E.windowFrames = {}
E.windows.WorldMap = { frame = "WorldMapFrame", addon = "Blizzard_WorldMap" }
for _, w in pairs(E.windows) do if w.addon then E.windowFrames[w.frame] = true end end      -- the rest are there from the start
