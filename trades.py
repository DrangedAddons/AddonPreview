"""Professions, their recipes and the names of spells, out of the client's own tables.
Read the first time something asks, and kept beside the rest of a version's cache."""
import os
import pickle
import re
import struct

from db2 import Table

SKILL, ABILITY, SPELL_NAME, REAGENTS, EFFECT, MISC, CATEGORY, NEEDS, FOCUS = (
    1240935, 1266278, 1990283, 841946, 1140088, 1003144, 1301101, 1002166, 1280620)
FORMAT = 1
PRIMARY, SECONDARY = (164, 165, 171, 182, 186, 197, 202, 333, 393, 755, 773), (185, 356, 129)
MAKES, ENCHANTS = 24, (53, 54, 92)
JUNK = re.compile(r"\b(NYI|UNCATEGORIZED|SEASON OF DISCOVERY|PROTOTYPE|TEST|DEPRECATED|OLD|UNUSED|DND|PH)\b|^zz", re.I)
EMPTY = {"lines": {}, "recipes": {}, "categories": {}, "spells": {}}


def signed(v):
    return v - (1 << 32) if v & 0x80000000 else v


def load(assets):
    path, key = os.path.join(assets.cache, "trades.pkl"), (FORMAT, assets.index["key"])
    if os.path.isfile(path):
        with open(path, "rb") as f:
            saved = pickle.load(f)
        if saved[0] == key:
            return saved[1]
    try:
        with assets.lock:
            out = read(lambda i: Table(assets.store.read(i)))
    except (KeyError, AssertionError, IndexError, struct.error, TypeError, ValueError) as e:
        print("  the profession tables couldn't be read:", repr(e))       # the stand-ins go without them
        out = EMPTY
    with open(path, "wb") as f:
        pickle.dump((key, out), f)
    return out


def read(T):
    """lines: {id: (name, icon, spell that opens it)}, categories: {id: (name, parent, line, order)},
    recipes: {spell: {line, child, row, category, low, high, made, count, reagents, needs, enchant}}, spells: {id: (name, icon)}"""
    lines = T(SKILL)
    abilities = T(ABILITY)
    at = 2 if abilities.fields == 18 else 0       # two texts in front since retail's rebuild
    names, focus = T(SPELL_NAME), T(FOCUS)
    trades = {i for i in PRIMARY + SECONDARY if i in lines.rows}
    rows = [(i, *(abilities.get(i, at + k) for k in (1, 2, 7, 8, 12, 13))) for i in abilities.rows]
    wanted = {r[2] for r in rows}
    t = T(REAGENTS)
    reagents = {}
    for i in t.rows:
        spell = t.get(i, 0)
        if spell in wanted:
            pairs = [(t.get(i, 1, k), t.get(i, 2, k)) for k in range(8)]
            reagents[spell] = [p for p in pairs if 0 < p[0] < 1 << 31 and p[1]]
    t = T(EFFECT)
    new = t.fields == 29        # amounts are floats, and a column is gone
    made, enchants, opens = {}, set(), {}
    for i in t.rows:
        spell = t.parent.get(i)
        if spell not in wanted:
            continue
        kind = t.get(i, 3 if new else 2)
        if kind == MAKES and spell not in made:
            n = struct.unpack("<f", struct.pack("<I", t.get(i, 22)))[0] if new else signed(t.get(i, 7)) + 1
            made[spell] = (t.get(i, 10 if new else 12), max(1, round(n)))
        elif kind in ENCHANTS:
            enchants.add(spell)
        elif kind == 47:
            opens[spell] = True
    t = T(MISC)
    icon_at = 10 if t.fields == 16 else 9
    icons = {}
    for i in t.rows:
        spell = t.parent.get(i)
        if spell in wanted and spell not in icons:
            icons[spell] = t.get(i, icon_at)
    t = T(NEEDS)
    needs = {}
    for i in t.rows:
        spell, f = t.get(i, 0), t.get(i, 6)
        if spell in wanted and f in focus.rows:
            needs[spell] = focus.string(f, 0)
    t = T(CATEGORY)
    categories = {i: (t.string(i, 0), t.get(i, 2), t.get(i, 3), t.get(i, 4)) for i in t.rows}
    bad = {i for i, c in categories.items() if JUNK.search(c[0])}
    out = {"lines": {}, "recipes": {}, "categories": {i: c for i, c in categories.items() if i not in bad and c[1] not in bad},
           "spells": {s: (names.string(s, 0), icons.get(s, 136243)) for s in wanted if s in names.rows}}
    opener = {}
    for row, line, spell, high, low, category, child in sorted(rows):
        if line not in trades or spell not in out["spells"]:
            continue
        if spell in opens and spell not in reagents:
            opener.setdefault(line, spell)
            continue
        if spell not in reagents or (spell not in made and spell not in enchants) or JUNK.search(out["spells"][spell][0]):
            continue
        if categories and category not in out["categories"]:
            continue
        item, count = made.get(spell, (0, 1))
        out["recipes"][spell] = {"spell": spell, "line": line, "child": child, "row": row, "category": category, "low": low, "high": high, "made": item, "count": count,
                                 "reagents": reagents[spell], "needs": needs.get(spell), "enchant": spell in enchants and not item}
    for i in trades:
        out["lines"][i] = (lines.string(i, 0), lines.get(i, 7), opener.get(i, 0))
    return out
