"""Drives addons through the real input path, without a browser. Reads game files only.
    python tests/run.py            everything, in parallel
    python tests/run.py input      one part: input, reload, edit, lua, save:<addon>, look:<name>, open:<addon>, with:<addon>+<what it's shown with>, trade, window:<addon>[+@<window>]
(save: takes a + part too, and save:, open: and with: take another version in front, such as open:wow_anniversary/Attune)"""
import json
import os
import subprocess
import sys

HERE = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
sys.path.insert(0, HERE)
LOOKS = ["default", "eui", "forever", "blizzard", "classic", "none"]
SAVES = ["GearList", "LootLedger", "CraftRoute", "CrateCost", "OST", "Launchpad", "DailyReals", "GearList+@Mail"]
ADDONS = ["LootLedger", "CraftRoute", "CrateCost", "OST", "QuestGold", "Launchpad", "DrangedHub"]
WITH = ["DailyReals", "AttuneTier05", "CrateCost+@AuctionHouse", "GroupHost+@GroupFinder", "GearList+@Mail", "QuestGold+@WorldMap", "WebbyFrames+@group:5"]

OTHERS = ["open:wow_anniversary/Attune", "with:wow_anniversary/Attune+@Mail", "with:wow_classic_era/Auctionator+@AuctionHouse", "open:wow/MountChores", "with:wow/MountChores+@WorldMap", "save:wow/MountChores"]
# The game's own windows, with something each must show. Forever's addon is one that adds to the profession window.
WINDOWS = {"Professions": "Leatherworking", "Character": "Strength:|Stamina:", "Bags": "67", "Bank": "Bank|Item Slots", "Merchant": "Major Mana Potion", "Trainer": "Train", "Gossip": "Sharp Teeth", "Quest": "Rewards", "Trade": "Runecloth", "Friends": "Marwyette", "Macros": "New"}
HOSTS = {"wowf": "CraftRoute", "wow": "MountChores", "wow_classic_era": "Auctionator", "wow_anniversary": "Attune"}
version = "wowf"        # Forever, whichever version you have open


def load_config():
    import settings
    return settings.load(version)


def installed(part):
    """Whether this PC has the version and the addon a part is about."""
    from flavors import installed as builds
    v, _, addon = part.partition(":")[2].partition("/")
    cfg = __import__("settings").load(v)
    return any(b["id"] == v and b["ready"] for b in builds(cfg["game_dir"])) and os.path.isdir(os.path.join(cfg["game_dir"], cfg["flavor_dir"], "Interface", "AddOns", addon.partition("+")[0]))


class Driver:
    def __init__(self, addon, look="default", extras=()):
        from assets import Assets
        from host import Session, to_py
        cfg = load_config()
        self.to_py, self.scene = to_py, []
        self.s = Session(Assets(cfg["game_dir"], cfg["product"], cfg["flavor_dir"]), cfg, addon, look, extras=extras)

    def go(self, *events, ticks=4):
        for i in range(ticks):
            js = self.s.tick(0.05, events if i == 0 else ())
            if js:
                self.scene = json.loads(self.to_py(js))

    @staticmethod
    def text(e):
        return "".join(r[2] or "" for r in e["runs"])

    def texts(self):
        return [self.text(e) for e in self.scene if e["k"] == "s"]

    def at(self, start):
        e = next((e for e in self.scene if e["k"] == "s" and self.text(e).startswith(start)), None)
        assert e, "no text %r on screen" % start
        return e["x"] + e["runs"][0][0] * e["s"] + 3, e["y"] - e["z"] * e["s"] / 2

    def move(self, x, y):
        self.go(["m", x, y, False, False, False])

    def click(self, start, button="LeftButton"):
        self.move(*self.at(start))
        self.go(["d", button], ticks=1)
        self.go(["u", button])

    def key(self, k):
        self.go(["k", k, False, False])

    def errors(self):
        return [m for k, m in self.s.logs if k == "error"]


