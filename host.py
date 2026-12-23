"""One running copy of an addon: Lua 5.1 with the frame engine, Blizzard's templates,
the addon itself and its saved settings (read, never written back)."""
import json
import os
import re
import time
import xml.etree.ElementTree as ET
from collections import Counter

import lupa.lua51 as lua

from assets import DATA, HERE
from textlayout import TextLayout
from windows import windows
import standin
import trades

ENGINE = os.path.join(HERE, "engine")
BLIZZ_ADDONS = ["Blizzard_ProjectConstants", "Blizzard_SharedXMLBase", "Blizzard_Colors", "Blizzard_Fonts_Shared", "Blizzard_Menu",
                "Blizzard_SharedXML", "Blizzard_SharedXMLGame", "Blizzard_FrameXMLBase", "Blizzard_FrameXMLUtil", "Blizzard_AccessibilityTemplates",
                "Blizzard_UIPanelTemplates", "Blizzard_MoneyFrame", "Blizzard_ItemButton", "Blizzard_AutoComplete", "Blizzard_GameTooltip",
                "Blizzard_GameMenuEsc", "Blizzard_StaticPopup", "Blizzard_StaticPopup_Game", "Blizzard_ColorPickerFrame"]

_xml_cache, _read_cache, _code_cache = {}, {}, {}


def to_lua(s):
    return s.encode("utf-8").decode("latin-1")


def to_py(s):
    return s.encode("latin-1", "replace").decode("utf-8", "replace") if isinstance(s, str) else s


def toc_lines(text, game):
    """(metadata, files) of a .toc, for one version of the game (flavors.Game)."""
    meta, files = {}, []
    for line in text.lstrip("\ufeff").splitlines():
        line = line.strip()
        m = re.match(r"##\s*([^:]+?)\s*:\s*(.*)$", line)
        if m:
            meta.setdefault(m.group(1).lower(), m.group(2))
            continue
        if not line or line.startswith("#"):
            continue
        ok = True
        for kind, value in re.findall(r"\[(\w+)\s+([^\]]*)\]", line):
            types = set(re.split(r"[,\s]+", value.lower().strip()))
            if kind == "AllowLoadGameType" and not types & game.types:
                ok = False
            elif kind == "ExcludeLoadGameType" and types & game.types:
                ok = False
            elif kind == "AllowLoad" and "glue" in types:
                ok = False
            elif kind == "AllowLoadTextLocale" and "enus" not in types:
                ok = False
        name = re.sub(r"\s*\[(?!Family\]|Game\]|TextLocale\]).*?\]", "", line).strip()
        name = game.fill(name)
        if ok:
            files.append(name.replace("\\", "/"))
    return meta, files


def read_toc(folder, name, game):
    p = game.toc(folder, name)
    if not p:
        return None
    with open(p, "rb") as f:
        return f.read().decode("latin-1")


def dependencies(toc, optional=False):
    """The addons a .toc's text asks for."""
    want = r"optionaldeps" if optional else r"requireddeps?|dependencies|dep"
    return [n.strip() for line in re.findall(r"(?im)^##\s*(?:%s)\s*:\s*(.*)$" % want, toc.replace("\r", "")) for n in line.split(",") if n.strip()]


def deep_lua(rt, v):
    if isinstance(v, dict):
        return rt.table_from({to_lua(k): deep_lua(rt, x) for k, x in v.items()})
    if isinstance(v, list):
        return rt.table_from([deep_lua(rt, x) for x in v])
    return to_lua(v) if isinstance(v, str) else v


def deep_py(v):
    if lua.lua_type(v) == "table":
        keys = list(v.keys())
        if keys and all(isinstance(k, int) for k in keys):
            return [deep_py(v[i]) for i in range(1, len(keys) + 1)]
        return {to_py(k): deep_py(v[k]) for k in keys}
    return to_py(v)


