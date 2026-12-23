"""Everything the preview reads out of the game install: textures, atlases, fonts,
item names and icons, UI strings and Blizzard's UI source. All local, all read-only.
Decoded files are kept in cache/, a folder for each version of the game, and rebuilt when the client is patched."""
import array
import bisect
import gc
import io
import os
import pickle
import re
import struct
import threading
import time

from PIL import Image

import dump_blizz
import flavors
from casc import Casc, path_hash
from db2 import Table

HERE = os.path.dirname(os.path.abspath(__file__))
DATA = os.environ.get("ADDONPREVIEW_DATA") or HERE     # what this app writes; the installed app keeps it in %LocalAppData%
CACHE = os.path.join(DATA, "cache")
MANIFEST, ATLAS, ATLAS_MEMBER, ITEM, ITEM_SPARSE, STRINGS = 1375801, 897470, 897532, 841626, 1572924, 1394440
COLORS = 4328468
INDEX_FORMAT = 6
# Tables the stand-ins draw from: item categories, maps and their art, and what groups can be listed for.
ITEM_CLASS, ITEM_SUBCLASS, ACTIVITY, ACTIVITY_GROUP, ACTIVITY_CATEGORY = 1140189, 1261604, 974813, 974812, 974814
MAP, MAP_ART, MAP_ART_LAYER, MAP_ART_TILE, MAP_X_ART, MAP_ASSIGNMENT, MAP_OVERLAY, MAP_OVERLAY_TILE = 1957206, 1957202, 1957208, 1957210, 1957217, 1957219, 1134579, 1957212


def decode_blp(raw):
    if raw[:4] == b"BLP2" and raw[8] == 3:      # plain BGRA, which Pillow doesn't read
        w, h = struct.unpack_from("<II", raw, 12)
        at = struct.unpack_from("<I", raw, 20)[0]
        return Image.frombuffer("RGBA", (w, h), raw[at:at + w * h * 4], "raw", "BGRA", 0, 1)
    return Image.open(io.BytesIO(raw))


