"""Stand-in content: real items out of the game files, chosen the way a server would answer.
engine/standin.lua turns these into auctions, mail, groups and players."""
import os
import pickle
import random
import re
from concurrent.futures import ThreadPoolExecutor

# Items in the files that no player ever sees.
JUNK = re.compile(r"\b(test|deprecated|depricated|old|npc|unused|monster|ph|qa|dnd|nyi|temp|template|placeholder|copy|reuse|dep|gm|zz\w*|xx\w*|debug|dummy|martin\w*|epic|rare|warlord\d*)\b|[\[\]()_#%]|\d{2}|^\W", re.I)
JUNK_CASE = re.compile(r"[A-Z]{4}|^[a-z]|TEST|PH|OLD|QA")
# What people really sell, so the first page looks like a real one.
STAPLES = [14047, 13468, 12360, 8838, 12359, 14344, 4306, 13463, 13464, 13465, 13466, 13467, 16204, 14343, 16203, 12361, 12364, 12800, 7078, 7080, 12803,
           12808, 4338, 8170, 15417, 2589, 2592, 2770, 2771, 2772, 3858, 10620, 13444, 13446, 13452, 13510, 13512, 9206, 3928, 6149, 4625, 8831, 8836,
           8839, 8845, 3577, 6037, 7076, 7082, 4234, 4304, 2318, 2319, 3823, 3825, 20520, 12662]


