"""Packs the preview engine and its own private Python into app/payload.zip, which the app carries.
Python comes from the installation running this script; nothing is downloaded.
    python tools/build_payload.py"""
import os
import sys
import zipfile

HERE = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
OUT = os.path.join(HERE, "app", "payload.zip")
PY = sys.base_prefix
SITE = os.path.join(PY, "Lib", "site-packages")
SKIP_LIB = {"site-packages", "test", "idlelib", "tkinter", "turtledemo", "ensurepip", "lib2to3", "__pycache__", "pydoc_data", "venv", "sqlite3", "unittest"}
SKIP_DLL = ("tcl", "tk", "_tk", "sqlite", "_sqlite", "_test", "libcrypto", "libssl", "_ssl", "_hashlib", "_ctypes_test", "py.ico", "pyc.ico", "pyd.ico", "pythonw")
APP = ["assets.py", "casc.py", "db2.py", "dump_blizz.py", "flavors.py", "host.py", "luasource.py", "saver.py", "server.py", "settings.py", "standin.py", "textlayout.py", "trades.py", "windows.py"]


def walk(root, skip=()):
    for d, dirs, files in os.walk(root):
        dirs[:] = sorted(x for x in dirs if x not in skip and x != "__pycache__")
        for f in sorted(files):
            yield os.path.join(d, f)


def main():
    tag = "python%d%d" % sys.version_info[:2]
    entries = [(os.path.join(PY, f), "python/" + f) for f in ("python.exe", tag + ".dll", "python3.dll", "vcruntime140.dll", "vcruntime140_1.dll", "LICENSE.txt")]
    entries += [(p, "python/Lib/" + os.path.relpath(p, os.path.join(PY, "Lib"))) for p in walk(os.path.join(PY, "Lib"), SKIP_LIB)]
    entries += [(p, "python/DLLs/" + os.path.basename(p)) for p in walk(os.path.join(PY, "DLLs")) if not os.path.basename(p).lower().startswith(SKIP_DLL)]
    for p in walk(os.path.join(SITE, "PIL")):
        if not os.path.basename(p).startswith(("_avif", "_imagingtk")) and p.endswith((".py", ".pyd")):
            entries.append((p, "python/Lib/site-packages/" + os.path.relpath(p, SITE)))
    for f in os.listdir(os.path.join(SITE, "lupa")):
        if f in ("__init__.py", "version.py") or f.startswith("lua51.") and f.endswith(".pyd"):
            entries.append((os.path.join(SITE, "lupa", f), "python/Lib/site-packages/lupa/" + f))
    for d in sorted(os.listdir(SITE)):       # their licences travel with them
        if d.lower().startswith(("pillow-", "lupa-")) and d.endswith(".dist-info"):
            for p in walk(os.path.join(SITE, d)):
                if "licen" in p.lower() or "copying" in p.lower():
                    entries.append((p, "licenses/%s-%s" % (d.split("-")[0].lower(), os.path.basename(p))))
    entries += [(os.path.join(HERE, f), "engine/" + f) for f in APP]
    for d in ("engine", "web", "profiles"):
        entries += [(p, "engine/" + os.path.relpath(p, HERE)) for p in walk(os.path.join(HERE, d)) if os.path.basename(p) != "dev.js"]
    entries.append((os.path.join(HERE, "app", "lib", "WebView2Loader.dll"), "WebView2Loader.dll"))
    entries.append((os.path.join(HERE, "app", "lib", "LICENSE-WebView2.txt"), "licenses/webview2-LICENSE.txt"))
    with zipfile.ZipFile(OUT, "w", zipfile.ZIP_DEFLATED, compresslevel=9) as z:
        for src, name in entries:
            info = zipfile.ZipInfo(name.replace("\\", "/"), (2020, 1, 1, 0, 0, 0))        # same input, same zip
            info.compress_type = zipfile.ZIP_DEFLATED
            with open(src, "rb") as f:
                z.writestr(info, f.read())
        z.writestr(zipfile.ZipInfo("python/%s._pth" % tag, (2020, 1, 1, 0, 0, 0)), "Lib\nDLLs\nLib\\site-packages\n..\\engine\n")      # only these folders, whatever else is on the PC
    print("%d files, %.1f MB" % (len(entries) + 1, os.path.getsize(OUT) / 1e6))


if __name__ == "__main__":
    main()
