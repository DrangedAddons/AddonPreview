"""The few things the preview must know about this PC: where the game is, whose settings to
read, the screen and UI scale, and the character. Found from the install where possible."""
import ctypes
import json
import os
import re
import string

import flavors
from assets import DATA

FILE = os.path.join(DATA, "config.json")
STATE = os.path.join(DATA, "state.json")        # which addon and look were open last
CLASSES = {"DRUID": ("Druid", 11, "Night Elf"), "HUNTER": ("Hunter", 3, "Dwarf"), "MAGE": ("Mage", 8, "Human"), "PALADIN": ("Paladin", 2, "Human"),
           "PRIEST": ("Priest", 5, "Human"), "ROGUE": ("Rogue", 4, "Human"), "SHAMAN": ("Shaman", 7, "Orc"), "WARLOCK": ("Warlock", 9, "Human"),
           "WARRIOR": ("Warrior", 1, "Human"),
           "DEATHKNIGHT": ("Death Knight", 6, "Human"), "MONK": ("Monk", 10, "Human"), "DEMONHUNTER": ("Demon Hunter", 12, "Night Elf"),
           "EVOKER": ("Evoker", 13, "Dracthyr")}
SINCE = {"DEATHKNIGHT": 2, "MONK": 4, "DEMONHUNTER": 6, "EVOKER": 9}       # the expansion that brought a class
FIRST = "wowf"      # config.json's own account and player are this version's: before 0.4.0 there was only Forever


def _json(path):
    try:
        with open(path, encoding="utf-8") as f:
            v = json.load(f)
        return v if isinstance(v, dict) else {}
    except (OSError, ValueError):
        return {}


def _write(path, v):
    os.makedirs(os.path.dirname(path), exist_ok=True)
    with open(path + ".new", "w", encoding="utf-8") as f:
        json.dump(v, f, ensure_ascii=False, indent=2)
    os.replace(path + ".new", path)


def game_root(path):
    """The folder holding .build.info and the versions' folders, from it or anything inside it."""
    path = os.path.normpath((path or "").strip().strip('"'))
    for _ in range(4):
        if os.path.isfile(os.path.join(path, ".build.info")) and flavors.installed(path):
            return path
        path = os.path.dirname(path)
    return None


def find_game():
    spots = []
    try:
        import winreg
        for key in (r"SOFTWARE\WOW6432Node\Blizzard Entertainment\World of Warcraft", r"SOFTWARE\Blizzard Entertainment\World of Warcraft"):
            try:
                with winreg.OpenKey(winreg.HKEY_LOCAL_MACHINE, key) as k:
                    spots.append(winreg.QueryValueEx(k, "InstallPath")[0])
            except OSError:
                pass
    except ImportError:
        pass
    for d in string.ascii_uppercase[2:]:
        if os.path.exists(d + ":\\"):
            spots += [d + ":\\" + p + "World of Warcraft" for p in ("", "Games\\", "Program Files (x86)\\", "Program Files\\", "Blizzard\\")]
    return next((r for r in map(game_root, spots) if r), None)


def _dirs(path):
    try:
        return sorted((d for d in os.listdir(path) if os.path.isdir(os.path.join(path, d)) and d != "SavedVariables"),
                      key=lambda d: -os.path.getmtime(os.path.join(path, d)))
    except OSError:
        return []


def _classes(saved):
    """{character: class}: addons often keep a character's class beside its name."""
    out = {}
    for f in os.listdir(saved) if os.path.isdir(saved) else []:
        p = os.path.join(saved, f)
        if f.endswith(".lua") and os.path.getsize(p) < 30e6:
            with open(p, encoding="utf-8", errors="replace") as h:
                for name, cls in re.findall(r'\["name"\] = "([^"]+)",\s*\["class"\] = "([A-Z]+)"', h.read()):
                    if cls in CLASSES:
                        out.setdefault(name, cls)
    return out


def _classes_in(version):
    age = flavors.Game(version).expansion if version else 99
    return [[k, v[0]] for k, v in CLASSES.items() if SINCE.get(k, 0) <= age]


def pick(versions, wanted=None):
    """The version to use: the wanted one if it can be, else Forever, else the first that can."""
    ready = [v for v in versions if v["ready"]]
    return next((v for w in (wanted, FIRST) for v in ready if v["id"] == w), ready[0] if ready else None)


def accounts(folder, newest_only=False):
    """[{name, characters, classes}], the ones played last first."""
    out, base = [], os.path.join(folder, "WTF", "Account")
    for a in _dirs(base):
        chars = []
        for realm in _dirs(os.path.join(base, a)):
            for c in _dirs(os.path.join(base, a, realm)):
                seen = os.path.join(base, a, realm, c, "config-cache.wtf")      # only a real character has one
                if os.path.isfile(seen):
                    chars.append((os.path.getmtime(seen), c))
        chars.sort(reverse=True)
        out.append({"name": a, "characters": [c for _, c in chars][:40], "played": chars[0][0] if chars else 0})
    if newest_only:
        out = sorted(out, key=lambda a: -a["played"])[:1]
    for a in out:
        known = _classes(os.path.join(base, a["name"], "SavedVariables"))
        a["classes"] = {c: known[c.split("-")[0]] for c in a["characters"] if c.split("-")[0] in known}
    return out


