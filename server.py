"""Addon preview: serves the page and runs the addon behind it. Local machine only."""
import base64
import gc
import json
import os
import re
import sys
import threading
import time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from urllib.parse import parse_qs, unquote, urlparse

import saver
import settings
import windows
from assets import DATA, HERE, Assets
from host import Session, to_lua, to_py

CFG = ASSETS = ADDONS = None


def store():
    """Where edits and backups go. Each version of the game has its own copy of an addon, so its own folder."""
    version = CFG["version"] if CFG else settings.FIRST
    return DATA if version == settings.FIRST else os.path.join(DATA, "versions", version)


class App:
    """The one running session. Lua isn't thread-safe, so everything goes through the lock."""

    def __init__(self):
        self.lock = threading.RLock()
        self.gen = int(time.time())
        self.addon, self.look = "", "default"
        self.extras, self.dim = {}, False       # {addon: what it's shown with}, and whether the rest is faded
        self.session = self.error = None
        self.opened, self.files, self.checked, self.last, self.scene = False, {}, 0, time.time(), "[]"
        self.plan = None
        self.loading = "Starting..."        # shown on the page; "setup" asks for the settings first
        self.open_edits()

    def start(self, version=None):
        """Reads the config and one version's files. Slow the first time, so the page is served meanwhile."""
        global CFG, ASSETS, ADDONS
        try:
            cfg = settings.load(version)
            if not cfg:
                self.loading = "setup"
                return
            self.loading = "Reading %s's files. The first time takes up to a minute." % cfg["label"]
            assets = Assets(cfg["game_dir"], cfg["product"], cfg["flavor_dir"])
            with self.lock:
                self.stop_plan()
                self.save_edits()
                self.session = None
                CFG, ASSETS, ADDONS = cfg, assets, os.path.join(assets.flavor, "Interface", "AddOns")
                self.addon, self.look = cfg.get("addon") or "", cfg.get("look") or "default"
                self.extras, self.dim = cfg["with"], cfg["dim"]
                if not self.addon or not assets.game.toc(ADDONS, self.addon):
                    self.addon = settings.first_addon(ADDONS, assets.game) or ""
                self.open_edits()
                self.loading = "Starting " + self.addon + "..."
                self.reload()
                self.loading = None
        except Exception as e:
            print("start:", type(e).__name__, e, file=sys.stderr)
            self.loading = "Couldn't read the game's files: %s" % e

    def switch(self, version):
        """Opens another version of the game, in the background."""
        def run(before=CFG and CFG["version"]):
            self.start(version)
            if not self.loading:
                self.remember()
            elif before and before != version:      # back to where you were, saying why
                why = self.loading
                self.start(before)
                self.error = why
        self.loading = "Starting..."
        threading.Thread(target=run, daemon=True).start()

    def remember(self):
        settings.remember(CFG["version"], self.addon, self.look, self.extras, self.dim)

    # -- edits ----------------------------------------------------------
    # The page's changes to the addon's windows. Kept beside the app, never in the addon.
    def edits_file(self):
        return os.path.join(store(), "edits", self.addon + ".json")

    def open_edits(self):
        self.doc, self.undo, self.redo, self.stroke, self.original, self.unsaved = [], [], [], None, False, 0
        try:
            if not self.addon:
                return
            with open(self.edits_file(), encoding="utf-8") as f:
                doc = json.load(f)
            self.doc = [e for e in doc if isinstance(e, dict) and isinstance(e.get("path"), str)]
        except FileNotFoundError:
            pass
        except (OSError, ValueError, TypeError) as e:
            print("edits not read:", e, file=sys.stderr)

    def save_edits(self):
        if not self.unsaved:
            return
        self.unsaved = 0
        path = self.edits_file()
        os.makedirs(os.path.dirname(path), exist_ok=True)
        with open(path + ".new", "w", encoding="utf-8") as f:
            json.dump(self.doc, f, ensure_ascii=False, indent=1)
        os.replace(path + ".new", path)

    def edit(self, b):
        """One change. Messages with the same `stroke` (a drag, typing in one field) are one undo step,
        and each carries the whole distance from where the stroke began."""
        s, op = self.session, b["op"]
        if op == "original":
            self.original = bool(b["on"])
            s.set_edits([] if self.original else self.doc)
            return self.edit_state(b)
        if op in ("undo", "redo"):
            come, go = (self.undo, self.redo) if op == "undo" else (self.redo, self.undo)
            if come:
                go.append(json.dumps(self.doc))
                self.doc = json.loads(come.pop())
            self.stroke = None
        else:
            going = b.get("stroke") is not None and b["stroke"] == self.stroke
            before = json.loads(self.undo[-1]) if going else self.doc
            old = json.dumps(before)
            s.set_edits(before)
            if op == "rect":
                s.E.EditRect(b["id"], b["all"], b["dl"], b["dt"], b["dr"], b["db"])
            elif op == "set":
                v = b["value"]
                s.E.EditSet(b["id"], b["all"], b["key"], s.rt.table_from(v) if isinstance(v, list) else to_lua(v) if isinstance(v, str) else v)
            elif op == "reset":
                s.E.EditReset(b["id"], b["key"])
            if op in ("rect", "set", "reset"):
                self.doc = s.edits()
            elif op == "clear":
                self.doc = []
            elif op == "revert":
                doc = json.loads(old)
                for e in doc:
                    if e["path"] == b["path"] and bool(e.get("all")) == b["all"]:
                        if b.get("key", "").startswith("p:"):
                            e.get("p", {}).pop(b["key"][2:], None)
                        elif b.get("key"):
                            e.pop(b["key"], None)
                        else:
                            e.clear()
                self.doc = [e for e in doc if e]
            if not going:
                self.stroke = None
                if json.dumps(self.doc) != old or b.get("stroke") is not None:
                    self.undo = self.undo[-199:] + [old]
                    self.redo = []
                    self.stroke = b.get("stroke")
        self.original = False
        s.set_edits(self.doc)
        self.doc = s.edits()
        self.unsaved = time.time()
        return self.edit_state(b)

    def edit_state(self, b=None):
        s = self.session
        # A drag that ended where it began isn't a step.
        if self.stroke is None and self.undo and json.loads(self.undo[-1]) == self.doc:
            self.undo.pop()
        out = {"undo": len(self.undo), "redo": len(self.redo), "original": self.original, "changes": json.loads(to_py(s.E.Changes())) if s else []}
        _, last = saver.last_save(store(), self.addon) if self.addon else (None, None)
        out["saved"] = last and {"changes": last["changes"], "files": last["files"]}
        if s and b and b.get("sel"):
            out["sel"] = json.loads(to_py(s.E.Describe(b["sel"])))
        return out

    # -- saving into the addon ---------------------------------------------
    def plan_save(self):
        """Starts working out what saving would change. Nothing is written."""
        self.stop_plan()
        if self.original:
            self.original = False
            self.session.set_edits(self.doc)
        self.plan = saver.Plan(ASSETS, CFG, self.addon, self.look, self.doc, self.session.history, self.extras.get(self.addon, ()))
        threading.Thread(target=self.plan.run, daemon=True).start()

    def stop_plan(self):
        if self.plan:
            self.plan.stop = True
            self.plan = None

    def write_plan(self, chosen):
        plan = self.plan
        if not plan or not plan.ready or plan.addon != self.addon or plan.doc != self.doc:
            raise ValueError("The window has changed since these changes were checked. Press Save again.")
        history = self.session.history
        self.doc, files = plan.write(chosen, store())
        self.after_save(history)
        self.stop_plan()
        return files

    def undo_save(self):
        history = self.session.history if self.session else []
        self.doc = saver.undo_save(store(), self.addon, ADDONS, self.doc)
        self.after_save(history)

    def after_save(self, history):
        """The steps in the undo list were made on the old code, so they go."""
        self.undo, self.redo, self.stroke, self.unsaved = [], [], None, time.time()
        self.save_edits()
        self.reload()
        if self.session and any(e[0] == "slash" for e in history):
            self.session.replay(history)        # back to the same tab
            self.opened = True

    def stamps(self):
        out = {}
        for root, dirs, files in os.walk(os.path.join(ADDONS, self.addon)):
            dirs[:] = [d for d in dirs if d not in (".git", "tools")]
            for f in files:
                if f.lower().endswith((".lua", ".xml", ".toc", ".tga", ".blp", ".ttf")):
                    p = os.path.join(root, f)
                    try:
                        out[p] = os.path.getmtime(p)
                    except OSError:
                        pass
        return out

    def reload(self):
        with self.lock:
            self.gen += 1
            self.opened = False
            self.files = self.stamps()
            self.checked = self.last = time.time()
            ASSETS.drop_addon_images()
            self.scene = "[]"
            self.session = None
            gc.collect()        # the old one is a web of Lua and Python references: hundreds of MB that wouldn't go by itself
            try:
                self.session = Session(ASSETS, CFG, self.addon, self.look, extras=self.extras.get(self.addon, ()))
                self.set_dim(self.dim)
                self.error = None
                if self.doc and not self.original:
                    self.session.set_edits(self.doc)
            except Exception as e:      # shown on the page
                self.session, self.error = None, "%s: %s" % (type(e).__name__, e)
                print(self.error, file=sys.stderr)

    def set_dim(self, on):
        self.dim = on
        if self.session:
            self.session.E.dim = 0.3 if on else None

    def info(self):
        s = self.session
        if self.loading:
            return {"gen": self.gen, "loading": self.loading}
        cmds, slashes = s.commands() if s else ([], [])
        return {"gen": self.gen, "opened": self.opened, "addon": self.addon, "look": self.look, "fonts": self.fonts(), "edits": self.edit_state(), "error": self.error, "with": dict(windows.choices(ADDONS, self.addon, ASSETS.game), chosen=self.extras.get(self.addon, []), dim=self.dim), "commands": cmds, "slashes": slashes,
                "screen": [768 * CFG["screen"][0] / CFG["screen"][1], 768], "physical": CFG["screen"],
                "addons": settings.addon_names(ADDONS, ASSETS.game), "version": CFG["version"],
                "versions": [{k: v[k] for k in ("id", "label", "ready")} for v in CFG["versions"]]}

    def fonts(self):
        out = {}
        used = list(self.session.text.fonts) if self.session else []
        for p in ["Fonts\\FRIZQT__.TTF", "Fonts\\ARIALN.TTF", "Fonts\\MORPHEUS.TTF", "Fonts\\SKURRI.TTF"] + [to_py(p) for p in used]:
            out.setdefault(p.replace("/", "\\").upper(), p)
        return sorted((p for p in out.values() if ASSETS.font_bytes(p)), key=lambda p: p.replace("/", "\\").split("\\")[-1].upper())

    def tick(self, body):
        if self.loading:
            return {"gen": 0, "loading": self.loading}
        with self.lock:
            now = time.time()
            if now - self.checked > 1:
                ASSETS.release()
            if self.unsaved and now - self.unsaved > 0.5:
                self.save_edits()
            if now - self.checked > 1:
                self.checked = now
                if self.stamps() != self.files:
                    self.reload()
            out = {"gen": self.gen}
            s = self.session
            if not s or body.get("gen") != self.gen:
                return out
            dt = min(0.25, max(0.001, now - self.last))
            self.last = now
            if body.get("full"):
                s.E.Paint()
            self.opened = self.opened or any(e[0] == "slash" for e in body.get("events", ()))
            js = s.tick(dt, body.get("events", ()))
            if js:
                self.scene = to_py(js)
                out["scene"] = "@"
                out["main"] = json.loads(s.E.MainRect())
            logs = s.take_logs()
            if any(k == "reload" for k, _ in logs):
                self.reload()
                return {"gen": self.gen}
            if logs:
                out["logs"] = logs
            text = json.dumps(out)
            return text.replace('"@"', self.scene, 1) if js else text


