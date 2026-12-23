"""The game's own windows an addon can be shown with: which of Blizzard's addons, or panels of the one that
holds most of them, make each. engine/windows.lua opens them and fills them with made-up examples."""
import os
import re

# "addons" are Blizzard's, loaded whole. "panels" are files of Blizzard_UIPanels_Game, by how their names begin.
# "without" are ones it names as needed that would only bring the action bars and the like along.
# "frames" are the names an addon's code mentions when it uses the window.
SHEET = ["CharacterFrame", "PaperDollFrame", "ReputationFrame", "SkillsFrame"]      # always loaded in the game, and others lean on it
WINDOWS = {
    "Professions": {"label": "Professions", "addons": ["Blizzard_Professions"], "panels": SHEET, "frames": ["ProfessionsFrame", "ProfessionsBookFrame", "TradeSkillFrame", "CraftFrame"]},
    "Character": {"label": "Character", "addons": [], "panels": SHEET, "frames": ["CharacterFrame", "PaperDollFrame", "PaperDollItemsFrame", "ReputationFrame"]},
    "Bags": {"label": "Bags", "addons": ["Blizzard_TokenUI"], "panels": SHEET + ["ContainerFrame"], "frames": ["ContainerFrameCombinedBags", "ContainerFrame1", "ContainerFrameContainer"]},
    "Bank": {"label": "Bank", "addons": [], "panels": ["BankFrame"], "frames": ["BankFrame"]},
    "Merchant": {"label": "Merchant", "addons": [], "panels": ["MerchantFrame"], "frames": ["MerchantFrame"]},
    "Trainer": {"label": "Trainer", "addons": ["Blizzard_TrainerUI"], "frames": ["ClassTrainerFrame"]},
    "Gossip": {"label": "Talking to an NPC", "addons": [], "panels": ["CustomGossipFrame", "GossipFrame"], "frames": ["GossipFrame"]},
    "Quest": {"label": "Quest giver", "addons": [], "panels": ["QuestInfo", "QuestFrame"], "frames": ["QuestFrame"]},
    "Trade": {"label": "Trade", "addons": [], "panels": ["TradeFrame"], "frames": ["TradeFrame"]},
    "AuctionHouse": {"label": "Auction House", "addons": ["Blizzard_AuctionHouseUI"], "frames": ["AuctionHouseFrame"]},
    "Mail": {"label": "Mail", "addons": ["Blizzard_SocialUIShared", "Blizzard_MailFrame"], "frames": ["MailFrame"]},
    "Friends": {"label": "Friends", "addons": ["Blizzard_FriendsFrame"], "frames": ["FriendsFrame"]},
    "Macros": {"label": "Macros", "addons": ["Blizzard_MacroUI"], "frames": ["MacroFrame"]},
    "GroupFinder": {"label": "Group Finder", "addons": ["Blizzard_GroupFinder_VanillaStyle"], "frames": ["LFGParentFrame", "LFGBrowseFrame", "LFGListingFrame"]},
    "WorldMap": {"label": "World Map", "addons": ["Blizzard_WorldMap"], "frames": ["WorldMapFrame"]},
}
# Where the classic clients differ: the older auction window, and the mail window in another part.
CLASSIC = {
    "AuctionHouse": {"addons": ["Blizzard_AuctionUI"], "frames": ["AuctionFrame"]},
    "Mail": {"addons": [], "panels": ["MailFrame"]},
    "Professions": {"addons": ["Blizzard_TradeSkillUI", "Blizzard_CraftUI"], "panels": []},
    "Character": {"addons": ["Blizzard_CharacterFrame"], "without": ["Blizzard_ActionBar", "Blizzard_UIParent", "Blizzard_UIParentPanelManager", "Blizzard_FrameXML"], "panels": ["SkillFrame", "ReputationFrame"]},
    "Bags": {"addons": [], "panels": ["ContainerFrame"]},
    "Friends": {"addons": [], "panels": ["FriendsFrame"]},
}
# Professions a character can be given, by the client's number for the skill.
TRADES = {164: "Blacksmithing", 165: "Leatherworking", 197: "Tailoring", 171: "Alchemy", 333: "Enchanting", 202: "Engineering", 186: "Mining", 182: "Herbalism", 393: "Skinning", 755: "Jewelcrafting", 773: "Inscription"}


def windows(game):
    """The windows one version of the game has. Retail's group finder is another window altogether."""
    if game.family == "Classic":
        return {k: {**w, **CLASSIC.get(k, {})} for k, w in WINDOWS.items()}
    return {k: w for k, w in WINDOWS.items() if k != "GroupFinder" or game.name == "Camelot"}


def professions(game):
    return {i: n for i, n in TRADES.items() if i < 755 or (i == 755 and game.expansion > 0) or game.expansion > 1}


def choices(folder, addon, game):
    """What the Show with menu offers for an addon: the addons its .toc names, and the game's windows,
    the ones its code mentions first."""
    from host import dependencies, read_toc
    toc = read_toc(folder, addon, game) or ""
    here = lambda names: [n for n in dict.fromkeys(names) if os.path.isdir(os.path.join(folder, n))]
    code = ""
    for root, dirs, files in os.walk(os.path.join(folder, addon)):
        dirs[:] = [d for d in dirs if d.lower() not in ("libs", ".git", "tools", "data")]
        for f in files:
            p = os.path.join(root, f)
            if f.endswith((".lua", ".xml")) and os.path.getsize(p) < 2e6:
                with open(p, encoding="utf-8", errors="replace") as h:
                    code += h.read()
    uses = lambda w: any(re.search(r"\b%s\b" % f, code) for f in w["frames"])
    return {"needs": here(dependencies(toc)), "works": here(dependencies(toc, True)), "professions": [["@trade:%d" % i, n] for i, n in professions(game).items()],
            "windows": sorted(({"id": "@" + k, "label": w["label"], "uses": uses(w)} for k, w in windows(game).items()), key=lambda w: not w["uses"])}
