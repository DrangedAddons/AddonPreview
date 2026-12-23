"""Turns the page's edits into changes to the addon's own Lua.

Every change is tried on a copy in memory first: a second session runs the patched source, goes through the same
clicks, and each piece of the window has to end up where the preview shows it. Nothing here writes to an addon
until `write` is called with the changes the user ticked."""
import difflib
import glob
import json
import os
import re
import shutil
import time

from host import Session, deep_py, to_py
from luasource import Source, number, patch, quote, shifted, show, unquote

SETTERS = {"p": ("SetPoint",), "w": ("SetWidth", "SetSize"), "h": ("SetHeight", "SetSize"), "text": ("SetText",), "font": ("SetFont",), "size": ("SetFont",),
           "flags": ("SetFont",), "jh": ("SetJustifyH",), "tc": ("SetTextColor",), "color": ("SetColorTexture",), "vc": ("SetVertexColor",),
           "bg": ("SetBackdropColor",), "bc": ("SetBackdropBorderColor",), "alpha": ("SetAlpha",)}
COLOURS = ("tc", "color", "vc", "bg", "bc")
ALL_SETTERS = {n for names in SETTERS.values() for n in names}
TRIES = 8


class Finder:
    """Finds the places in the source that could give one edited property its new value."""

    def __init__(self, addon, read):
        self.addon, self.read, self.sources = addon, read, {}

    def source(self, file):
        if file not in self.sources:
            text = self.read("Interface/AddOns/" + file) if file.lower().startswith(self.addon.lower() + "/") and "/libs/" not in file.lower() else None
            try:
                self.sources[file] = Source(text) if text else None
            except (KeyError, IndexError):      # not something we can follow
                self.sources[file] = None
        return self.sources[file]

    def frame(self, chain, j):
        if j >= len(chain):
            return None, None, 0
        file, line = chain[j].rsplit(":", 1)
        return file, self.source(file), int(line)

    # -- following a value back through the calls ------------------------
    def value(self, chain, j, call, i, old, new, kind, depth=0):
        """Patches that make argument `i` of `call` (seen from chain[j]) be `new`."""
        file, src, _ = self.frame(chain, j)
        out = []
        if i >= len(call.args):
            if call.many():
                return out
            text = ", ".join(["nil"] * (i - len(call.args)) + [self.literal(new, kind)])
            at = src.toks[call.close].start
            return [[(file, at, at, (", " if call.args else "") + text)]]
        toks, (a, b) = call.toks(i), call.span(i)
        if kind == "num":
            v = number(toks)
            if v is not None:
                return [[(file, a, b, show(new))]] if old is None or abs(v - old) < .011 else out
        elif len(toks) == 1 and toks[0].kind == "str":
            return [[(file, a, b, quote(new, toks[0].text))]] if old is None or unquote(toks[0].text) == old else out
        f = src.function_at(call.open)
        if f and toks[0].kind == "name" and toks[0].text in f.params and (len(toks) == 1 or toks[1].text == "or") and depth < 4:
            k = f.params.index(toks[0].text)
            _, up, line = self.frame(chain, j + 1)
            for c in up.calls(line) if up else ():
                if f.name and c.name != f.name:
                    continue
                at = k + (1 if f.colon else 0) - (1 if c.colon else 0)
                if at >= 0:
                    out += self.value(chain, j + 1, c, at, old, new, kind, depth + 1)
        field = len(toks) > 2 and toks[1].text == "." and (len(toks) == 3 or toks[3].text == "or") and toks[2].text
        if f and field and toks[0].text in f.params and depth < 4:       # opts.width: look in the table the caller passed
            k = f.params.index(toks[0].text)
            up_file, up, line = self.frame(chain, j + 1)
            for c in up.calls(line) if up else ():
                at = k + (1 if f.colon else 0) - (1 if c.colon else 0)
                if c.name != f.name or not 0 <= at < len(c.args):
                    continue
                for a2, b2 in up.fields(c, at, field):
                    t2, text = up.toks[a2:b2], up.text[up.toks[a2].start:up.toks[b2 - 1].end]
                    span = up_file, t2[0].start, t2[-1].end
                    if kind == "num" and number(t2) is not None:
                        if abs(number(t2) - old) < .011:
                            out.append([(*span, show(new))])
                    elif kind == "num":
                        out.append([(*span, shifted(text, t2, new - old))])
                    elif len(t2) == 1 and t2[0].kind == "str" and unquote(t2[0].text) == old:
                        out.append([(*span, quote(new, t2[0].text))])
        if kind == "num" and old is not None and not re.search(r"Get(Point|Width|Height|Size|Left|Right|Top|Bottom|Rect)\b", call.text(i)):
            out.append([(file, a, b, shifted(call.text(i), toks, new - old))])
        return out

    @staticmethod
    def literal(v, kind):
        return show(v) if kind == "num" else quote(v)

    @staticmethod
    def colour(c, alpha):
        return ", ".join(show(x, 3) for x in c[:4 if alpha or c[3] < .9995 else 3])

    # -- the call that set it ---------------------------------------------
    def setters(self, row):
        chain, key = row["src"], row["key"]
        file, src, line = self.frame(chain, 0)
        if not src:
            return []
        out = []
        for c in src.calls(line):
            if c.name not in SETTERS.get(key, ()) or not c.colon:
                continue
            if key == "p":
                first = c.toks(0) if c.args else ()
                if len(first) == 1 and first[0].kind == "str" and unquote(first[0].text).upper() != row["point"]:
                    continue
                out += self.point(chain, c, row)
            elif key in ("w", "h", "alpha"):
                out += self.value(chain, 0, c, 1 if key == "h" and c.name == "SetSize" else 0, row["old"], row["new"], "num")
            elif key == "size":
                out += self.value(chain, 0, c, 1, row["old"], row["new"], "num")
            elif key in ("font", "flags", "text", "jh"):
                out += self.value(chain, 0, c, 2 if key == "flags" else 0, row["old"], row["new"], "str")
            elif key in COLOURS and c.args:
                a, b = c.span(0, -1)
                out.append([(file, a, b, self.colour(row["new"], len(c.args) > 3))])
        return out

    def point(self, chain, c, row):
        """Both offsets of one SetPoint; `at` is the argument its x is in."""
        file, src, _ = self.frame(chain, 0)
        at, (x0, y0), (x1, y1) = row["at"], row["old"], row["new"]
        n = len(c.args)
        if n <= at:
            if c.many() or n < at:
                return []
            end = src.toks[c.close].start
            return [[(file, end, end, ", %s, %s" % (show(x1), show(y1)))]]
        options = []
        for i, old, new in ((at, x0, x1), (at + 1, y0, y1)):
            options.append([[]] if abs(old - new) < .001 else self.value(chain, 0, c, i, old, new, "num"))
        if not options[0] or not options[1]:
            return []
        out = [[*options[0][min(k, len(options[0]) - 1)], *options[1][min(k, len(options[1]) - 1)]] for k in range(max(map(len, options)))]
        if row["screen"]:       # its place on the screen: an expression there is where the addon remembers it was dragged to
            out = [p for p in out if all(re.fullmatch(r"(, )?-?[\d.]+(, -?[\d.]+)?", e[3]) for e in p)]
        return out

    # -- a new line where it's made ----------------------------------------
    def additions(self, row):
        if row["key"] == "text" or row["key"] == "p" and (row["points"] != 1 or row["screen"]):        # text it sets itself would come back, or be frozen as it is now
            return []
        out = []
        for j in range(len(row["made"])):
            file, src, line = self.frame(row["made"], j)
            for c in src.calls(line) if src else ():
                var = src.assigned(c)
                if not var:
                    continue
                names = [var]       # what the call gives back: the piece itself, or what the piece is part of
                if j and row["field"]:
                    names.insert(0, var + "." + row["field"])
                elif j and row["label_of"]:
                    names.insert(0, var + ":GetFontString()")
                for obj in names:
                    out.append([(file, *src.insert_after(c, self.code(row, obj)))])
        # or beside a line that already sets something on it. Not for a shift: that line may run again.
        for where in row["touched"] if row["key"] != "p" else ():
            file, src, line = self.frame([where], 0)
            for c in src.calls(line) if src else ():
                if c.colon and c.name in ALL_SETTERS and src.whole_line(c):
                    out.append([(file, *src.insert_after(c, self.code(row, c.receiver())))])
        return out

    def code(self, row, obj):
        key, new = row["key"], row["new"]
        if key == "hide":
            return obj + ":Hide()"
        if key == "p":
            return "%s:AdjustPointsOffset(%s, %s)" % (obj, show(new[0] - row["old"][0]), show(new[1] - row["old"][1]))
        if key in ("font", "size", "flags"):
            f = row["fonts"]
            return "%s:SetFont(%s, %s, %s)" % (obj, quote(new) if key == "font" else "(%s:GetFont())" % obj, show(f["size"]), quote(f["flags"] or ""))
        return "%s:%s(%s)" % (obj, SETTERS[key][0], show(new) if key in ("w", "h", "alpha") else self.colour(new, False) if key in COLOURS else quote(new))

    def shared(self, row, edits):
        """(function, places) when the changed line makes pieces for more than one caller."""
        for file, a, _, _ in edits:
            src = self.sources[file]
            tok = next((i for i, t in enumerate(src.toks) if t.end > a), len(src.toks) - 1)
            f = src.function_at(tok)
            if not f or not f.name:
                continue
            first, last = src.toks[f.first].line, src.toks[f.last].line if f.last else 1e9
            makes = any(m.rsplit(":", 1)[0] == file and first <= int(m.rsplit(":", 1)[1]) <= last for m in row["made"])
            if not makes:
                continue
            uses = re.compile(r"(?<!\w)%s\s*\(" % re.escape(f.name))
            n = 0
            for name in ([file] if f.is_local else self.files()):
                s = self.source(name)
                if s:
                    n += sum(1 for m in uses.finditer(s.text) if not re.search(r"(--.*|function\s+[\w.:]*)$", s.text[s.text.rfind("\n", 0, m.start()) + 1:m.start()]))
            if n > 1:
                return f.name, n
        return None

    def computed(self, row):
        """Is it a colour the addon chooses with a variable, rather than one written in the code?"""
        if row["key"] not in COLOURS:
            return False
        _, src, line = self.frame(row["src"], 0)
        calls = [c for c in src.calls(line) if c.name in SETTERS[row["key"]]] if src else []
        return any(number(c.toks(i)) is None for c in calls for i in range(len(c.args)))

    def files(self):
        return self.all_files

    def options(self, row):
        """Every way worth trying, best first: lines used by nothing else come before shared ones."""
        seen, out = set(), []
        for edits in self.setters(row) + self.additions(row):
            k = tuple(edits)
            if k and k not in seen:
                seen.add(k)
                out.append({"edits": edits, "shared": self.shared(row, edits)})
        out.sort(key=lambda o: o["shared"] is not None)
        return out[:TRIES if row["alone"] else 3]


