"""Measures and wraps text the way a FontString does: colour codes, inline textures,
word wrap, truncation. Sizes are in the string's own units; the browser scales them."""
import functools
import io
import json
import math
import re

from PIL import ImageFont

EM = 1000       # measured at this size, then scaled
TOKEN = re.compile(
    r"\|c([0-9a-fA-F]{8})|\|cn([A-Za-z0-9_]+):|(\|r)|\|T(.*?)\|t|\|A(.*?)\|a|\|H(.*?)\|h|(\|h)|(\|n|\r\n|\n)|(\|\|)|\|K.*?\|k")

PLURAL = re.compile(r"(\d+)([^\d|]*)\|4([^:;|]*):([^;|]*);")      # "3 |4Day:Days;"


class TextLayout:
    def __init__(self, assets, named_color):
        self.assets = assets
        self.named_color = named_color      # name -> "rrggbb"
        self.fonts = {}
        self.layout = functools.lru_cache(maxsize=20000)(self._layout)
        self.width = functools.lru_cache(maxsize=60000)(self._width)

    def font(self, path):
        f = self.fonts.get(path)
        if f is None:
            raw = self.assets.font_bytes(path) or self.assets.font_bytes("Fonts\\FRIZQT__.TTF")
            f = self.fonts[path] = ImageFont.truetype(io.BytesIO(raw), EM, layout_engine=ImageFont.Layout.BASIC)
        return f

    def _width(self, path, size, text, ppu):
        """ppu: screen pixels per unit. The client draws a font at a whole pixel size and rounds
        every letter's advance up to a whole pixel, so width depends on the scale. No kerning.
        (Fitted to 13 strings of a real screenshot: 0.13 px mean error, 0.5 px worst.)"""
        f = self.font(path)
        px = max(1, math.floor(size * ppu + 0.5))
        return sum(math.ceil(f.getlength(c) * px / EM - 1e-6) for c in text) / ppu

    def tokens(self, text, size):
        """[(kind, value, colour)]: t = text, i = inline image (key, w, h, ox, oy, uv, tint), n = line break"""
        if "|4" in text:
            text = PLURAL.sub(lambda m: m[1] + m[2] + (m[3] if int(m[1]) == 1 else m[4]), text)
        out, stack, pos = [], [], 0

        def add(s):
            if s:
                out.append(("t", s, stack[-1] if stack else None))

        for m in TOKEN.finditer(text):
            add(text[pos:m.start()])
            pos = m.end()
            if m.group(1):
                stack.append(m.group(1)[2:].lower())
            elif m.group(2):
                stack.append(self.named_color(m.group(2)) or "ffffff")
            elif m.group(3):
                if stack:
                    stack.pop()
            elif m.group(4) is not None or m.group(5) is not None:
                out.append(("i", self._image(m.group(4), m.group(5), size), None))
            elif m.group(8):
                out.append(("n", None, None))
            elif m.group(9):
                add("|")
        add(text[pos:])
        return out

    def _image(self, tex, atlas, size):
        parts = (tex if tex is not None else atlas).split(":")

        def num(i, d=0.0):
            try:
                return float(parts[i]) if parts[i] != "" else d
            except (IndexError, ValueError):
                return d

        h = num(1)
        w = num(2, h) if len(parts) > 2 else h
        if atlas is not None:
            a = self.assets.atlas(parts[0])
            key = "t" + parts[0] if a else None
            if a and not h:
                h, w = size, size * a[0] / max(a[1], 1)
            uv = (0, 1, 0, 1)
        else:
            key = self.assets.texture_key(parts[0])
            h = h or size
            w = w or h
            tw, th = num(5), num(6)
            uv = (num(7) / tw, num(8, tw) / tw, num(9) / th, num(10, th) / th) if tw and th else (0, 1, 0, 1)
        tint = "%02x%02x%02x" % tuple(int(num(i)) & 255 for i in (11, 12, 13)) if tex is not None and len(parts) > 13 else None
        return key, w, h, num(3), num(4), uv, tint

    def _layout(self, path, size, text, width, wrap, max_lines, spacing, justify, ppu):
        """width 0 = unlimited. Returns (json runs, text width, text height, line count, truncated, unwrapped width)."""
        toks = self.tokens(text, size)
        W = lambda s: self.width(path, size, s, ppu)
        lines, line, x, widest = [], [], 0.0, 0.0
        truncated = False
        natural = [0.0]
        for kind, v, _ in toks:
            if kind == "n":
                natural.append(0.0)
            else:
                natural[-1] += W(v) if kind == "t" else v[1]
        limit = width + 0.05 if width else None

        def flush():
            nonlocal line, x
            while line and line[-1][0] == "t" and line[-1][1].isspace() and len(lines) + 1 and limit and wrap:
                x -= line[-1][3]
                line.pop()
            lines.append((line, x))
            line, x = [], 0.0

        for kind, v, col in toks:
            if kind == "n":
                flush()
                continue
            if kind == "i":
                if limit and wrap and x + v[1] > limit and line:
                    flush()
                line.append(("i", v, col, v[1]))
                x += v[1]
                continue
            if not (limit and wrap):
                w = W(v)
                line.append(("t", v, col, w))
                x += w
                continue
            for word in re.findall(r"\s+|[^\s]+", v):
                w = W(word)
                if x + w > limit and not word.isspace():
                    if line:
                        flush()
                    while w > limit and len(word) > 1:      # one word wider than the box
                        n = len(word)
                        while n > 1 and W(word[:n]) > limit:
                            n -= 1
                        line.append(("t", word[:n], col, W(word[:n])))
                        x = line[-1][3]
                        flush()
                        word = word[n:]
                        w = W(word)
                line.append(("t", word, col, w))
                x += w
        lines.append((line, x))
        if max_lines and len(lines) > max_lines:
            lines = lines[:max_lines]
            truncated = True
        if limit:
            for i, (ln, lw) in enumerate(lines):
                last_cut = truncated and i == len(lines) - 1
                if lw > limit or last_cut:
                    truncated = True
                    lines[i] = self._ellipsis(ln, limit, W)
        widest = max([lw for _, lw in lines] or [0])
        box = width or widest
        runs = []
        for i, (ln, lw) in enumerate(lines):
            x = 0 if justify == "LEFT" else box - lw if justify == "RIGHT" else (box - lw) / 2
            y = i * (size + spacing)
            merged = []
            for kind, v, col, w in ln:
                if kind == "t" and merged and merged[-1][0] == "t" and merged[-1][2] == col:
                    merged[-1] = ("t", merged[-1][1] + v, col, merged[-1][3] + w)
                else:
                    merged.append((kind, v, col, w))
            for kind, v, col, w in merged:
                if kind == "t":
                    if not v.isspace():
                        runs.append([round(x, 3), round(y, 3), v, col, round(w, 3)])
                elif v[0]:
                    runs.append([round(x + v[3], 3), round(y + (size - v[2]) / 2 - v[4], 3), None, v[6],
                                 round(v[1], 3), round(v[2], 3), v[0], v[5]])
                x += w
        height = len(lines) * size + (len(lines) - 1) * spacing
        return json.dumps(runs, separators=(",", ":")), widest, height, len(lines), truncated, max(natural)

    def _ellipsis(self, ln, limit, W):
        dots = W("...")
        out, x = [], 0.0
        for kind, v, col, w in ln:
            if x + w + dots <= limit:
                out.append((kind, v, col, w))
                x += w
                continue
            if kind == "t":
                n = len(v)
                while n > 0 and x + W(v[:n]) + dots > limit:
                    n -= 1
                if n:
                    out.append(("t", v[:n], col, W(v[:n])))
                    x += W(v[:n])
                out.append(("t", "...", col, dots))
            else:
                out.append(("t", "...", col, dots))
            return out, x + dots
        out.append(("t", "...", None, dots))
        return out, x + dots
