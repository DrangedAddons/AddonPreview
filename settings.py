"""The few things the preview must know about this PC: where the game is, whose settings to
read, the screen and UI scale, and the character. Found from the install where possible."""
import ctypes
import json
import os
import re
import string

from assets import DATA, HERE

FILE = os.path.join(DATA, "config.json")
STATE = os.path.join(DATA, "state.json")        # which addon and look were open last
FLAVOR = "_forever_"
CLASSES = {"DRUID": ("Druid", 11, "Night Elf"), "HUNTER": ("Hunter", 3, "Dwarf"), "MAGE": ("Mage", 8, "Human"), "PALADIN": ("Paladin", 2, "Human"),
           "PRIEST": ("Priest", 5, "Human"), "ROGUE": ("Rogue", 4, "Human"), "SHAMAN": ("Shaman", 7, "Orc"), "WARLOCK": ("Warlock", 9, "Human"),
           "WARRIOR": ("Warrior", 1, "Human")}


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
    """The folder holding .build.info and _forever_, from it or anything inside it."""
    path = os.path.normpath((path or "").strip().strip('"'))
    for _ in range(4):
        if os.path.isfile(os.path.join(path, ".build.info")) and os.path.isdir(os.path.join(path, FLAVOR)):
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


def detect(game=None):
    """What the settings window offers: {game_dir, accounts: [{name, characters}], screen, ui_scale}."""
    root = game_root(game) if game else find_game()
    out = {"game_dir": root or "", "accounts": [], "classes": [[k, v[0]] for k, v in CLASSES.items()]}
    try:
        w, h = ctypes.windll.user32.GetSystemMetrics(0), ctypes.windll.user32.GetSystemMetrics(1)
    except AttributeError:
        w, h = 1920, 1080
    out["screen"], out["ui_scale"] = [w, h], round(min(1, max(.64, 768 / h)), 2)
    if root:
        base = os.path.join(root, FLAVOR, "WTF", "Account")
        for a in _dirs(base):
            chars = []
            for realm in _dirs(os.path.join(base, a)):
                for c in _dirs(os.path.join(base, a, realm)):
                    seen = os.path.join(base, a, realm, c, "config-cache.wtf")      # only a real character has one
                    if os.path.isfile(seen):
                        chars.append((os.path.getmtime(seen), c))
            chars = [c for _, c in sorted(chars, reverse=True)][:40]
            known = _classes(os.path.join(base, a, "SavedVariables"))
            out["accounts"].append({"name": a, "characters": chars, "classes": {c: known[c.split("-")[0]] for c in chars if c.split("-")[0] in known}})
    return out


def load():
    c = _json(FILE)
    if not c or not game_root(c.get("game_dir")):
        return None
    state = _json(STATE)
    c.update({k: v for k, v in state.items() if k in ("addon", "look") and isinstance(v, str)})
    c["with"] = {a: [x for x in v if isinstance(x, str)] for a, v in state["with"].items() if isinstance(v, list)} if isinstance(state.get("with"), dict) else {}
    c["dim"] = state.get("dim") is True
    return c


def remember(addon, look, extras, dim):
    """`extras`: {addon: what it's shown with}."""
    _write(STATE, {"addon": addon, "look": look, "with": {a: v for a, v in extras.items() if v}, "dim": dim})


def save(b):
    """Checks what the settings window sent and writes config.json. Returns an error to show, or None."""
    root = game_root(b.get("game_dir"))
    if not root:
        return "No World of Warcraft: Forever there. Pick the folder that has _forever_ in it."
    try:
        w, h, scale = int(b["screen"][0]), int(b["screen"][1]), float(b["ui_scale"])
    except (KeyError, TypeError, ValueError, IndexError):
        return "The screen size and UI scale need to be numbers."
    if not (640 <= w <= 16384 and 480 <= h <= 8640):
        return "The screen size looks wrong: use your game's resolution, such as 2560 x 1440."
    if not .3 <= scale <= 1.5:
        return "The UI scale should be between 0.3 and 1.5."
    cls = b.get("class") if b.get("class") in CLASSES else "DRUID"
    name, _, realm = str(b.get("character") or "Player-Forever").partition("-")
    product = "wowf"
    try:
        with open(os.path.join(root, FLAVOR, ".flavor.info"), encoding="utf-8") as f:
            product = f.read().split("\n")[1].strip() or product
    except (OSError, IndexError):
        pass
    old = _json(FILE)
    player = dict(old.get("player") or {"level": 60, "faction": "Alliance", "money": 1234567, "zone": "Stormwind City"})
    if player.get("class") != cls:
        player["race"] = CLASSES[cls][2]
        player["faction"] = "Horde" if player["race"] == "Orc" else "Alliance"
    player.update({"name": name, "realm": realm or "Forever", "class": cls, "className": CLASSES[cls][0], "classID": CLASSES[cls][1]})
    _write(FILE, {**{"port": 8460, "look": "default"}, **old, "game_dir": root, "product": product, "flavor_dir": FLAVOR,
                  "account": str(b.get("account") or ""), "screen": [w, h], "ui_scale": scale, "player": player})
    return None


def first_addon(folder):
    """The addon you worked on last."""
    names = [d for d in os.listdir(folder) if os.path.isfile(os.path.join(folder, d, d + ".toc"))] if os.path.isdir(folder) else []
    return max(names, key=lambda d: os.path.getmtime(os.path.join(folder, d, d + ".toc")), default=None)