class Items:
    def __init__(self, assets):
        self.a = assets
        self.prices = {}
        ix = assets.index
        self.good = []
        for i, (name, q, inv, level) in ix["sparse"].items():
            it = ix["items"].get(i)
            if (it and it[2] and name and q in (1, 2, 3, 4) and level <= assets.game.max_level and len(name) < 34 and it[0] in (0, 1, 2, 4, 5, 6, 7, 9)
                    and not JUNK.search(name) and not JUNK_CASE.search(name) and (it[0] not in (2, 4) or q > 1)):
                self.good.append((i, name.lower(), q, inv, level, it[0], it[1]))
        self.good.sort()
        self.ok = {g[0] for g in self.good}

    def find(self, text="", classes=(), low=0, high=0, qualities=(), limit=100):
        """Item IDs matching a browse: classes is [(class, subclass or None, slot or None)]. Same question, same answer."""
        text = text.lower().strip().strip('"')
        out = [g[0] for g in self.good if (not text or text in g[1]) and (not low or g[4] >= low) and (not high or g[4] <= high)
               and (not qualities or g[2] in qualities)
               and (not classes or any(g[5] == c and (s is None or g[6] == s) and (v is None or g[3] == v or (v == 5 and g[3] == 20)) for c, s, v in classes))]
        if len(out) > limit:
            staples = [i for i in STAPLES if i in set(out)][:limit // 2]
            rest = [i for i in out if i not in staples]
            out = staples + random.Random(len(out)).sample(rest, limit - len(staples))
        return out

    def price(self, i):
        """Copper for one: a guess from quality and level, steady for an item."""
        name, q, inv, level, cls, sub, icon = self.a.item(i)
        rnd = random.Random(i)
        lv = max(level or 0, {2: 18, 3: 30, 4: 55}.get(q, 1))      # some have no level of their own
        if cls in (2, 4):
            base = {0: 1, 1: 3, 2: 14, 3: 90, 4: 900}.get(q, 5000) * lv ** 1.7
        else:
            base = {0: 20, 1: 700, 2: 9000, 3: 60000, 4: 400000}.get(q, 100000) * (1 + lv / 30)
        return max(5, int(base * rnd.uniform(.5, 2.2)))


def known_globals(blizz, cache, game):
    """What Blizzard's own source says the client has: {"functions": {name: how}, "template": {name: file}, "table": {name: file},
    "frame": {name: its type and mixins}, "function": {name: file}}.
    "const" and "tooltip" are the client's LE_ constants and tooltip functions that Blizzard's files use.
    "client" ones are called but never written there (part of the game program); "ui" ones are in the source."""
    path = os.path.join(cache, "globals.pkl")
    stamp = (os.path.getmtime(os.path.join(cache, "index.pkl")), 2)
    if os.path.isfile(path):
        with open(path, "rb") as f:
            saved = pickle.load(f)
        if saved[0] == stamp:
            return saved[1]
    quoted = re.compile(r'--\[(=*)\[.*?\]\1\]|--[^\n]*|"(?:\\.|[^"\\\n])*"|\'(?:\\.|[^\'\\\n])*\'', re.S)
    called, made, taken, template, table, frames, spaces, where, mixes = set(), set(), set(), {}, {}, {}, {}, {}, {}
    consts, tips = set(), set()
    rank = lambda p: 0 if "/%s/" % game.name in p else 1 if "/%s/" % game.family in p else 2

    def note(into, name, path):
        if name not in into or rank(path) < rank(into[name]):
            into[name] = path
    def parts(tag):
        """A tag's own mixins, and the templates it inherits."""
        return tuple(re.findall(r"\w+", " ".join(re.findall(r'\b%s="([^"]+)"' % w, tag))) for w in ("(?:secureM|m)ixin", "inherits"))

    def functions_of(p, seen=()):
        out = []
        for t in p[1]:
            if t in mixes and t not in seen:
                out += functions_of(mixes[t], (*seen, t))
        return out + p[0]

    def read(p):
        with open(p, encoding="utf-8", errors="replace") as h:
            return h.read()
    tree = []
    for d, dirs, files in os.walk(blizz):
        dirs[:] = [x for x in dirs if "APIDocumentation" not in x and x not in game.others]
        tree.append((d, files))
    # Windows scans each new file the first time it's opened, so they're read many at a time.
    paths = [os.path.join(d, f) for d, files in tree for f in files if f.endswith((".lua", ".xml"))]
    with ThreadPoolExecutor(16) as pool:
        texts = dict(zip(paths, pool.map(read, paths)))
    for d, files in tree:
        for f in files:
            if not f.endswith((".lua", ".xml")):
                continue
            s = texts[os.path.join(d, f)]
            path_in = os.path.relpath(os.path.join(d, f), blizz).replace("\\", "/")
            if f.endswith(".xml"):
                taken.update(re.findall(r'name="(\w+)"', s))
                for tag in re.findall(r"<\w+\s[^>]*>", s):
                    if 'virtual="true"' in tag and (m := re.search(r'\bname="(\w+)"', tag)):
                        note(template, m[1], path_in)
                        mixes.setdefault(m[1], parts(tag))
                    elif m := re.match(r'<(\w*(?:Frame|Button|Tooltip))\b[^>]*?\bname="([A-Z]\w+)"', tag):
                        frames.setdefault(m[2], (m[1], parts(tag)))
                s = " ".join(re.findall(r"<On\w+[^>]*>(.*?)</On", s, re.S))
            s = quoted.sub('""', s)
            consts.update(re.findall(r"\bLE_[A-Z0-9_]+\b", s))
            tips.update(re.findall(r"\bGameTooltip:(Set\w+)\s*\(", s))
            for n in re.findall(r"(?m)^([A-Z]\w+)[ \t]*=[ \t]*(?:\{|Create)", s):
                note(table, n, path_in)
            for c, n in re.findall(r"\b(C_\w+)\.(\w+)\s*\(", s):
                spaces.setdefault(c, set()).add(n)
            made.update(re.findall(r"(?<!local )\bfunction\s+(\w+)\s*\(", s))
            for n in re.findall(r"(?m)^function\s+(\w+)\s*\(", s):
                note(where, n, path_in)
            taken.update(re.findall(r"\blocal\s+function\s+(\w+)", s))
            taken.update(re.findall(r"(?<![\w.:])([A-Z]\w*)\s*=(?!=)", s))
            for a in re.findall(r"\blocal\s+([\w\s,]+?)(?:=|\n|;)", s) + re.findall(r"\bfunction\b[^(\n]*\(([^)]*)\)", s) + re.findall(r"\bfor\s+([\w\s,]+?)\s+in\b", s):
                taken.update(re.findall(r"\w+", a))
            called.update(re.findall(r"(?<![\w.:])([A-Z]\w*)\s*\(", s))
    out = {n: "client" for n in called - made - taken if "_" not in n}
    out.update({n: "ui" for n in made})
    out = {"functions": out, "template": template, "table": table, "frame": {n: "%s %s" % (k, " ".join(functions_of(p))) for n, (k, p) in frames.items()}, "function": where, "const": sorted(consts - taken), "tooltip": sorted(tips), "space": {c: " ".join(sorted(v)) for c, v in spaces.items()}}
    with open(path, "wb") as f:
        pickle.dump((stamp, out), f)
    return out
