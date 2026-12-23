"""The versions of World of Warcraft side by side in one install, and how each differs for an addon:
its folder, which .toc it reads, which of Blizzard's files it runs, and its level cap."""
import csv
import os

# (folder, product, name). The folder's own .flavor.info says the product when it differs.
KNOWN = [("_forever_", "wowf", "Forever"), ("_retail_", "wow", "Retail"), ("_classic_", "wow_classic", "Classic"),
         ("_classic_era_", "wow_classic_era", "Classic Era"), ("_anniversary_", "wow_anniversary", "Anniversary"),
         ("_ptr_", "wowt", "Retail PTR"), ("_xptr_", "wowxptr", "Retail PTR 2"), ("_beta_", "wow_beta", "Beta"),
         ("_classic_ptr_", "wow_classic_ptr", "Classic PTR"), ("_classic_era_ptr_", "wow_classic_era_ptr", "Classic Era PTR"),
         ("_classic_beta_", "wow_classic_beta", "Classic Beta")]
CLASSIC = {1: ("Vanilla", 60, ("_Vanilla",)), 2: ("TBC", 70, ("_TBC", "_BCC")), 3: ("Wrath", 80, ("_Wrath", "_WOTLKC")),
           4: ("Cata", 85, ("_Cata",)), 5: ("Mists", 90, ("_Mists",))}
GAMES = {"Mainline", "Camelot", "Classic", "Vanilla", "TBC", "Wrath", "Cata", "Mists"}


class Game:
    """What a build is, from its version number: test realms change expansion, so their names don't say."""

    def __init__(self, version):
        self.version = version
        n = [int(p) if p.isdigit() else 0 for p in (version + ".0.0.0.0").split(".")[:4]]
        self.interface = n[0] * 10000 + n[1] * 100 + n[2]
        self.expansion = n[0] - 1
        if n[0] == 1 and n[1] >= 60:        # Forever: retail's client with its own files, which it calls Camelot
            self.family, self.name, self.max_level, self.expansion = "Mainline", "Camelot", 60, 0
            self.suffixes = ("_Camelot", "", "_Mainline")
        elif n[0] in CLASSIC:
            self.family = "Classic"
            self.name, self.max_level, own = CLASSIC[n[0]]
            self.suffixes = (*own, "_Classic", "")
        else:
            self.family, self.name, self.max_level = "Mainline", "Standard", 90 if n[0] >= 12 else 80
            self.suffixes = ("_Standard", "_Mainline", "")
        self.suffixes = tuple(x for s in self.suffixes for x in ((s, "-" + s[1:]) if s else (s,)))      # the client takes either
        self.types = {self.family.lower(), self.name.lower()}
        self.others = GAMES - {self.family, self.name}      # folders of Blizzard's source this client doesn't use

    def fill(self, line):
        """A .toc line's file name, for this client."""
        return line.replace("[Family]", self.family).replace("[Game]", self.name).replace("[TextLocale]", "enUS")

    def toc(self, folder, name):
        """The .toc this client reads for an addon, or None."""
        for s in self.suffixes:
            p = os.path.join(folder, name, name + s + ".toc")
            if os.path.isfile(p):
                return p
        return None


def builds(root):
    """{product: version} of what's really installed."""
    try:
        with open(os.path.join(root, ".build.info"), newline="") as f:
            rows = list(csv.reader(f, delimiter="|"))
        names = [c.split("!")[0] for c in rows[0]]
        rows = [dict(zip(names, r)) for r in rows[1:]]
        return {r["Product"]: r["Version"] for r in rows if r.get("Product") and r.get("Version")}
    except (OSError, IndexError, KeyError):
        return {}


def installed(root):
    """The versions with a folder here: [{id, label, folder, ready}]. Uninstalling leaves a version's folder
    behind with its addons; without the game's files there's nothing to draw with, so that one isn't ready."""
    have, out = builds(root), []
    for folder, product, label in KNOWN:
        if not os.path.isdir(os.path.join(root, folder)):
            continue
        try:
            with open(os.path.join(root, folder, ".flavor.info"), encoding="utf-8") as f:
                product = f.read().split("\n")[1].strip() or product
        except (OSError, IndexError):
            pass
        out.append({"id": product, "label": label, "folder": folder, "ready": product in have, "version": have.get(product, "")})
    return out