APP = App()
TYPES = {".html": "text/html; charset=utf-8", ".js": "text/javascript; charset=utf-8", ".css": "text/css; charset=utf-8"}


class Handler(BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"

    def log_message(self, *a):
        pass

    def send(self, body, kind="application/json", code=200, cache=False, size=None):
        if not isinstance(body, bytes):
            body = (body if isinstance(body, str) else json.dumps(body)).encode("utf-8")
        self.send_response(code)
        self.send_header("Content-Type", kind)
        self.send_header("Content-Length", str(len(body)))
        if size:
            self.send_header("X-Size", "%g,%g" % size)
        self.send_header("Cache-Control", "max-age=3600" if cache else "no-store")
        self.end_headers()
        self.wfile.write(body)

    def allowed(self):      # only this machine's own page may talk to it
        host = (self.headers.get("Host") or "").split(":")[0]
        origin = self.headers.get("Origin")
        return host in ("localhost", "127.0.0.1") and (not origin or urlparse(origin).hostname in ("localhost", "127.0.0.1"))

    def do_GET(self):
        if not self.allowed():
            return self.send("no", "text/plain", 403)
        u = urlparse(self.path)
        q = {k: v[0] for k, v in parse_qs(u.query).items()}
        try:
            if u.path == "/tex":
                png = ASSETS.png(q["k"])
                a = ASSETS.atlas(q["k"][1:]) if q["k"][0] == "t" else None
                return self.send(png, "image/png", cache=True, size=a and a[:2]) if png else self.send("no such texture", "text/plain", 404)
            if u.path == "/font":
                data = ASSETS.font_bytes(q["p"])
                return self.send(data, "font/ttf", cache=True) if data else self.send("no such font", "text/plain", 404)
            if u.path == "/info":
                if APP.loading:
                    return self.send({"gen": APP.gen, "loading": APP.loading})
                with APP.lock:
                    return self.send(APP.info())
            if u.path == "/save":
                plan = APP.plan
                return self.send(plan.state() if plan else {"error": "Nothing is being saved."})
            if u.path == "/settings":
                now = None if q.get("game") else settings.load(CFG and CFG["version"])
                return self.send({"found": settings.detect(q.get("game"), now and now["version"]), "now": now})
            name = "index.html" if u.path == "/" else unquote(u.path[1:])
            if re.fullmatch(r"[\w.-]+", name) and os.path.isfile(os.path.join(HERE, "web", name)):
                with open(os.path.join(HERE, "web", name), "rb") as f:
                    return self.send(f.read(), TYPES.get(os.path.splitext(name)[1], "application/octet-stream"))
            self.send("not found", "text/plain", 404)
        except (ConnectionError, BrokenPipeError):
            pass
        except Exception as e:
            print(self.path, type(e).__name__, e, file=sys.stderr)
            self.send(str(e), "text/plain", 500)

    def do_POST(self):
        if not self.allowed():
            return self.send("no", "text/plain", 403)
        body = json.loads(self.rfile.read(int(self.headers.get("Content-Length") or 0)) or b"{}")
        path = urlparse(self.path).path
        try:
            if path == "/shot":         # the canvas as a picture, for comparing with the game
                raw = base64.b64decode(body["png"].split(",", 1)[1])
                if raw[:8] != b"\x89PNG\r\n\x1a\n":
                    return self.send("not a png", "text/plain", 400)
                os.makedirs(os.path.join(DATA, "cache", "shots"), exist_ok=True)
                out = os.path.join(DATA, "cache", "shots", re.sub(r"[^\w-]", "_", body.get("name", "shot"))[:40] + ".png")
                with open(out, "wb") as f:
                    f.write(raw)
                return self.send({"file": out})
            if path == "/tick":
                return self.send(APP.tick(body))
            if path == "/settings":
                version = CFG and CFG["version"]
                error = settings.save({**body, "version": version})
                if not error:
                    APP.switch(version)
                return self.send({"error": error})
            if APP.loading:
                return self.send("null")
            with APP.lock:
                s = APP.session
                if path == "/load":
                    if body.get("version") and body["version"] != CFG["version"]:
                        if any(v["ready"] and v["id"] == body["version"] for v in CFG["versions"]):
                            APP.switch(body["version"])
                        return self.send(APP.info())
                    if body.get("addon") in APP.info()["addons"] and body["addon"] != APP.addon:
                        APP.save_edits()
                        APP.addon = body["addon"]
                        APP.open_edits()
                    if body.get("look"):
                        APP.look = body["look"]
                    if isinstance(body.get("with"), list):
                        APP.extras[APP.addon] = [x for x in body["with"] if isinstance(x, str)]
                    APP.remember()
                    APP.reload()
                    return self.send(APP.info())
                if not s:
                    return self.send("null")
                if path == "/dim":
                    APP.set_dim(bool(body["on"]))
                    s.E.Paint()
                    APP.remember()
                    return self.send({})
                if path == "/save":
                    try:
                        if body["op"] == "plan":
                            APP.plan_save()
                        elif body["op"] == "stop":
                            APP.stop_plan()
                        elif body["op"] == "write":
                            return self.send({"files": APP.write_plan(body["items"])})
                        elif body["op"] == "undo":
                            APP.undo_save()
                    except (ValueError, OSError) as e:
                        return self.send({"error": str(e)})
                    return self.send({})
                if path == "/tree":
                    return self.send(to_py(s.E.Tree()))
                if path == "/pick":
                    return self.send(to_py(s.E.PickAt(body["x"], body["y"], bool(body.get("whole")))))
                if path == "/edit":
                    return self.send(APP.edit(body))
                if path == "/changes":
                    return self.send(APP.edit_state())
                if path == "/describe":
                    return self.send(to_py(s.E.Describe(body["id"])))
            self.send("not found", "text/plain", 404)
        except (ConnectionError, BrokenPipeError):
            pass
        except Exception as e:
            print(path, type(e).__name__, e, file=sys.stderr)
            self.send({"error": str(e)}, code=500)


def follow_parent():
    """The app holds our stdin open; when it goes away, so do we."""
    try:
        while sys.stdin.buffer.read(1):
            pass
    finally:
        with APP.lock:
            APP.save_edits()
        os._exit(0)


if __name__ == "__main__":
    port = int(os.environ.get("ADDONPREVIEW_PORT") or (settings.load() or {}).get("port") or 8460)
    if "--any-port" in sys.argv:
        port = 0
    threading.Thread(target=APP.start, daemon=True).start()
    if "--child" in sys.argv:
        threading.Thread(target=follow_parent, daemon=True).start()
    server = ThreadingHTTPServer(("127.0.0.1", port), Handler)
    print("Addon preview on http://localhost:%d" % server.server_port, flush=True)
    try:
        server.serve_forever()
    finally:
        APP.save_edits()