def test_input():
    d = Driver("GearList")
    d.go(["slash", "/gearlist"])
    base = d.texts()
    assert "Gear List" in base and "Head" in base, base
    x, y = d.at("Gear List")
    d.move(x, y)
    d.go(["d", "LeftButton"], ticks=1)
    d.move(x + 5, y)
    d.move(x + 105, y + 50)
    d.go(["u", "LeftButton"])
    nx, ny = d.at("Gear List")
    assert abs(nx - x - 100) < 1 and abs(ny - y - 50) < 1, "window didn't follow the mouse"
    d.move(*d.at("Source"))
    assert "Click to sort, again to reverse" in d.texts(), "no tooltip"
    d.move(*d.at("Living Crown"))
    assert d.texts().count("Living Crown") == 2, "the item's name isn't in its tooltip"
    d.move(1, 1)
    assert "Click to sort, again to reverse" not in d.texts(), "tooltip stayed"
    d.click("Dungeons")
    assert "Head" not in d.texts(), "tab didn't change"
    d.click("Gear")     # the title starts with the same word
    d.go(["slash", "/gearlist import"])
    d.click("Click here, then Ctrl+V")
    d.go(["c", "hello wörld"])
    d.key("BACKSPACE")
    assert "hello wörl" in d.texts(), "typing"
    d.key("ESCAPE")
    d.key("ESCAPE")
    d.key("ESCAPE")
    assert not d.texts(), "Esc left something open: %s" % d.texts()[:5]
    assert not d.errors(), d.errors()[0]


def test_reload():
    from server import APP
    APP.start("wowf")
    gen = APP.gen
    APP.checked = 0
    APP.tick({"gen": gen, "events": []})
    assert APP.gen == gen, "reloaded with nothing changed"
    APP.files, APP.checked = {}, 0
    APP.tick({"gen": gen, "events": []})
    assert APP.gen == gen + 1, "a changed file didn't reload"


