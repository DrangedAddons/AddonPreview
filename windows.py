"""The game's own windows an addon can be shown with: which of Blizzard's addons, or files of one, make each.
engine/windows.lua opens them and fills them with made-up examples."""
import os
import re

WINDOWS = {
    "AuctionHouse": {"label": "Auction House", "addons": ["Blizzard_AuctionHouseUI"], "frames": ["AuctionHouseFrame"]},
    "Mail": {"label": "Mail", "addons": ["Blizzard_SocialUIShared", "Blizzard_MailFrame"], "frames": ["MailFrame"]},
    "GroupFinder": {"label": "Group Finder", "addons": ["Blizzard_GroupFinder_VanillaStyle"], "frames": ["LFGParentFrame", "LFGBrowseFrame", "LFGListingFrame"]},
    "WorldMap": {"label": "World Map", "addons": ["Blizzard_WorldMap"], "frames": ["WorldMapFrame"]},
}
# Where the classic clients differ: the older auction window, and the mail window in another part.
CLASSIC = {
    "AuctionHouse": {"addons": ["Blizzard_AuctionUI"], "frames": ["AuctionFrame"]},
    "Mail": {"addons": [], "files": ["Blizzard_UIPanels_Game/Classic/MailFrame.lua", "Blizzard_UIPanels_Game/Classic/MailFrame.xml"]},
}


def windows(game):
    """The windows one version of the game has. Retail's group finder is another window altogether."""
    if game.family == "Classic":
        return {k: {**w, **CLASSIC.get(k, {})} for k, w in WINDOWS.items()}
    return {k: w for k, w in WINDOWS.items() if k != "GroupFinder" or game.name == "Camelot"}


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
    return {"needs": here(dependencies(toc)), "works": here(dependencies(toc, True)),
            "windows": sorted(({"id": "@" + k, "label": w["label"], "uses": uses(w)} for k, w in windows(game).items()), key=lambda w: not w["uses"])}
