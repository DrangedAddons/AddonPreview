"""Unpacks Blizzard's UI source (the .toc/.lua/.xml files) from the local install into cache/blizz."""
import os
import re

from casc import path_hash


def dump(store, out, game):
    def get(path):
        fdid = store.by_hash.get(path_hash(path))
        return store.read(fdid) if fdid else None

    def save(path, data):
        dest = os.path.join(out, path.replace("\\", "/"))
        os.makedirs(os.path.dirname(dest), exist_ok=True)
        with open(dest, "wb") as f:
            f.write(data)

    done, missing = set(), []

    def fetch(path):
        path = os.path.normpath(path.replace("\\", "/")).replace("\\", "/")
        if path.lower() in done:
            return
        done.add(path.lower())
        data = get(path)
        if data is None:
            missing.append(path)
            return
        save(path, data)
        if path.lower().endswith(".xml"):
            text = data.decode("utf-8-sig", "replace")
            for ref in re.findall(r'<(?:Script|Include)\s+file="([^"]+)"', text):
                base = os.path.dirname(path)
                full = os.path.normpath(os.path.join(base, ref.replace("\\", "/"))).replace("\\", "/")
                if get(full) is None and get(ref) is not None:
                    full = ref
                fetch(full)

    tocs = get("Interface/ui-toc-list.txt").decode("utf-8-sig").split()
    for toc in tocs:
        data = get(toc)
        if data is None:
            missing.append(toc)
            continue
        save(toc, data)
        base = os.path.dirname(toc.replace("\\", "/"))
        for line in data.decode("utf-8-sig", "replace").splitlines():
            line = re.sub(r"\s*\[(?!Family\]|Game\]|TextLocale\]).*?\]", "", line.split("#")[0]).strip()
            if not line:
                continue
            line = game.fill(line)
            fetch(base + "/" + line)
    return len(done) - len(missing), missing