def test_edit():
    """The whole edit path, through the server's own edit(), against a scratch data folder."""
    import tempfile
    import server
    from host import to_py
    A = server.APP
    A.start(version)
    server.DATA = tempfile.mkdtemp()
    A.addon = "GearList"
    A.open_edits()
    A.reload()
    d = Driver.__new__(Driver)
    d.to_py, d.scene, d.s = to_py, [], A.session
    d.go(["slash", "/gearlist"])
    E = d.s.E

    def pick(start, whole=False):
        x, y = d.at(start)
        return json.loads(to_py(E.PickAt(x, y, whole)))

    def look(i):
        d.go()
        return json.loads(to_py(E.Describe(i)))

    def val(i, key):
        return next(f["value"] for f in look(i)["fields"] if f["key"] == key)

    def edit(op, **k):
        return A.edit(dict(op=op, **k))
    # a button: the label means the button, and its two sizes follow the hand
    b = pick("Delete", True)
    assert b["rows"][0][1] == "Button" and b["twins"] == 1, b["rows"][0]
    i, r0, es = b["id"], b["rect"], b["scale"]
    edit("rect", id=i, all=True, dl=-7 * es, dt=3 * es, dr=-7 * es, db=3 * es, stroke=1)
    edit("rect", id=i, all=True, dl=-12 * es, dt=3 * es, dr=-12 * es, db=3 * es, stroke=1)
    r = look(i)["rect"]
    assert abs(r[0] - r0[0] + 12 * es) < .01 and abs(r[1] - r0[1] - 3 * es) < .01, "moved to %s from %s" % (r, r0)
    assert len(A.undo) == 1, "a drag should be one undo step"
    for edges in ((9, 0, 0, 0), (0, 5, 0, 0), (0, 0, 9, 0), (0, 0, 0, -6), (-3, 4, 6, -8)):     # each edge alone, then together
        was = look(i)["rect"]
        edit("rect", id=i, all=True, dl=edges[0] * es, dt=edges[1] * es, dr=edges[2] * es, db=edges[3] * es)
        now = look(i)["rect"]
        assert all(abs(now[k] - was[k] - edges[k] * es) < .01 for k in range(4)), "resize %s: %s -> %s" % (edges, was, now)
        edit("undo")
    edit("undo")
    assert all(abs(a - c) < .001 for a, c in zip(look(i)["rect"], r0)) and not A.doc, "undo didn't put it back"
    edit("redo")
    assert abs(look(i)["rect"][0] - r0[0] + 12 * es) < .01, "redo"
    label = next(f["id"] for f in look(i)["fields"] if f["key"] == "text")
    edit("set", id=label, all=False, key="text", value="Remove")
    d.go()
    assert "Remove" in d.texts() and "Delete" not in d.texts(), (A.doc, A.edit_state(), look(label)["rows"], [t for t in d.texts() if t in ("Remove", "Delete")])
    # a list row: one change does every row, and a redraw by the addon doesn't lose it
    n = pick("Living Crown")
    assert n["twins"] > 10, n["twins"]
    other = pick("Hide of the Wild")
    x = other["rect"][0]
    edit("rect", id=n["id"], all=True, dl=20 * es, dt=0, dr=20 * es, db=0)
    assert abs(look(other["id"])["rect"][0] - x - 20 * es) < .01, "the other rows didn't follow"
    edit("set", id=n["id"], all=False, key="tc", value=[1, 0, 0, 1])
    edit("set", id=n["id"], all=False, key="text", value="Just this one")
    d.click("Item")
    d.click("Slot")
    assert d.texts().count("Just this one") == 1, "an edit to one row should stay on one row"
    assert abs(look(other["id"])["rect"][0] - x - 20 * es) < .01, "lost in the addon's redraw"
    # typed values
    edit("set", id=i, all=True, key="w", value=90)
    assert val(i, "w") == 90
    px = next(f["key"] for f in look(i)["fields"] if f["key"].startswith("x:"))
    edit("set", id=i, all=True, key=px, value=-33)
    assert val(i, px) == -33
    edit("set", id=i, all=True, key="alpha", value=.5)
    edit("set", id=label, all=False, key="size", value=17)
    assert val(i, "size") == 17
    assert not d.errors(), d.errors()[0]
    # kept through a reload of the addon, a new session and the file
    A.save_edits()
    doc = json.dumps(A.doc)
    A.open_edits()
    assert json.dumps(A.doc) == doc, "the saved file differs"
    A.reload()
    d.s = A.session
    d.go(["slash", "/gearlist"])
    E = d.s.E
    assert "Remove" in d.texts() and "Just this one" in d.texts(), "lost in a reload"
    assert val(pick("Remove", True)["id"], "w") == 90
    c = A.edit_state()["changes"]
    assert all(e["n"] for e in c), "a change found nothing to apply to"
    b = next(e for e in c if any(r["name"] == "Width" for r in e["rows"]))
    w = next(r for r in b["rows"] if r["name"] == "Width")
    assert w["to"] == "90" and w["src"] and w["src"][0].startswith("GearList/"), w
    edit("revert", path=b["path"], all=b["all"], key="w")
    assert val(pick("Remove", True)["id"], "w") != 90, "revert one property"
    edit("set", id=pick("Remove", True)["id"], all=True, key="hide", value=True)
    d.go()
    assert "Remove" not in d.texts(), "hide"
    edit("original", on=True)
    d.go()
    assert "Delete" in d.texts() and "Just this one" not in d.texts(), "show original"
    edit("original", on=False)
    edit("clear")
    d.go()
    assert "Delete" in d.texts() and not A.doc and not d.errors(), d.errors()
    # Blizzard's own pieces are locked
    d.move(*d.at("Source"))
    assert json.loads(to_py(E.Describe(E.byID[next(t[0] for t in json.loads(to_py(E.Tree())) if t[3] == "GameTooltip")].id)))["locked"]


def test_lua():
    """Finding and changing arguments, on the awkward shapes."""
    from luasource import Source, patch, quote, shifted, unquote
    text = """local a = F(x, "n)", 22, function() return G(1, 2) end) -- F(9)
b:SetPoint("LEFT", c, 'RIGHT', -PAD, y and 1 or 2)
t.k[1].v = N:Make({ w = W, h = 4 + 2, [3] = 5 }, 7)
if q then z:Hide() end
o.f = function(self, w) self:SetWidth(w or 80) end
x, y = F(1)
"""
    s = Source(text)
    c = s.calls(1)
    assert [x.name for x in c] == ["F", "G"] and len(c[0].args) == 4 and c[0].text(1) == '"n)"', [x.name for x in c]
    assert s.assigned(c[0]) == "a" and s.assigned(c[1]) is None
    p = s.calls(2)[0]
    assert p.receiver() == "b" and s.whole_line(p) and p.colon
    assert shifted(p.text(3), p.toks(3), -2) == "-PAD - 2" and shifted(p.text(4), p.toks(4), 3) == "(y and 1 or 2) + 3"
    m = s.calls(3)[0]
    assert s.assigned(m) == "t.k[1].v" and [text[s.toks[a].start:s.toks[b - 1].end] for a, b in s.fields(m, 0, "h")] == ["4 + 2"]
    (a, b), = s.fields(m, 0, "h")
    assert shifted("4 + 2", s.toks[a:b], -2) == "4" and shifted("4 + 2", s.toks[a:b], 5) == "4 + 7"
    assert not s.whole_line(s.calls(4)[0]) and s.function_at(s.calls(5)[0].open).name == "f"
    assert s.assigned(s.calls(6)[0]) is None, "two variables, one call"
    for v in ('a "b" \\ c', "it's\nnew", "caf\xc3\xa9"):
        assert unquote(quote(v)) == v and unquote(quote(v, "'")) == v
    a, b, new = s.insert_after(c[0], "a:Hide()")
    assert patch(text, [(a, b, new)]).split("\n")[1] == "a:Hide()", "a new line goes after the comment"
    w = text.replace("\n", "\r\n")
    s = Source(w)
    w = patch(w, [s.insert_after(s.calls(n)[0], "a:Hide()") for n in (1, 2)])
    assert w.count("\r\n") == w.count("\n") == 8 and w.split("\r\n")[1] == "a:Hide()", "CRLF"
    try:
        patch("abcdef", [(1, 4, "x"), (3, 5, "y")])
        assert False, "overlapping changes"
    except ValueError:
        pass