class Session:
    def __init__(self, assets, config, addon, look, overrides=None, extras=()):
        self.known_windows = windows(assets.game)
        self.windows = [x[1:] for x in extras if x[:1] == "@" and x[1:] in self.known_windows]       # the game's own, by the names in windows.py
        self.group = next((int(x[7:]) for x in extras if re.match(r"@group:\d+$", x)), 0)       # stand-in players around you
        self.trade = next((int(x[7:]) for x in extras if re.match(r"@trade:\d+$", x)), None)       # the profession you picked for the character
        self.extras = [x for x in extras if x[:1] != "@"]
        self.panels = set()
        self.parents = []           # every addon loaded before this one
        self.history = []           # clicks and keys so far, so another session can be brought to the same place
        self.overrides = overrides or {}        # source to run in place of what's on disk
        self.assets, self.config, self.addon, self.look = assets, config, addon, look
        self.logs = []
        self.quiet, self.E = True, None
        self.engine_errors = []
        self.started = time.time()
        self.text = TextLayout(assets, self._named_color)
        self.rt = lua.LuaRuntime(unpack_returned_tuples=True, encoding="latin-1", register_eval=False, register_builtins=False)
        self._boot()

    # -- what Lua can call ----------------------------------------------
    def _log(self, kind, msg):
        msg = to_py(msg)
        if self.quiet or self.E.muted:
            self.engine_errors.append((kind, msg))
        else:
            self.logs.append((kind, msg))

    def _named_color(self, name):
        c = self.assets.index["colors"].get(name)
        return c[2:] if c else None

    def _path(self, path):
        parts = path.replace("\\", "/").split("/")
        root = self.assets.blizz if len(parts) > 2 and (parts[2].startswith("Blizzard_") or parts[2] == "middleclass") else self.assets.flavor
        full = os.path.normpath(os.path.join(root, *parts))
        return full if full.lower().startswith(os.path.normpath(root).lower()) else None

    def _read(self, path):
        if path in self.overrides:
            return self.overrides[path]
        full = self._path(to_py(path))
        if not full or not os.path.isfile(full):
            return None
        stamp = os.path.getmtime(full)
        hit = _read_cache.get(full)
        if hit and hit[0] == stamp:
            return hit[1]
        with open(full, "rb") as f:
            raw = f.read()
        if raw[:3] == b"\xef\xbb\xbf":
            raw = raw[3:]
        text = raw.decode("latin-1")
        _read_cache[full] = (stamp, text)
        return text

    def _xml(self, path):
        raw = self._read(path)
        if raw is None:
            return None
        hit = _xml_cache.get(path)
        if not hit or hit[0] is not raw:
            try:
                # The client doesn't mind an attribute whose xsi: was never declared.
                src = raw if "xmlns:xsi" in raw else re.sub(r"\sxsi:\w+\s*=\s*(\"[^\"]*\"|'[^']*')", "", raw)
                root = ET.fromstring(src.encode("latin-1"))
            except ET.ParseError as e:
                self._log("error", "%s: %s" % (path, e))
                return None
            hit = _xml_cache[path] = (raw, root)
        return self._node(hit[1])

    def _node(self, el):
        table = self.rt.table
        kids = [self._node(c) for c in el if isinstance(c.tag, str)]
        attrs = {k.split("}")[-1]: to_lua(v) for k, v in el.attrib.items()}
        return table(el.tag.split("}")[-1], self.rt.table_from(attrs), self.rt.table_from(kids), to_lua(el.text or ""))

    def _resolve(self, base, ref):
        ref = ref.replace("\\", "/")
        full = os.path.normpath(base + "/" + ref).replace("\\", "/")
        p = self._path(full)
        if (not p or not os.path.isfile(p)) and self._path(ref) and os.path.isfile(self._path(ref) or ""):
            return ref
        return full

    def _texture(self, v):
        if isinstance(v, str):
            v = to_py(v)
        k = (v,)
        if k not in self._tex:
            key = self.assets.texture_key(v)
            self._tex[k] = to_lua(key) if key else None
        return self._tex[k]

    def _atlas(self, n):
        n = to_py(str(n))
        return self.assets.atlas(n) or self.assets.atlas(n + "-20x20") or None      # the coins only exist with a size

    def _fileid(self, v):
        key = self._texture(v) if v is not None else None
        return int(key[1:]) if key and key[0] == "f" else None

    def _layout(self, font, size, text, width, wrap, max_lines, spacing, justify, ppu):
        return self.text.layout(to_py(font), size, to_py(text), width, wrap, int(max_lines), spacing, justify, ppu)

    @staticmethod
    def _code(name, src):
        hit = _code_cache.get(name)
        return hit[1] if hit and hit[0] == src else None

    def _bit(self):
        M = 0xFFFFFFFF
        i = lambda v: int(v) & M
        s = lambda v: v - (1 << 32) if v & 0x80000000 else v

        def fold(op, start):
            def f(*a):
                r = start
                for x in a:
                    r = op(r, i(x))
                return s(r)
            return f
        return self.rt.table_from({
            "band": fold(lambda a, b: a & b, M), "bor": fold(lambda a, b: a | b, 0), "bxor": fold(lambda a, b: a ^ b, 0),
            "bnot": lambda a: s(~int(a) & M), "lshift": lambda a, n: s((i(a) << int(n)) & M) if n < 32 else 0,
            "rshift": lambda a, n: s(i(a) >> int(n)), "arshift": lambda a, n: s(i(a)) >> int(n), "mod": lambda a, b: i(a) % i(b)})

    def _colors(self):
        out = []
        for name, argb in self.assets.index["colors"].items():
            a, r, g, b = (int(argb[k:k + 2], 16) / 255 for k in (0, 2, 4, 6))
            out.append(self.rt.table_from({"baseTag": name, "color": self.rt.table_from({"r": r, "g": g, "b": b, "a": a})}))
        return self.rt.table_from(out)

    def _item(self, i):
        it = self.assets.item(int(i))
        return (to_lua(it[0]) if it[0] else None,) + it[1:] if it else (None,) * 7

    def _world(self):
        """What engine/standin.lua asks: items to list, prices, maps and what groups form for."""
        ix, known = self.assets.index, standin.known_globals(self.assets.blizz, self.assets.cache, self.assets.game)
        if not hasattr(self.assets, "items_for_sale"):
            self.assets.items_for_sale = standin.Items(self.assets)
        items, maps = self.assets.items_for_sale, ix["maps"]

        def lua_of(v):
            if isinstance(v, dict):
                return self.rt.table_from({to_lua(k) if isinstance(k, str) else k: lua_of(x) for k, x in v.items()})
            if isinstance(v, (list, tuple)):
                return self.rt.table_from([lua_of(x) for x in v])
            return to_lua(v) if isinstance(v, str) else v

        def find(f):
            classes = [(c[1], c[2], c[3]) for c in f["classes"].values()] if f["classes"] else ()
            return lua_of(items.find(to_py(f["text"] or ""), classes, f["low"] or 0, f["high"] or 0, set(f["qualities"].values()) if f["qualities"] else (), f["limit"] or 100))

        def activities():
            acts = ix["activities"]
            used = {a["category"] for a in acts.values()}
            return lua_of({"activities": acts, "list": sorted(acts), "categories": {k: v[0] for k, v in ix["categories"].items()},
                           "order": sorted((c for c in ix["categories"] if c in used and c != 428), key=lambda c: -ix["categories"][c][1]),
                           "groups": {k: {"name": v[0], "order": v[1]} for k, v in ix["activity_groups"].items()}})

        def trades_now():
            if not hasattr(self.assets, "trades"):
                self.assets.trades = trades.load(self.assets)
            return self.assets.trades

        def trade(line):
            t = trades_now()
            if line not in t["lines"]:
                return None
            name, icon, opener = t["lines"][line]
            mine = [r for r in t["recipes"].values() if r["line"] == line]
            # Retail splits a profession by expansion: the newest one the tables list properly. Elsewhere there is one.
            many = Counter(r["child"] for r in mine)
            child = max((c for c, n in many.items() if n >= 20), default=max(many, default=0))
            mine = sorted((r for r in mine if r["child"] == child), key=lambda r: (r["low"], r["spell"]))
            order = lambda c: t["categories"][c][3]
            cats = sorted({r["category"] for r in mine if r["category"]} | {t["categories"][r["category"]][1] for r in mine if r["category"]} - {0}, key=lambda c: order(c) if c in t["categories"] else 0)
            return lua_of({"name": name, "icon": icon, "opener": opener, "child": child, "recipes": mine, "categories": cats})

        def recipe(spell):
            return lua_of(trades_now()["recipes"].get(spell))

        def category(i):
            c = trades_now()["categories"].get(i)
            return lua_of({"name": c[0], "parent": c[1], "order": c[3]}) if c else None

        def spell(i):
            s = trades_now()["spells"].get(i)
            return (to_lua(s[0]), s[1]) if s else None

        def rect(m, top):
            if m == top:
                return 0, 1, 0, 1
            a, b = maps.get(m, {}).get("box"), maps.get(top, {}).get("box")
            if not a or not b or a[4] != b[4] or b[3] == b[1] or b[2] == b[0]:
                return None
            return (b[3] - a[3]) / (b[3] - b[1]), (b[3] - a[1]) / (b[3] - b[1]), (b[2] - a[2]) / (b[2] - b[0]), (b[2] - a[0]) / (b[2] - b[0])

        def at(top, x, y):
            hits = [(r[1] - r[0], m) for m in maps if maps[m]["parent"] == top for r in [rect(m, top)] if r and r[0] <= x <= r[1] and r[2] <= y <= r[3]]
            return min(hits)[1] if hits else None

        def world(m, x, y):
            b = maps.get(m, {}).get("box")
            return (b[4], b[2] - y * (b[2] - b[0]), b[3] - x * (b[3] - b[1])) if b else None
        size = lambda m: (maps[m]["box"][3] - maps[m]["box"][1], maps[m]["box"][2] - maps[m]["box"][0]) if maps.get(m, {}).get("box") else None
        return {"known": lambda n: known["functions"].get(n), "definer": lambda kind, n: known[kind].get(n), "names": lambda kind: lua_of(known[kind]), "mapworld": world, "trade": trade, "recipe": recipe, "tradecategory": category, "spell": spell, "price": items.price, "finditems": find, "activities": activities,
                "itemclass": lambda c: to_lua(ix["classes"][c]) if c in ix["classes"] else None,
                "itemsubclass": lambda c, s: to_lua(ix["subclasses"][c, s]) if (c, s) in ix["subclasses"] else None,
                "map": lambda i: lua_of({k: v for k, v in maps[i].items() if k != "box"}) if i in maps else None, "mapsize": size,
                "mapnamed": lambda n: next((i for i, m in maps.items() if m["name"] == to_py(n)), None),
                "mapkids": lambda p: lua_of(sorted(i for i, m in maps.items() if m["parent"] == p)), "maprect": rect, "mapat": at}

    # -- start-up ---------------------------------------------------------
    def _boot(self):
        rt, g = self.rt, self.rt.globals()
        self._tex = {}
        g.HOST = rt.table_from({
            "log": self._log, "read": self._read, "xml": self._xml, "resolve": self._resolve, "texture": self._texture, "fileid": self._fileid, "hasfile": lambda f: bool(self._texture(f) or self.assets.font_bytes(to_py(f))) if f else False,
            "atlas": self._atlas, "text": self._layout,
            "width": lambda f, z, t, ppu: self.text.width(to_py(f), z, to_py(t), ppu), "fontok": lambda p: self.assets.font_bytes(to_py(p)) is not None if p not in self.text.fonts else True,
            "code": self._code, "keep": lambda n, src, code: _code_cache.__setitem__(n, (src, code)),
            "quote": lambda v: json.dumps(to_py(v)), "bit": self._bit, "colors": self._colors, "item": self._item, **self._world()})
        g.PROFILE = self._profile()
        # Addon code gets no way to files, processes or Python.
        rt.execute("collectgarbage('stop')")       # nothing much to free while starting
        rt.execute("""
            local keep = { date = os.date, time = os.time, difftime = os.difftime, clock = os.clock }
            os = keep
            io, package, require, module, dofile, loadfile, python, collectgarbage_ = nil
        """)
        for name in ("widgets", "xml", "scene", "edit", "env", "standin", "trades", "panels", "windows"):
            with open(os.path.join(ENGINE, name + ".lua"), "rb") as f:
                self._run(f.read().decode("latin-1"), "@engine/" + name)
        E = self.E = g.ENGINE
        host_api = g.HOST
        rt.execute("HOST, ENGINE, PROFILE = nil")
        scale = self.config["ui_scale"]
        w, h = self.config["screen"]
        E.screenH, E.screenW = 768, 768 * w / h
        E.pixels = h / 768      # screen pixels per virtual unit
        docs = os.path.join(self.assets.blizz, "Interface", "AddOns", "Blizzard_APIDocumentationGenerated")
        E.Seal(E.LoadDocs(rt.table_from(["Interface/AddOns/Blizzard_APIDocumentationGenerated/" + f for f in sorted(os.listdir(docs)) if f.endswith(".lua")])))
        for k, v in self.assets.index["strings"].items():
            g[to_lua(k)] = to_lua(v)
        self._run("""
            local E, scale = ...
            local w, ws = E.New("WorldFrame", "WorldFrame")
            ws.isFrame, ws.children, ws.regions, ws.root, ws.level = true, {}, {}, true, 0
            local u, us = E.New("Frame", "UIParent")
            us.isFrame, us.children, us.regions, us.root, us.level, us.scale = true, {}, {}, true, 0, scale
            E.root = us
            UISpecialFrames, UIPanelWindows, StaticPopupDialogs = {}, {}, {}
            do      -- like the client: commands can be looked up by key, pairs() is for the engine only
                SlashCmdList = {}
            end
            E.GameState()
            E.lazy = {}
        """, "@engine/start", E, scale)
        for a in BLIZZ_ADDONS:
            self._load_toc("Interface/AddOns/" + a, a)
        self._run("""
            local E, HOST = ...
            E.lazyDone, E.lazy = E.lazy, nil
            E.EndBlizzard()
            E.GameState()                       -- again: Blizzard's files replaced some of it
            local real = { GameTooltip = 1, ItemRefTooltip = 1, ShoppingTooltip1 = 1, ShoppingTooltip2 = 1, ColorPickerFrame = 1,
                StaticPopup1 = 1, StaticPopup2 = 1, StaticPopup3 = 1, StaticPopup4 = 1, GameTooltipDefaultContainer = 1 }
            for n in pairs(real) do if n ~= "GameTooltipDefaultContainer" then E.Summon(n) end end
            Minimap = CreateFrame("Minimap", "Minimap", UIParent)
            Minimap:SetSize(200, 200); Minimap:SetPoint("TOPRIGHT", -20, -20)
            for _, n in ipairs({ "WorldMapFrame", "PlayerFrame", "TargetFrame", "CharacterFrame", "PaperDollFrame", "MerchantFrame", "LootFrame", "SettingsPanel",
                "GameMenuFrame", "MailFrame", "TradeFrame", "FriendsFrame", "SpellBookFrame", "QuestFrame", "GossipFrame", "ObjectiveTrackerFrame",
                "PVEFrame", "LFGListFrame", "MinimapCluster", "BuffFrame", "AddonCompartmentFrame" }) do
                if rawget(_G, n) == nil then local f = CreateFrame("Frame", n, UIParent); f:Hide(); f[0].placeholder = true end
            end
            for i = 1, 3 do E.Summon("DropDownList" .. i) end
        """, "@engine/ready", E, host_api)
        E.KnownGlobals()
        E.WindowHooks()
        E.Standins()
        if self.windows:
            E.BeginBlizzard()
            E.inWindows = True
            done = {a.lower() for a in BLIZZ_ADDONS}
            for w in self.windows:
                done.update(a.lower() for a in self.known_windows[w].get("without", ()))
                self._load_panels(self.known_windows[w].get("panels", ()))
                for a in self.known_windows[w]["addons"]:
                    self._load_blizz(a, done)
            E.inWindows = False      # loaded, and in use
            E.EndBlizzard()
            E.WindowHooks()
            E.Standins()
        self.window_errors = [m for k, m in self.engine_errors if k == "error"] if self.windows else []
        self.quiet = False
        self._load_addon()
        E.LuaCollect()
        self.rt.eval("function(f) f() end")(E.Restart)

    def _run(self, src, name, *args):
        fn = self.rt.eval("function(s, n) return loadstring(s, n) end")(src, name)
        if isinstance(fn, tuple):
            raise RuntimeError(to_py(fn[1]))
        return fn(*args)

    def _load_toc(self, base, addon, ns=None):
        for toc in (base + "/" + addon + s + ".toc" for s in self.assets.game.suffixes):
            raw = self._read(toc)
            if raw is not None:
                break
        else:
            self._log("missing", "addon " + addon)
            return None
        meta, files = toc_lines(raw, self.assets.game)
        ns = ns or self.rt.table()
        for f in files:
            path = os.path.normpath(base + "/" + f).replace("\\", "/")
            (self.E.LoadXML if f.lower().endswith(".xml") else self.E.LoadLua)(path, addon, ns)
        return meta

    def _load_blizz(self, name, done):
        """One of Blizzard's own addons, after the ones it needs."""
        if name.lower() in done:
            return
        done.add(name.lower())
        base = "Interface/AddOns/" + name
        raw = next(filter(None, (self._read(base + "/" + name + s + ".toc") for s in self.assets.game.suffixes)), None)
        if raw is None:
            return
        for d in dependencies(raw):
            self._load_blizz(d, done)
        self._load_toc(base, name)
        self.E.blizzLoaded[name] = True

    def _load_panels(self, names):
        """The files of Blizzard_UIPanels_Game that make some of its windows. The whole of it is most of the game's interface."""
        base = "Interface/AddOns/Blizzard_UIPanels_Game"
        raw = next(filter(None, (self._read(base + "/Blizzard_UIPanels_Game" + s + ".toc") for s in self.assets.game.suffixes)), "")
        for f in toc_lines(raw, self.assets.game)[1]:
            if f not in self.panels and any(re.fullmatch(re.escape(n) + r"\w*\.(lua|xml)", f.split("/")[-1]) for n in names):
                self.panels.add(f)
                (self.E.LoadXML if f.endswith(".xml") else self.E.LoadLua)(base + "/" + f, "Blizzard_UIPanels_Game", self.rt.table())

    def _load_parents(self):
        """What the addon builds on, each with its own saved settings: the .toc's required ones and the user's picks."""
        folder, g = os.path.join(self.assets.flavor, "Interface", "AddOns"), self.rt.globals()
        done = {self.addon.lower()}

        def load(name):
            if name.lower() in done or name.startswith("Blizzard_"):
                return
            done.add(name.lower())
            toc = read_toc(folder, name, self.assets.game)
            if toc is None:
                self._log("missing", "addon " + name)
                return
            for d in dependencies(toc):
                load(d)
            meta = toc_lines(toc, self.assets.game)[0]
            self.E.P["addons"][len(self.E.P["addons"]) + 1] = self.rt.table_from({
                "name": name, "title": meta.get("title", name), "notes": meta.get("notes", ""), "loaded": True, "meta": self.rt.table_from(meta)})
            saved = self.rt.table()
            self._saved((), saved, name)
            self._load_toc("Interface/AddOns/" + name, name)
            for k in list(saved.keys()):
                g[k] = saved[k]
            self.parents.append(name)
            self.E.FireEvent("ADDON_LOADED", name)
        for d in dependencies(read_toc(folder, self.addon, self.assets.game) or "") + self.extras:
            load(d)

    def _profile(self):
        rt, cfg = self.rt, self.config
        T = rt.table_from
        game = self.assets.game
        self.meta = toc_lines(read_toc(os.path.join(self.assets.flavor, "Interface", "AddOns"), self.addon, game) or "", game)[0]
        ver = game.version.rsplit(".", 1)
        me = T({"name": self.addon, "title": self.meta.get("title", self.addon), "notes": self.meta.get("notes", ""), "loaded": True, "meta": T(self.meta)})
        return T({"player": T({k: to_lua(v) if isinstance(v, str) else v for k, v in cfg["player"].items()}), "screen": T(cfg["screen"]),
                  "version": ver[0], "build": ver[1], "interface": game.interface, "expansion": game.expansion, "classic": game.family == "Classic", "maxLevel": game.max_level, "cvars": T({"uiScale": str(cfg["ui_scale"]), "useUiScale": "1", "miniWorldMap": "1"}),
                  "items": T({}), "equipped": T({}), "bags": T({}), "bank": T({}), "spells": T({}), "group": min(self.group, 40), "windows": T({w: True for w in self.windows}), "trade": self.trade, "addons": T([me]), "load": T([])})

    def _saved(self, names, env, addon=None):
        """Runs the addon's SavedVariables file into `env`."""
        base = os.path.join(self.assets.flavor, "WTF", "Account", self.config["account"], "SavedVariables", (addon or self.addon) + ".lua")
        if not os.path.isfile(base):
            return
        with open(base, "rb") as f:
            src = f.read().decode("latin-1")
        # Items the client files keep locked: their names are in the links the addon saved.
        items, quality = self.E.P["items"], {"9d9d9d": 0, "ffffff": 1, "1eff00": 2, "0070dd": 3, "a335ee": 4, "ff8000": 5}
        for iq, col, item, name in re.findall(r"\|c(?:nIQ(\d):|[fF]{2}([0-9a-fA-F]{6}))\|Hitem:(\d+)[^|]*\|h\[([^\]|]+)", src):
            if items[int(item)] is None:
                items[int(item)] = self.rt.table_from({"name": name, "quality": int(iq) if iq else quality.get(col.lower(), 1)})
        self.rt.eval("function(s, env) local f = loadstring(s, '=SavedVariables'); if f then setfenv(f, env); pcall(f) end end")(src, env)

    def _load_addon(self):
        g, E = self.rt.globals(), self.E
        names = [n.strip() for n in (self.meta.get("savedvariables", "") + "," + self.meta.get("savedvariablespercharacter", "")).split(",") if n.strip()]
        saved = self.rt.table()
        self._saved(names, saved)
        with open(os.path.join(HERE, "profiles", "_looks.lua"), "rb") as f:
            if "EllesmereUI" not in self.extras:
                self._run(f.read().decode("latin-1"), "@profiles/_looks", self.look, E)
        profile = next((p for p in (os.path.join(d, "profiles", self.addon + ".lua") for d in (DATA, HERE)) if os.path.isfile(p)), "")
        if os.path.isfile(profile):
            with open(profile, "rb") as f:
                src = f.read().decode("latin-1")
            self.rt.eval("""function(fn, E, P, saved, look, load)
                local f, err = loadstring(fn, "@profile")
                if not f then E.Error(err) else E.Call(f, P, saved, look, load, E) end
            end""")(src, E, E.P, saved, self.look, lambda n: self._load_toc("Interface/AddOns/" + n, n) is not None)
        E.standin.Outfit()
        E.Panels()
        E.tracing, E.ownPrefix = True, self.addon + "/"
        self._load_parents()
        E.others = bool(self.parents or self.windows)
        theirs = {k for k in g.SlashCmdList.keys()}
        self._load_toc("Interface/AddOns/" + self.addon, self.addon)
        self.theirs = theirs
        for n in names:
            if saved[n] is not None:
                g[n] = saved[n]
        E.FireEvent("ADDON_LOADED", self.addon)
        E.loggedIn = True
        for ev in ("VARIABLES_LOADED", "SPELLS_CHANGED", "PLAYER_LOGIN"):
            E.FireEvent(ev)
        E.FireEvent("PLAYER_ENTERING_WORLD", True, False)

    # -- running ----------------------------------------------------------
    def commands(self):
        """Buttons for the toolbar: what the .toc says opens the addon, then its slash commands."""
        out, seen = [], set()

        def add(label, cmd):
            if cmd and cmd.lower() not in seen:
                seen.add(cmd.lower())
                out.append([label, cmd])
        for part in self.meta.get("x-drangedhub-actions", "").split(";"):
            if "=" in part:
                label, cmd = part.split("=", 1)
                add(to_py(label.strip()), to_py(re.sub(r"\s*\[.*\]", "", cmd).strip()))
        add("Settings", to_py(self.meta.get("x-drangedhub-open", "")))
        slashes = self.rt.eval("""function() local t = {}
            for k in pairs(SlashCmdList) do local s = rawget(_G, "SLASH_" .. k .. "1"); if s then t[#t + 1] = s end end
            table.sort(t); return table.concat(t, "\\n") end""")()
        listed = [s for s in slashes.split("\n") if s]
        g = self.rt.globals()
        parent = {g["SLASH_" + k + "1"] for k in self.theirs}
        if not out:
            for s in [s for s in listed if s not in parent][:4]:
                add(s, s)
        for s in [s for s in listed if s in parent][:3]:
            add(s, s)
        return [[self.known_windows[w]["label"], "/window " + w] for w in self.windows] + out, listed

    def tick(self, dt, events=()):
        E = self.E
        for ev in events:
            k = ev[0]
            try:
                if k in "duw":
                    self.history.append(["at", *E.MouseSpot(k == "w")])
                if k != "m":
                    self.history.append(list(ev) + ([E.ctrl, E.shift, E.alt] if k in "duw" else []))
                if k == "m":
                    E.shift, E.ctrl, E.alt = ev[3], ev[4], ev[5]
                    E.MouseMove(ev[1], ev[2])
                elif k == "d":
                    E.MouseDown(ev[1])
                elif k == "u":
                    E.MouseUp(ev[1])
                elif k == "w":
                    E.Wheel(ev[1])
                elif k == "c":
                    E.Char(to_lua(ev[1]))
                elif k == "k":
                    E.Key(ev[1], ev[2], ev[3])
                elif k == "slash":
                    E.Slash(to_lua(ev[1]))
            except lua.LuaError as e:
                self._log("error", str(e))
        return E.Tick(dt)

    def replay(self, history):
        """Repeats another session's clicks and keys. A spot that isn't there any more is skipped, with its click."""
        there = True
        for ev in history:
            if ev[0] == "at":
                there = self.E.MoveToSpot(*ev[1:])
            elif ev[0] in "duw":
                self.E.ctrl, self.E.shift, self.E.alt = ev[2:]
                if there:
                    self.tick(0.05, [ev[:2]])
            else:
                self.tick(0.05, [ev])
        self.E.ctrl = self.E.shift = self.E.alt = False
        self.settle()

    def settle(self):
        for _ in range(6):
            self.tick(0.1)

    def problems(self):
        return [m for k, m in self.logs if k == "error"]

    def set_edits(self, doc):
        self.E.SetEdits(deep_lua(self.rt, doc))

    def edits(self):
        self.E.TidyEdits()
        out = deep_py(self.E.edits)
        return out if isinstance(out, list) else []

    def take_logs(self):
        out, self.logs = self.logs, []
        return out