def detect(game=None, version=None):
    """What the settings window offers for a version: {game_dir, version, accounts, classes, screen, ui_scale}."""
    root = game_root(game) if game else find_game()
    now = pick(flavors.installed(root), version) if root else None
    out = {"game_dir": root or "", "version": now and now["label"], "accounts": [], "classes": _classes_in(now and now["version"])}
    try:
        w, h = ctypes.windll.user32.GetSystemMetrics(0), ctypes.windll.user32.GetSystemMetrics(1)
    except AttributeError:
        w, h = 1920, 1080
    out["screen"], out["ui_scale"] = [w, h], round(min(1, max(.64, 768 / h)), 2)
    if now:
        out["accounts"] = accounts(os.path.join(root, now["folder"]))
    return out


def _player(now, character, cls, old=None):
    """The character shown, with the level cap of its version."""
    game = flavors.Game(now["version"])
    if cls not in CLASSES or SINCE.get(cls, 0) > game.expansion:
        cls = "DRUID"
    name, _, realm = (character or "Player-" + now["label"]).partition("-")
    player = dict(old or {"level": game.max_level, "faction": "Alliance", "money": 1234567, "zone": "Stormwind City"})
    if player.get("class") != cls:
        player["race"] = CLASSES[cls][2]
        player["faction"] = "Horde" if player["race"] == "Orc" else "Alliance"
    player.update({"name": name, "realm": realm or now["label"], "class": cls, "className": CLASSES[cls][0], "classID": CLASSES[cls][1]})
    return player


def _own(c, now):
    """A version's own account and player in config.json, or None before it was first opened."""
    own = (c.get("versions") or {}).get(now["id"])
    if not own and now["id"] == FIRST and c.get("player"):
        own = {"account": c.get("account", ""), "player": c["player"]}
    return own


def load(version=None):
    """Everything about one version, the one open last unless told: the first time, with the character played last."""
    c, state = _json(FILE), _json(STATE)
    root = game_root(c.get("game_dir"))
    if not root:
        return None
    versions = flavors.installed(root)
    now = pick(versions, version or state.get("version"))
    if not now:
        return None
    own = _own(c, now)
    if not own:
        a = next(iter(accounts(os.path.join(root, now["folder"]), newest_only=True)), {"name": "", "characters": [], "classes": {}})
        who = a["characters"][0] if a["characters"] else None
        own = {"account": a["name"], "player": _player(now, who, a["classes"].get(who))}
        _write(FILE, {**c, "versions": {**(c.get("versions") or {}), now["id"]: own}})
    if now["id"] != FIRST:
        state = (state.get("versions") or {}).get(now["id"]) or {}
        c.pop("addon", None)
    c.update(own, game_dir=root, versions=versions, version=now["id"], label=now["label"], product=now["id"], flavor_dir=now["folder"])
    c.update({k: v for k, v in state.items() if k in ("addon", "look") and isinstance(v, str)})
    c["with"] = {a: [x for x in v if isinstance(x, str)] for a, v in state["with"].items() if isinstance(v, list)} if isinstance(state.get("with"), dict) else {}
    c["dim"] = state.get("dim") is True
    return c


def remember(version, addon, look, extras, dim):
    """What's open in a version, and that this version is. `extras`: {addon: what it's shown with}."""
    state, new = _json(STATE), {"addon": addon, "look": look, "with": {a: v for a, v in extras.items() if v}, "dim": dim}
    state["version"] = version
    if version == FIRST:
        state.update(new)
    else:
        state["versions"] = {**(state.get("versions") or {}), version: new}
    _write(STATE, state)


def save(b):
    """Checks what the settings window sent and writes config.json. Returns an error to show, or None."""
    root = game_root(b.get("game_dir"))
    now = pick(flavors.installed(root), b.get("version")) if root else None
    if not now:
        return "World of Warcraft isn't there. Pick the folder that has _retail_, _classic_era_ or _forever_ in it."
    try:
        w, h, scale = int(b["screen"][0]), int(b["screen"][1]), float(b["ui_scale"])
    except (KeyError, TypeError, ValueError, IndexError):
        return "The screen size and UI scale need to be numbers."
    if not (640 <= w <= 16384 and 480 <= h <= 8640):
        return "The screen size looks wrong: use your game's resolution, such as 2560 x 1440."
    if not .3 <= scale <= 1.5:
        return "The UI scale should be between 0.3 and 1.5."
    old = _json(FILE)
    own = {"account": str(b.get("account") or ""), "player": _player(now, str(b.get("character") or ""), b.get("class"), (_own(old, now) or {}).get("player"))}
    _write(FILE, {**{"port": 8460, "look": "default"}, **old, "game_dir": root, "screen": [w, h], "ui_scale": scale,
                  "versions": {**(old.get("versions") or {}), now["id"]: own}})
    return None


def addon_names(folder, game):
    """Every addon with a .toc this version reads."""
    return sorted((d for d in os.listdir(folder) if game.toc(folder, d)), key=str.lower) if os.path.isdir(folder) else []


def first_addon(folder, game):
    """The addon you worked on last. One the game only loads when another asks has no window of its own, so it comes after the rest."""
    def rank(d):
        toc = game.toc(folder, d)
        with open(toc, encoding="utf-8", errors="replace") as f:
            alone = not re.search(r"(?im)^##\s*LoadOnDemand\s*:\s*1", f.read())
        return alone, os.path.getmtime(toc)
    return max(addon_names(folder, game), key=rank, default=None)