def test_save(addon):
    """Real edits to a scratch copy of an addon: saved, reloaded, and the window has to look the way the preview did."""
    import hashlib
    import random
    import shutil
    import tempfile
    import server
    from host import dependencies, read_toc, to_py
    addon, _, extra = addon.partition("+")
    A = server.APP
    A.start(version)
    A.addon, A.look, A.extras = addon, "default", {addon: [extra] if extra else []}     # whatever you last had open
    real, acc = server.ASSETS.flavor, server.CFG["account"]
    tmp = tempfile.mkdtemp()
    try:
        flavor = os.path.join(tmp, "game")
        copy, copied = [addon], set()
        while copy:
            a = copy.pop()
            src = os.path.join(real, "Interface", "AddOns", a)
            if a in copied or not os.path.isdir(src):
                continue
            copied.add(a)
            shutil.copytree(src, os.path.join(flavor, "Interface", "AddOns", a), ignore=shutil.ignore_patterns(".git"))
            copy += dependencies(read_toc(os.path.join(real, "Interface", "AddOns"), a, server.ASSETS.game) or "", False)
        sv = os.path.join("WTF", "Account", acc, "SavedVariables")
        os.makedirs(os.path.join(flavor, sv))
        for a in copied:
            if os.path.isfile(os.path.join(real, sv, a + ".lua")):
                shutil.copy(os.path.join(real, sv, a + ".lua"), os.path.join(flavor, sv))
        server.ASSETS.flavor, server.ADDONS, server.DATA = flavor, os.path.join(flavor, "Interface", "AddOns"), os.path.join(tmp, "data")

        def ends(raw):      # (has CRLF, has bare LF)
            return b"\r\n" in raw, raw.count(b"\n") > raw.count(b"\r\n")

        def files():
            out = {}
            for d, _, names in os.walk(server.ADDONS):
                for n in names:
                    with open(os.path.join(d, n), "rb") as f:
                        out[os.path.relpath(os.path.join(d, n), server.ADDONS).replace("\\", "/")] = f.read()
            return out
        A.open_edits()
        A.reload()
        d = Driver.__new__(Driver)
        d.to_py, d.scene, d.s = to_py, [], A.session
        for name in [c[1] for c in d.s.commands()[0]][:2 if extra else 1]:
            d.go(["slash", name], ticks=8)
        E, rnd, before = d.s.E, random.Random(addon), files()
        errors = len(d.errors())
        spots = [(e["x"] + e["runs"][0][0] * e["s"] + 3, e["y"] - e["z"] * e["s"] / 2) for e in d.scene if e["k"] == "s" and e["runs"]]
        rnd.shuffle(spots)
        made, seen = 0, set()
        for x, y in spots:
            p = json.loads(to_py(E.PickAt(x, y, True)) or "null")
            if not p or p.get("locked") or p["id"] in seen or made >= 5:
                continue
            seen.add(p["id"])
            es = p["scale"]
            keys = {f["key"]: f["id"] for f in p["fields"]}
            if made % 5 == 0:
                A.edit(dict(op="rect", id=p["id"], all=True, dl=4 * es, dt=-3 * es, dr=4 * es, db=-3 * es))
            elif made % 5 == 1 and "w" in keys:
                A.edit(dict(op="rect", id=p["id"], all=True, dl=0, dt=0, dr=11 * es, db=0))
            elif made % 5 == 2 and "text" in keys:
                A.edit(dict(op="set", id=keys["text"], all=True, key="text", value="It's \"new\""))
            elif made % 5 == 3 and "size" in keys:
                A.edit(dict(op="set", id=keys["size"], all=True, key="size", value=15))
            elif made % 5 == 4 and "tc" in keys:
                A.edit(dict(op="set", id=keys["tc"], all=True, key="tc", value=[0.2, 0.9, 0.4, 1]))
            made += 1
        d.go()
        assert A.doc, "nothing could be edited"
        A.plan_save()
        plan = A.plan
        while not plan.ready:
            import time
            time.sleep(.05)
        st = plan.state()
        assert "error" not in st, st
        assert files() == before, "checking wrote to the addon"
        ticked = [n for n, i in enumerate(st["items"]) if i["diff"] and not i["note"]]
        for i in st["items"]:
            print("  ", addon, i["label"], i["name"], i["from"], "->", i["to"], "|", i["why"] or i["note"] or [[f["file"], h[0], h[2]] for f in i["diff"] for h in f["hunks"]])
            assert i["diff"] or i["why"], i
        print("  ", addon, plan.attempts, "checks,", len(ticked), "of", len(st["items"]), "clean")
        assert ticked, "none of these could be saved cleanly"
        want = A.session.E.Snapshot()
        names = A.write_plan(ticked)
        after = files()
        assert {k for k in after if after[k] != before[k]} == set(names) and set(after) == set(before), "touched other files"
        for n in names:
            assert ends(before[n]) == ends(after[n]), "line endings"
        from saver import same
        a, b = json.loads(to_py(want)), json.loads(to_py(A.session.E.Snapshot()))
        wrong = [(a.get(k), b.get(k)) for k in a if k not in b or not same(a[k][2:], b[k][2:])]
        assert not wrong and len(a) == len(b), "%d pieces differ after the save: %s" % (len(wrong), wrong[:2])
        assert len(A.session.problems()) <= errors, A.session.problems()
        left = len(A.edit_state()["changes"])
        assert A.edit_state()["saved"]["files"] == names
        # someone edits the file: undo leaves it alone; put back, undo restores every byte
        p = os.path.join(server.ADDONS, names[0])
        with open(p, "ab") as f:
            f.write(b"\n-- mine")
        try:
            A.undo_save()
            assert False, "undo wrote over a newer file"
        except ValueError:
            pass
        with open(p, "wb") as f:
            f.write(after[names[0]])
        A.undo_save()
        assert files() == before, "undo didn't restore the files"
        assert len(A.edit_state()["changes"]) >= left and A.doc and not A.edit_state()["saved"], "undo brings the edits back"
        b = json.loads(to_py(A.session.E.Snapshot()))
        assert all(same(a[k][2:], b[k][2:]) for k in a), "the preview after undo"
        # a file that changed after the check isn't written over
        A.plan_save()
        while not A.plan.ready:
            time.sleep(.05)
        n = next(i for i, x in enumerate(A.plan.state()["items"]) if x["diff"])
        with open(os.path.join(server.ADDONS, A.plan.items[n]["edits"][0][0]), "ab") as f:
            f.write(b"\n-- newer")
        now = files()
        try:
            A.write_plan([n])
            assert False, "saved over a newer file"
        except ValueError:
            assert files() == now
    finally:
        shutil.rmtree(tmp, ignore_errors=True)