class Assets:
    def __init__(self, game_dir, product, flavor_dir):
        self.game_dir, self.product = game_dir, product
        self.flavor = os.path.join(game_dir, flavor_dir)
        version = flavors.builds(game_dir).get(product)
        if not version:
            raise OSError("%s has no game files. Install it from the Battle.net app first." % flavor_dir)
        self.game = flavors.Game(version)
        self.cache = os.path.join(CACHE, product)
        self.blizz = os.path.join(self.cache, "blizz")
        self._adopt_old_cache()
        self.lock = threading.Lock()
        self._store = None
        self._images = {}
        for kind in ("tex", "fonts"):
            os.makedirs(os.path.join(self.cache, kind), exist_ok=True)
        self._load_index()

    def _adopt_old_cache(self):
        """Before 0.4.0 only Forever was read, straight into cache/."""
        if self.product != "wowf" or not os.path.isfile(os.path.join(CACHE, "index.pkl")) or os.path.isdir(self.cache):
            return
        os.makedirs(self.cache)
        for name in ("tex", "fonts", "blizz", "globals.pkl", "index.pkl"):
            if os.path.exists(os.path.join(CACHE, name)):
                os.replace(os.path.join(CACHE, name), os.path.join(self.cache, name))

    # -- the install ----------------------------------------------------
    @property
    def store(self):
        self._used = time.time()
        if self._store is None:
            self._store = Casc(self.game_dir, self.product)
        return self._store

    def release(self, idle=30):
        """Lets go of the archive index (600 MB) once nothing has needed it for a while: what it gave is cached on disk."""
        if self._store is not None and time.time() - self._used > idle and self.lock.acquire(blocking=False):
            try:
                self._store = None
                self._images.clear()
            finally:
                self.lock.release()
            gc.collect()

    def _load_index(self):
        with open(os.path.join(self.game_dir, ".build.info")) as f:
            build = f.read()
        key = (INDEX_FORMAT, [ln for ln in build.splitlines() if ln.rstrip().endswith("|" + self.product) or self.product in ln.split("|")])
        path = os.path.join(self.cache, "index.pkl")
        if os.path.exists(path):
            with open(path, "rb") as f:
                saved = pickle.load(f)
            if saved["key"] == key:
                self.index = saved
                return
        print("Reading the game's tables (first run, or the client was patched)...")
        for kind in ("tex", "fonts"):
            for name in os.listdir(os.path.join(self.cache, kind)):
                os.remove(os.path.join(self.cache, kind, name))
        ix = {"key": key}
        t = Table(self.store.read(MANIFEST))
        ix["paths"] = {(t.string(i, 0) + t.string(i, 1)).upper(): i for i in t.rows}
        sheets = Table(self.store.read(ATLAS))
        # The classic clients keep older layouts of a few tables: told apart by how many fields they have.
        a, b, c = (0, 1, 2) if sheets.fields == 4 else (1, 3, 4)
        sheet = {i: (sheets.get(i, a), sheets.get(i, b), sheets.get(i, c)) for i in sheets.rows}
        t = Table(self.store.read(ATLAS_MEMBER))
        ix["atlas"] = {}
        for i in t.rows:
            s = sheet.get(t.get(i, 2))
            if s:
                box = [t.get(i, f) for f in (5, 6, 7, 8)]
                w, h = t.get(i, 10) or t.get(i, 3), t.get(i, 11) or t.get(i, 4)
                ix["atlas"][t.string(i, 0).lower()] = (s[0], s[1], s[2], *box, w, h)
        t = Table(self.store.read(ITEM))
        icon = 10 if t.fields == 21 else 7
        ix["items"] = {i: (t.get(i, 0), t.get(i, 1), t.get(i, icon)) for i in t.rows}
        t = Table(self.store.read(ITEM_SPARSE))
        ix["sparse"] = {}
        quality, slot, level = (383, 382, 385) if t.fields == 74 else (300, 299, 298)       # bytes after the name
        for i in t.rows:
            try:
                (_, _, _, _, name), end = t.inline_strings(i, 0, 5) if t.rows[i][0][:4] == b"\0\0\0\0" else ((0, 0, 0, 0, ""), 0)
                rec = t.rows[i][0]
                ix["sparse"][i] = (name, rec[end + quality], rec[end + slot], rec[end + level])
            except (ValueError, IndexError):
                pass
        t = Table(self.store.read(STRINGS))
        ix["strings"] = {t.string(i, 0): t.string(i, 1) for i in t.rows}
        t = Table(self.store.read(COLORS))
        ix["colors"] = {t.string(i, 0): "%08x" % (t.get(i, 1) & 0xFFFFFFFF) for i in t.rows}
        self._load_world(ix)
        ix["ids"] = array.array("I", sorted(self.store.root))
        n, missing = dump_blizz.dump(self.store, self.blizz, self.game)
        print("  %d textures, %d atlas pieces, %d items, %d strings, %d UI source files"
              % (len(ix["paths"]), len(ix["atlas"]), len(ix["items"]), len(ix["strings"]), n))
        with open(path, "wb") as f:
            pickle.dump(ix, f)
        self.index = ix

    def _load_world(self, ix):
        T = lambda i: Table(self.store.read(i))
        f32 = lambda v: struct.unpack("<f", struct.pack("<I", v & 0xFFFFFFFF))[0]
        try:
            t = T(ITEM_CLASS)
            ix["classes"] = {t.get(i, 1): t.string(i, 0) for i in t.rows}
            t = T(ITEM_SUBCLASS)
            ix["subclasses"] = {(t.get(i, 3), t.get(i, 4)): t.string(i, 1) or t.string(i, 0) for i in t.rows}
            t = T(ACTIVITY_CATEGORY)
            ix["categories"] = {i: (t.string(i, 0), t.get(i, 1)) for i in t.rows}
            t = T(ACTIVITY_GROUP)
            ix["activity_groups"] = {i: (t.string(i, 0), t.get(i, 2)) for i in t.rows}
            t = T(ACTIVITY)
            k = 1 if t.fields == 20 else 0      # no ID column in the older layout
            ix["activities"] = {i: {"name": t.string(i, 0), "group": t.get(i, 3 - k), "order": t.get(i, 4 - k), "category": t.get(i, 5 - k), "map": t.get(i, 9 - k),
                                    "difficulty": t.get(i, 10 - k), "size": t.get(i, 13 - k), "display": t.get(i, 14 - k), "low": t.get(i, 17 - k), "high": t.get(i, 18 - k)} for i in t.rows}
            tiles, overlay_tiles, layers, overlays = {}, {}, {}, {}
            t = T(MAP_ART_TILE)
            for i in t.rows:
                tiles.setdefault((t.parent.get(i), t.get(i, 2)), []).append((t.get(i, 0), t.get(i, 1), t.get(i, 3)))
            t = T(MAP_OVERLAY_TILE)
            for i in t.rows:
                overlay_tiles.setdefault(t.parent.get(i), []).append((t.get(i, 0), t.get(i, 1), t.get(i, 3)))
            t = T(MAP_OVERLAY)
            for i in t.rows:
                files = [f for _, _, f in sorted(overlay_tiles.get(i, []))]
                if files:
                    overlays.setdefault(t.get(i, 1), []).append([t.get(i, k) for k in (2, 3, 4, 5)] + [files])
            t = T(MAP_ART_LAYER)
            for i in t.rows:
                layers.setdefault(t.parent.get(i), []).append([t.get(i, k) for k in range(5)] + [f32(t.get(i, 5)), f32(t.get(i, 6)), t.get(i, 7)])
            t = T(MAP_ART)
            art = {i: (t.get(i, 0), t.get(i, 2)) for i in t.rows}
            t = T(MAP_X_ART)
            of = {}
            for i in t.rows:
                if not t.get(i, 0):
                    of.setdefault(t.parent.get(i), t.get(i, 1))
            t = T(MAP_ASSIGNMENT)
            spots = {}
            for i in t.rows:
                box = struct.unpack("<6f", t.get(i, 2).to_bytes(24, "little"))
                spots.setdefault(t.get(i, 4), (box[0], box[1], box[3], box[4], t.get(i, 6)))
            t = T(MAP)
            ix["maps"] = {}
            for i in t.rows:
                a = of.get(i)
                high, style = art.get(a, (0, 0))
                ix["maps"][i] = {"name": t.string(i, 0), "parent": t.get(i, 2), "flags": t.get(i, 3), "type": t.get(i, 5), "art": a or 0, "highlight": high,
                                 "layers": [x[1:] + [[f for _, _, f in sorted(tiles.get((a, x[0]), []))]] for x in sorted(layers.get(style, []))],
                                 "overlays": overlays.get(a, []), "box": spots.get(i)}
        except (KeyError, AssertionError, IndexError, struct.error, TypeError, OverflowError) as e:
            print("  some tables couldn't be read:", repr(e))        # the stand-ins go without them
        for k in ("classes", "subclasses", "categories", "activity_groups", "activities", "maps"):
            ix.setdefault(k, {})

    # -- textures -------------------------------------------------------
    def find_file(self, path, exts=(".blp", ".tga", ".png", ".jpg")):
        """An addon's own file on disk, given a game path."""
        p = path.replace("\\", "/").replace("//", "/")
        full = os.path.normpath(os.path.join(self.flavor, p))
        if not full.lower().startswith(os.path.normpath(self.flavor).lower() + os.sep):
            return None
        if os.path.isfile(full):
            return full
        root = os.path.splitext(full)[0] if os.path.splitext(full)[1].lower() in exts else full
        for ext in exts:
            if os.path.isfile(root + ext):
                return root + ext
        return None

    def texture_key(self, tex):
        """A texture path or file ID -> the key the browser asks for, or None when the client has no such file."""
        if isinstance(tex, (int, float)):
            return "f%d" % tex if self.has_file(int(tex)) else None
        p = tex.replace("/", "\\").replace("\\\\", "\\").strip()
        if p.isdigit():
            return self.texture_key(int(p))
        up = p.upper()
        if up.startswith("INTERFACE\\ADDONS\\") or not up.startswith("INTERFACE"):
            f = self.find_file(p)
            if f:
                return "a" + os.path.relpath(f, self.flavor).replace("\\", "/")
        for ext in (".BLP", ".TGA"):
            base = up[:-4] if up.endswith((".BLP", ".TGA")) else up
            fdid = self.index["paths"].get(base + ext)
            if fdid:
                return "f%d" % fdid
        return None

    _sized = None

    def _atlas_entry(self, name):
        """The piece the client draws for an atlas name, and whether it's double size.
        Forever's own art sits beside retail's under a -c60 suffix and wins; 2x art wins over 1x."""
        at, name = self.index["atlas"], name.lower()
        for base in (name + "-c60", name) if self.game.name == "Camelot" else (name,):
            if base + "-2x" in at:
                return at[base + "-2x"], True
            if base in at:
                return at[base], False
        # Art kept in several sizes ("coin-gold-20x20"): the largest.
        if self._sized is None:
            self._sized = {}
            for n in at:
                m = re.fullmatch(r"(.+)[-_](\d+)x\d+", n)
                if m and (m[1] not in self._sized or int(m[2]) > self._sized[m[1]][0]):
                    self._sized[m[1]] = (int(m[2]), n)
        if name in self._sized:
            return at[self._sized[name][1]], False
        return None, False

    def atlas(self, name):
        """(width, height, sheet file ID, left, right, top, bottom) in UI units, or None."""
        a, double = self._atlas_entry(name)
        if not a:
            return None
        k = 2 if double else 1
        return a[7] / k, a[8] / k, a[0], a[3] / a[1], a[4] / a[1], a[5] / a[2], a[6] / a[2]

    def has_file(self, fdid):
        ids = self.index["ids"]
        i = bisect.bisect_left(ids, fdid) if fdid > 0 else len(ids)
        return i < len(ids) and ids[i] == fdid

    def image(self, key):
        """Decoded image for a key; None when it can't be read."""
        if key in self._images:
            return self._images[key]
        img = None
        try:
            if key[0] == "f":
                with self.lock:
                    raw = self.store.read(int(key[1:]))
                img = decode_blp(raw) if raw else None
            elif key[0] == "a":
                f = self.find_file(key[1:])
                img = Image.open(f) if f else None
            elif key[0] == "t":
                a = self._atlas_entry(key[1:])[0]
                sheet = self.image("f%d" % a[0]) if a else None
                if sheet is not None:
                    sx, sy = sheet.width / a[1], sheet.height / a[2]
                    img = sheet.crop((round(a[3] * sx), round(a[5] * sy), round(a[4] * sx), round(a[6] * sy)))
            if img is not None:
                img = img.convert("RGBA")
        except Exception as e:  # an odd format must not take the page down
            print("texture", key, "unreadable:", e)
            img = None
        self._images[key] = img
        return img

    def png(self, key):
        name = "".join(c if c.isalnum() else "_" for c in key)
        path = os.path.join(self.cache, "tex", name + ".png")
        if key[0] != "a" and os.path.exists(path):
            with open(path, "rb") as f:
                return f.read()
        img = self.image(key)
        if img is None:
            return None
        buf = io.BytesIO()
        img.save(buf, "PNG", compress_level=1)
        if key[0] != "a":
            with open(path, "wb") as f:
                f.write(buf.getvalue())
        return buf.getvalue()

    def drop_addon_images(self):
        for k in [k for k in self._images if k[0] == "a"]:
            del self._images[k]

    # -- fonts ----------------------------------------------------------
    def font_bytes(self, path):
        f = self.find_file(path, (".ttf", ".otf"))
        if f:
            with open(f, "rb") as fh:
                return fh.read()
        # The game's own: kept in the cache, and an empty file means there's no such font.
        name = "".join(c if c.isalnum() else "_" for c in path.upper())[:150]
        kept = os.path.join(self.cache, "fonts", name)
        if not os.path.exists(kept):
            with self.lock:
                fdid = self.store.by_hash.get(path_hash(path))
                data = self.store.read(fdid) if fdid else None
            with open(kept, "wb") as fh:
                fh.write(data or b"")
        with open(kept, "rb") as fh:
            return fh.read() or None

    # -- data -----------------------------------------------------------
    def item(self, item_id):
        """(name or None, quality, inventory slot number, required level, class, subclass, icon file ID)"""
        it = self.index["items"].get(item_id)
        sp = self.index["sparse"].get(item_id)
        if not it and not sp:
            return None
        cls, sub, icon = it or (15, 0, 0)
        name, quality, inv, level = sp or (None, 1, 0, 0)
        return name, quality, inv, level, cls, sub, icon or 134400