class Plan:
    """Works out, in the background, what saving would write. The page polls `state()`."""

    def __init__(self, assets, config, addon, look, doc, history, extras=()):
        self.assets, self.config, self.addon, self.look = assets, config, addon, look
        self.extras = list(extras)      # what else is on screen: the clicks in `history` may need it
        self.doc, self.history = json.loads(json.dumps(doc)), list(history)
        self.items, self.done, self.total, self.error, self.ready = [], 0, 0, None, False
        self.texts = {}         # file -> its text when the plan was made
        self.stop = False

    def session(self, overrides=None):
        s = Session(self.assets, self.config, self.addon, self.look, overrides, self.extras)
        s.replay(self.history)
        return s

    def run(self):
        try:
            self._run()
        except Exception as e:
            self.error = "Couldn't work out the changes: %s: %s" % (type(e).__name__, e)
            raise
        finally:
            self.ready = True

    def _run(self):
        ref = self.session()
        self.problems = len(ref.problems())
        ref.set_edits(self.doc)
        ref.settle()
        finder = Finder(self.addon, ref._read)
        finder.all_files = [self.addon + "/" + f for f in self._lua_files()]
        todo = []
        for entry in deep_py_raw(ref.E.SaveInfo()):
            for row in entry["rows"]:
                item = {"entry": entry["index"] - 1, "row": row, "label": to_py(entry["label"]), "all": bool(entry["all"]), "of": entry["of"], "n": entry["n"],
                        "name": to_py(row["name"]), "from": to_py(row["from"]), "to": to_py(row["to"]), "edits": None, "note": "", "why": "", "ids": set(entry["ids"]), "options": [], "best": None, "alone": set()}
                self.items.append(item)
                if not entry["n"]:
                    item["why"] = "This piece isn't in the window after opening it again, so the change couldn't be checked."
                    continue
                row["alone"] = item["all"] or item["of"] == 1
                item["options"] = finder.options(row)
                item["chosen"] = finder.computed(row)
                todo.append(item)
        self.texts = {f: s.text for f, s in finder.sources.items() if s}
        self.total = len(todo)
        # A session takes about a second, so everything's next idea is tried together. Whatever's own piece comes out
        # wrong drops out of the round; if the rest still changes something else, they're told apart one by one.
        self.attempts, good, waiting = 0, [], todo
        for k in range(TRIES):
            group = [i for i in waiting if len(i["options"]) > k]
            clean = []
            while group and not self.stop:
                diff = self.attempt(ref, good, group, k)
                if diff == {}:
                    clean = group
                    break
                wrong = [i for i in group if diff is None or i["ids"] & diff.keys()]
                if len(group) == 1:
                    if not wrong:
                        self.maybe(group[0], k, diff)
                    break
                if diff is None or not wrong:
                    for i in group:
                        alone = self.attempt(ref, good, [i], k)
                        if alone == {}:
                            clean.append(i)
                        elif alone is not None and not i["ids"] & alone.keys():
                            self.maybe(i, k, alone)
                    break
                group = [i for i in group if i not in wrong]
            for i in clean:
                if i["options"][k]["shared"] or i["chosen"]:
                    self.maybe(i, k, {})
                elif not good or i is clean[0] or self.fits(good, i, k):
                    i["edits"] = i["options"][k]["edits"]
                    good.append(i)
            waiting = [i for i in waiting if not i["edits"] and not (i["best"] and not i["best"][2])]
            self.done = len(todo) - len(waiting)
            if self.stop:
                return
        # Dropped from a round for something another change did to the same piece? Each gets its own turn.
        for i in todo:
            for k in range(min(len(i["options"]), 4)):
                if i["edits"] or i["best"] and k >= i["best"][1] or self.stop:
                    break
                if k in i["alone"]:
                    continue
                diff = self.attempt(ref, good, [i], k)
                if diff == {} and not i["options"][k]["shared"] and not i["chosen"]:
                    i["edits"] = i["options"][k]["edits"]
                    good.append(i)
                elif diff is not None and not i["ids"] & diff.keys():
                    self.maybe(i, k, diff)
        for i in todo:
            if i["edits"]:
                continue
            if not i["best"]:
                i["why"] = self.reason(i)
                continue
            _, k, diff = i["best"]
            o, notes = i["options"][k], []
            i["edits"] = o["edits"]
            if diff:
                names = list(dict.fromkeys(diff.values()))
                notes.append("Also changes %d other piece%s: %s." % (len(diff), "" if len(diff) == 1 else "s", ", ".join(names[:4]) + (" and more" if len(names) > 4 else "")))
            if o["shared"]:
                notes.append("This line is in %s(), which is used in %d places, so other windows may change too." % (to_py(o["shared"][0]), o["shared"][1]))
            if i["chosen"]:
                notes.append("The addon picks this colour as it runs. After this it would always be the same.")
            i["note"] = " ".join(notes)
        self.done = self.total

    @staticmethod
    def maybe(item, k, diff):
        """Remembers a way that works but reaches further than this one piece."""
        o = item["options"][k]
        rank = (len(diff), o["shared"][1] if o["shared"] else 0)
        if not item["best"] or rank < item["best"][0]:
            item["best"] = (rank, k, diff)

    def fits(self, good, item, k):
        try:
            self.patched([e for g in good for e in g["edits"]] + item["options"][k]["edits"])
            return True
        except ValueError:
            return False

    def attempt(self, ref, good, group, k):
        if len(group) == 1:
            group[0]["alone"].add(k)
        return self.differences(ref, good + group, [e for g in good for e in g["edits"]] + [e for i in group for e in i["options"][k]["edits"]])

    def _lua_files(self):
        root = os.path.join(self.assets.flavor, "Interface", "AddOns", self.addon)
        for d, dirs, files in os.walk(root):
            dirs[:] = [x for x in dirs if x.lower() not in (".git", "tools", "libs")]
            for f in files:
                if f.lower().endswith(".lua"):
                    yield os.path.relpath(os.path.join(d, f), root).replace("\\", "/")

    @staticmethod
    def reason(item):
        row = item["row"]
        if row["key"] == "text" and not item["options"]:
            return "The addon puts this text together as it runs."
        if not item["all"] and item["of"] > 1:
            return "The same line makes all %d of these. To save it, make the change with \"Change all\" ticked." % item["of"]
        if row["key"] == "p" and row["screen"]:
            return "The addon works out where this window goes, or remembers where you dragged it."
        if row["key"] == "text":
            return "The addon puts this text together as it runs."
        if not item["options"]:
            return "The addon works this out as it runs, so there's no single value to change."
        return "The ways I tried didn't give the same result as the preview."

    def patched(self, edits):
        """{full path: new text} for a list of edits."""
        by = {}
        for file, a, b, new in dict.fromkeys(edits):
            by.setdefault(file, []).append((a, b, new))
        return {f: patch(self.texts[f] if f in self.texts else None, e) for f, e in by.items()}

    def differences(self, ref, items, edits):
        """{id: label} of pieces that come out different from the preview; None when the code doesn't run."""
        self.attempts += 1
        try:
            files = self.patched(edits)
        except ValueError:
            return None
        s = self.session({"Interface/AddOns/" + f: t for f, t in files.items()})
        if len(s.problems()) > self.problems:
            return None
        doc = []
        for n, e in enumerate(self.doc):        # the preview with just these changes
            keep = {k: e[k] for k in ("path", "all", "label") if k in e}
            for i in items:
                if i["entry"] == n:
                    if i["row"]["key"] == "p":
                        keep.setdefault("p", {})[i["row"]["point"]] = e["p"][i["row"]["point"]]
                    else:
                        keep[i["row"]["key"]] = e[i["row"]["key"]]
            if len(keep) > 3:
                doc.append(keep)
        ref.set_edits(doc)
        ref.settle()
        want, got = json.loads(to_py(ref.E.Snapshot())), json.loads(to_py(s.E.Snapshot()))
        out = {}
        for k in want.keys() | got.keys():
            a, b = want.get(k), got.get(k)
            if a is None or b is None or not same(a[2:], b[2:]):
                out[(a or b)[1]] = (a or b)[0]
        return out

    # -- for the page -----------------------------------------------------
    def diff(self, edits):
        """[{file, hunks: [[line, [old lines], [new lines]]]}]"""
        out = []
        for f, new in self.patched(edits).items():
            a, b = to_py(self.texts[f]).splitlines(), to_py(new).splitlines()
            out.append({"file": f, "hunks": [[i + 1, a[i:i2], b[j:j2]] for op, i, i2, j, j2 in difflib.SequenceMatcher(None, a, b, False).get_opcodes() if op != "equal"]})
        return out

    def state(self):
        if self.error:
            return {"error": self.error}
        if not self.ready:
            return {"done": self.done, "total": self.total}
        return {"ready": True, "git": os.path.isdir(os.path.join(self.assets.flavor, "Interface", "AddOns", self.addon, ".git")), "items": [
            {"label": i["label"], "all": i["all"], "n": i["n"], "of": i["of"], "name": i["name"], "from": i["from"], "to": i["to"], "note": i["note"], "why": i["why"],
             "diff": self.diff(i["edits"]) if i["edits"] else []} for i in self.items]}

    # -- writing ------------------------------------------------------------
    def write(self, chosen, data):
        """Writes the ticked changes, keeping the old files beside the app. Returns the edits that are left."""
        items = [self.items[n] for n in sorted(set(chosen)) if self.items[n]["edits"]]
        if not items:
            raise ValueError("Nothing was ticked.")
        try:
            files = self.patched([e for i in items for e in i["edits"]])
        except ValueError:
            raise ValueError("Two of the ticked changes need the same bit of code. Untick one, save, then save the other.")
        root = os.path.join(self.assets.flavor, "Interface", "AddOns")
        raws = {}
        for f, new in files.items():
            with open(os.path.join(root, f), "rb") as fh:
                raw = fh.read()
            bom = raw[:3] if raw[:3] == b"\xef\xbb\xbf" else b""
            if raw[len(bom):].decode("latin-1") != self.texts[f]:
                raise ValueError(f + " has changed since these changes were checked. Press Save again.")
            raws[f] = (raw, bom + new.encode("latin-1"))
        s = Session(self.assets, self.config, self.addon, self.look, {"Interface/AddOns/" + f: t for f, t in files.items()}, self.extras)      # all the ticked ones together
        s.replay(self.history)
        if len(s.problems()) > self.problems:
            raise ValueError("The addon gives an error with these changes together, so nothing was saved: " + s.problems()[-1])
        folder = os.path.join(data, "backups", self.addon, time.strftime("%Y-%m-%d %H%M%S"))
        for f, (old, new) in raws.items():
            for kind, content in (("before", old), ("after", new)):
                p = os.path.join(folder, kind, f)
                os.makedirs(os.path.dirname(p), exist_ok=True)
                with open(p, "wb") as fh:
                    fh.write(content)
        with open(os.path.join(folder, "save.json"), "w", encoding="utf-8") as fh:
            json.dump({"files": sorted(raws), "edits": self.doc, "changes": len(items)}, fh, ensure_ascii=False, indent=1)
        replace({os.path.join(root, f): (old, new) for f, (old, new) in raws.items()})
        doc = json.loads(json.dumps(self.doc))
        for i in items:
            e, row = doc[i["entry"]], i["row"]
            if row["key"] == "p":
                e["p"].pop(row["point"])
            else:
                e.pop(row["key"])
        for old in sorted(glob.glob(os.path.join(glob.escape(os.path.join(data, "backups", self.addon)), "*")))[:-30]:
            shutil.rmtree(old, ignore_errors=True)
        return [e for e in doc if any(v for k, v in e.items() if k not in ("path", "all", "label"))], sorted(raws)