def test_open(addon, look="default"):
    d = Driver(addon, look)
    d.go(["slash", d.s.commands()[0][0][1]])
    assert len(d.scene) > 20, "only %d things drawn" % len(d.scene)
    assert not d.errors(), d.errors()[0]


def test_with(addon):
    """An addon with what it's shown with: opens clean, the same every time, and only its own pieces can be changed."""
    from host import to_py
    addon, _, extra = addon.partition("+")
    seen = []
    for _ in range(2):
        d = Driver(addon, extras=[extra] if extra else [])
        cmd = "/wf" if addon == "WebbyFrames" else d.s.commands()[0][0][1]
        d.go(["slash", cmd], ticks=8)
        assert not d.errors(), d.errors()[0]
        seen.append(sorted(d.texts()))
    assert len(d.scene) > 40, "only %d things drawn" % len(d.scene)
    assert seen[0] == seen[1], "not the same twice"
    E, mine, others = d.s.E, 0, 0
    for e in d.scene:       # everything on screen that can be picked
        x, y = (e["x"] + e["runs"][0][0] * e["s"] + 3, e["y"] - e["z"] * e["s"] / 2) if e["k"] == "s" and e["runs"] else ((e["r"][0] + e["r"][2]) / 2, (e["r"][1] + e["r"][3]) / 2) if "r" in e else (None, None)
        p = x is not None and json.loads(to_py(E.PickAt(x, y, True)) or "null")
        if not p:
            continue
        src = [str(v) for v in dict(E.byID[p["id"]].src or {}).values()]
        if any(v.startswith(addon + "/") for v in src):
            mine += not p["locked"]
        else:
            others += 1
            assert p["locked"], ("someone else's piece can be changed", p.get("name"), src)
    print("  ", addon, extra, len(d.scene), "drawn,", mine, "own,", others, "locked")
    return mine, others