def replace(files):
    """Writes several files or none: {path: (old, new)}."""
    done = []
    try:
        for path, (old, new) in files.items():
            with open(path + ".saving", "wb") as f:
                f.write(new)
            os.replace(path + ".saving", path)
            done.append((path, old))
    except OSError:
        for path, old in done:
            with open(path, "wb") as f:
                f.write(old)
        for path in files:
            if os.path.exists(path + ".saving"):
                os.remove(path + ".saving")
        raise


def last_save(data, addon):
    """The newest save that hasn't been undone: (folder, its save.json), or (None, None)."""
    for folder in sorted(glob.glob(os.path.join(glob.escape(os.path.join(data, "backups", addon)), "*")), reverse=True):
        try:
            with open(os.path.join(folder, "save.json"), encoding="utf-8") as f:
                info = json.load(f)
        except (OSError, ValueError):
            continue
        if not info.get("undone"):
            return folder, info
    return None, None


def undo_save(data, addon, addons, doc):
    """Puts the files back as they were before the last save, and its edits back in the preview."""
    folder, info = last_save(data, addon)
    if not folder:
        raise ValueError("There's no save to undo.")
    files = {}
    for f in info["files"]:
        path = os.path.join(addons, f)
        with open(os.path.join(folder, "before", f), "rb") as a, open(os.path.join(folder, "after", f), "rb") as b, open(path, "rb") as c:
            before, after, now = a.read(), b.read(), c.read()
        if now != after:
            raise ValueError("%s has been changed since that save, so I left everything alone. The old copy is in %s." % (f, os.path.join(folder, "before")))
        files[path] = (after, before)
    replace(files)
    info["undone"] = True
    with open(os.path.join(folder, "save.json"), "w", encoding="utf-8") as fh:
        json.dump(info, fh, ensure_ascii=False, indent=1)
    out = info["edits"]
    for e in doc:       # anything still unsaved, or changed after the save, goes on top
        mine = next((o for o in out if o["path"] == e["path"] and bool(o.get("all")) == bool(e.get("all"))), None)
        if not mine:
            out.append(e)
            continue
        for k, v in e.items():
            if k == "p":
                for point, d in v.items():
                    if d != mine.get("p", {}).get(point):
                        was = mine.setdefault("p", {}).get(point, [0, 0])
                        mine["p"][point] = [was[0] + d[0], was[1] + d[1]]
            else:
                mine[k] = v
    return out


def same(a, b):
    if isinstance(a, list) and isinstance(b, list):
        return len(a) == len(b) and all(same(x, y) for x, y in zip(a, b))
    if isinstance(a, (int, float)) and isinstance(b, (int, float)) and not isinstance(a, bool):
        return abs(a - b) < .03
    return a == b


def deep_py_raw(v):
    """A Lua table as Python values, its strings left as bytes-in-latin-1 like the source."""
    if hasattr(v, "keys"):
        keys = list(v.keys())
        if keys and all(isinstance(k, int) for k in keys):
            return [deep_py_raw(v[i]) for i in range(1, len(keys) + 1)]
        return {k: deep_py_raw(v[k]) for k in keys}
    return v