def test_window(addon):
    """Each of the game's own windows opens clean and answers to a click on what it shows."""
    addon, _, only = addon.partition("+@")
    bad = []
    for name in [only] if only else WINDOWS:
        d = Driver(addon, extras=["@" + name])
        before = len(d.errors())        # the addon's own troubles are for the open: tests
        d.go(["slash", "/window " + name], ticks=8)
        want = next((t for t in WINDOWS[name].split("|") if any(x.startswith(t) for x in d.texts())), None)
        drawn = len(d.scene)
        if want:
            d.click(want)
        problem = (d.s.window_errors + d.errors()[before:] + ([] if want else ["shows only %s" % d.texts()[:30]]) + ([] if drawn > 35 else ["only %d things drawn" % drawn]))[:1]
        bad += ["%s: %s" % (name, m) for m in problem]
        print("  ", name, drawn, "drawn")
    assert not bad, "\n".join(m[:300] for m in bad)


def test_trade():
    """The profession window with an addon's own tab in it, the profession picked by hand."""
    d = Driver("CraftRoute", extras=["@Professions", "@trade:164"])
    d.go(["slash", "/window Professions"], ticks=8)
    assert not d.errors() and not d.s.window_errors, (d.errors() + d.s.window_errors)[0]
    assert any("Blacksmithing" in t for t in d.texts()), d.texts()[:30]


def main():
    global version
    if len(sys.argv) > 1:
        kind, _, arg = sys.argv[1].partition(":")
        if "/" in arg:
            version, _, arg = arg.partition("/")
        if kind == "input":
            test_input()
        elif kind == "reload":
            test_reload()
        elif kind == "edit":
            test_edit()
        elif kind == "lua":
            test_lua()
        elif kind == "save":
            test_save(arg)
        elif kind == "window":
            test_window(arg)
        elif kind == "trade":
            test_trade()
        elif kind == "with":
            test_with(arg)
        elif kind == "look":
            test_open("GearList", arg)
        elif kind == "open":
            test_open(arg)
        else:
            sys.exit("no test called " + sys.argv[1])
        return
    names = ["input", "reload", "edit", "lua", "trade"] + [p for p in ("window:%s/%s" % h for h in HOSTS.items()) if installed(p)] + ["save:" + a for a in SAVES] + ["with:" + a for a in WITH] + ["look:" + k for k in LOOKS] + ["open:" + a for a in ADDONS] + [p for p in OTHERS if installed(p)]
    failed = 0
    from concurrent.futures import ThreadPoolExecutor
    from assets import Assets
    from standin import known_globals
    cfg = load_config()
    a = Assets(cfg["game_dir"], cfg["product"], cfg["flavor_dir"])      # the shared index once, not once a part
    known_globals(a.blizz, a.cache, a.game)
    run = lambda n: subprocess.run([sys.executable, __file__, n], stdout=subprocess.PIPE, stderr=subprocess.STDOUT)
    with ThreadPoolExecutor(max(2, min(12, (os.cpu_count() or 4) // 2))) as pool:
        for n, p in zip(names, pool.map(run, names)):
            failed += p.returncode != 0
            print("ok  " if p.returncode == 0 else "FAIL", n, "" if p.returncode == 0 else p.stdout.decode("utf-8", "replace").strip()[-600:], flush=True)
    sys.exit(1 if failed else 0)


if __name__ == "__main__":
    main()
