"""Just enough of Lua's grammar to find a call on a line and change one of its arguments.
Text is latin-1 (one character per byte), the way the addon's files are read."""
import re

TOKEN = re.compile(r"""(?P<space>\s+)|(?P<comment>--\[(?P<c>=*)\[.*?\](?P=c)\]|--[^\n]*)|(?P<str>"(?:\\.|[^"\\])*"|'(?:\\.|[^'\\])*'|\[(?P<s>=*)\[.*?\](?P=s)\])
|(?P<num>0[xX][0-9a-fA-F]+|(?:\d+\.?\d*|\.\d+)(?:[eE][+-]?\d+)?)|(?P<name>[A-Za-z_]\w*)|(?P<op>\.\.\.|\.\.|==|~=|<=|>=|.)""", re.S | re.X)
KEYWORDS = set("and break do else elseif end false for function if in local nil not or repeat return then true until while".split())
LOOSE = {"and", "or", "not", "==", "~=", "<", ">", "<=", ">=", ".."}


class Tok:
    __slots__ = ("kind", "text", "start", "end", "line")

    def __init__(self, kind, text, start, line):
        self.kind, self.text, self.start, self.end, self.line = kind, text, start, start + len(text), line


class Func:
    def __init__(self, name, params, colon, first):
        self.name, self.params, self.colon, self.first, self.last = name, params, colon, first, None
        self.is_local = False


class Call:
    """`recv` is where the called expression starts, `args` a list of (first, last+1) token ranges."""
    def __init__(self, src, start, open_, close, args):
        self.src, self.recv, self.open, self.close, self.args = src, start, open_, close, args
        prev = src.toks[open_ - 1]
        self.name = prev.text if prev.kind == "name" else None
        self.colon = open_ >= 2 and src.toks[open_ - 2].text == ":"

    def text(self, i):
        a, b = self.args[i]
        return self.src.text[self.src.toks[a].start:self.src.toks[b - 1].end]

    def toks(self, i):
        a, b = self.args[i]
        return self.src.toks[a:b]

    def span(self, i, j=None):
        return self.src.toks[self.args[i][0]].start, self.src.toks[self.args[i if j is None else j][1] - 1].end

    def many(self):
        """Could the last argument be several values?"""
        if not self.args:
            return False
        t = self.toks(len(self.args) - 1)
        return t[-1].text == "..." or (t[-1].text == ")" and t[0].text != "(")

    def receiver(self):
        """The object's expression in obj:Method(...), or None."""
        return self.src.text[self.src.toks[self.recv].start:self.src.toks[self.open - 2].start].strip() if self.colon else None


class Source:
    def __init__(self, text):
        self.text, self.toks = text, []
        line = 1
        for m in TOKEN.finditer(text):
            kind, t = m.lastgroup, m.group()
            kind = next(k for k in ("space", "comment", "str", "num", "name", "op") if m.group(k) is not None)
            if kind not in ("space", "comment"):
                if kind == "name" and t in KEYWORDS:
                    kind = "kw"
                self.toks.append(Tok(kind, t, m.start(), line + t.count("\n")))      # Lua counts a token at the line it ends on
            line += t.count("\n")
        self.pair, self.funcs = {}, []
        self._brackets()
        self._functions()

    def _brackets(self):
        stack = []
        for i, t in enumerate(self.toks):
            if t.kind != "op":
                continue
            if t.text in "([{":
                stack.append(i)
            elif t.text in ")]}" and stack:
                j = stack.pop()
                self.pair[i], self.pair[j] = j, i

    def _functions(self):
        stack, T = [], self.toks
        for i, t in enumerate(T):
            if t.kind != "kw":
                continue
            if t.text == "function":
                j, name, colon = i + 1, None, False
                while T[j].text != "(":
                    if T[j].kind == "name":
                        name, colon = T[j].text, T[j - 1].text == ":"
                    j += 1
                f = Func(name, [p.text for p in T[j + 1:self.pair[j]] if p.text != ","], colon, i)
                if name:
                    f.is_local = T[i - 1].text == "local" if i else False
                elif i > 1 and T[i - 1].text == "=" and T[i - 2].kind == "name":
                    f.name, f.is_local = T[i - 2].text, i > 2 and T[i - 3].text == "local"
                self.funcs.append(f)
                stack.append(f)
            elif t.text in ("if", "do", "repeat"):
                stack.append(None)
            elif t.text in ("end", "until") and stack:
                f = stack.pop()
                if f:
                    f.last = i

    def function_at(self, tok):
        best = None
        for f in self.funcs:
            if f.first < tok and (f.last is None or tok <= f.last) and (best is None or f.first > best.first):
                best = f
        return best

    def _chain_start(self, i):
        """The first token of the expression a.b[c](d):e that ends at token i."""
        T = self.toks
        while True:
            if T[i].text in (")", "]"):
                i = self.pair[i]
                if i and (T[i - 1].kind in ("name", "str") or T[i - 1].text in (")", "]")):
                    i -= 1
                    continue
                return i
            if i > 1 and T[i - 1].text in (".", ":"):
                i -= 2
                continue
            return i

    def call(self, open_):
        T, close = self.toks, self.pair.get(open_)
        if close is None or not open_ or not (T[open_ - 1].kind == "name" or T[open_ - 1].text in (")", "]")):
            return None
        start = self._chain_start(open_ - 1)
        if start and T[start - 1].text == "function":
            return None
        args, i, first, blocks = [], open_ + 1, open_ + 1, 0
        while i < close:
            t = T[i]
            if t.text in ("(", "[", "{") and t.kind == "op":
                i = self.pair[i]
            elif t.kind == "kw" and t.text in ("function", "if", "do", "repeat"):
                blocks += 1
            elif t.kind == "kw" and t.text in ("end", "until"):
                blocks -= 1
            elif t.text == "," and not blocks:
                args.append((first, i))
                first = i + 1
            i += 1
        if first < close:
            args.append((first, close))
        return Call(self, start, open_, close, args)

    def calls(self, line):
        found = (self.call(i) for i, t in enumerate(self.toks) if t.line == line and t.kind == "op" and t.text == "(")
        return [c for c in found if c]

    def fields(self, call, i, name):
        """Where `name = value` is in a {...} argument, as token ranges of the value."""
        T, (a, b), out = self.toks, call.args[i], []
        if T[a].text != "{" or self.pair.get(a) != b - 1:
            return out
        k = a + 1
        while k < b - 1:
            if T[k].text == name and T[k].kind == "name" and T[k + 1].text == "=" and T[k - 1].text in ("{", ",", ";"):
                j, blocks = k + 2, 0
                while j < b - 1 and (blocks or T[j].text not in (",", ";")):
                    if T[j].kind == "op" and T[j].text in "([{":
                        j = self.pair[j]
                    elif T[j].kind == "kw":
                        blocks += (T[j].text in ("function", "if", "do", "repeat")) - (T[j].text in ("end", "until"))
                    j += 1
                out.append((k + 2, j))
                k = j
            elif T[k].kind == "op" and T[k].text in "([{":
                k = self.pair[k]
            k += 1
        return out

    def assigned(self, call):
        """The variable a call's result goes into, when that is the whole statement: `local x = F()` -> "x"."""
        T, eq = self.toks, call.recv - 1
        if eq < 1 or T[eq].text != "=" or not (T[eq - 1].kind == "name" or T[eq - 1].text == "]"):
            return None
        first = self._chain_start(eq - 1)
        if first and (T[first - 1].text in (",", "{") or self._in_table(first)):
            return None
        after = T[call.close + 1] if call.close + 1 < len(T) else None
        if after and (after.kind == "op" and after.text not in (";",) or after.text in ("and", "or")):
            return None
        return self.text[T[first].start:T[eq - 1].end]

    def _in_table(self, i):
        depth = 0
        for j in range(i - 1, -1, -1):
            t = self.toks[j]
            if t.kind == "op" and t.text in ")]}":
                depth += 1
            elif t.kind == "op" and t.text in "([{":
                if depth == 0:
                    return t.text == "{"
                depth -= 1
            elif t.kind == "kw" and depth == 0 and t.text in ("function", "then", "do", "end", "local"):
                return False
        return False

    def whole_line(self, call):
        """Is the call a statement with its line(s) to itself?"""
        T, a, b = self.toks, call.recv, call.close
        if b + 1 < len(T) and T[b + 1].text == ";":
            b += 1
        return (a == 0 or T[a - 1].line < T[a].line and not (T[a - 1].kind == "op" and T[a - 1].text not in (")", "]", "}", ";", "...")) and T[a - 1].text not in ("and", "or", "not", "return")) \
            and (b + 1 == len(T) or T[b + 1].line > T[b].line and T[b + 1].text not in (".", ":", "(", "[", ",", "and", "or"))

    def insert_after(self, call, code):
        """(start, end, text) putting `code` on its own line after the call's statement."""
        T, last = self.toks, call.close
        if last + 1 < len(T) and T[last + 1].text == ";":
            last += 1
        end = self.text.find("\n", T[last].end)
        if last + 1 < len(T) and (end < 0 or T[last + 1].start < end):
            return T[last].end, T[last].end, " " + code
        begin = self.text.rfind("\n", 0, T[call.recv].start) + 1
        indent = re.match(r"[ \t]*", self.text[begin:]).group()
        nl = "\r\n" if "\r\n" in self.text else "\n"
        if end < 0:
            return len(self.text), len(self.text), nl + indent + code
        if self.text[end - 1] == "\r":
            end -= 1
        return end, end, nl + indent + code

    def line_of(self, pos):
        return self.text.count("\n", 0, pos) + 1


def number(toks):
    """The value of a plain number argument, or None."""
    neg = len(toks) == 2 and toks[0].text == "-"
    if (len(toks) == 1 or neg) and toks[-1].kind == "num":
        t = toks[-1].text
        v = float(int(t, 16)) if t[:2].lower() == "0x" else float(t)
        return -v if neg else v
    return None


def show(v, digits=2):
    s = ("%.*f" % (digits, v)).rstrip("0").rstrip(".")
    return "0" if s in ("-0", "") else s


def shifted(text, toks, d):
    """An expression's text with `d` added, folded into a number it already ends with."""
    if any(t.text in LOOSE for t in toks if t.kind in ("op", "kw")):
        return "(%s) %s %s" % (text, "+" if d > 0 else "-", show(abs(d)))
    if len(toks) > 2 and toks[-1].kind == "num" and toks[-2].text in ("+", "-") and (toks[-3].kind in ("name", "num") or toks[-3].text in (")", "]")):
        v = number(toks[-1:]) * (1 if toks[-2].text == "+" else -1) + d
        head = text[:toks[-2].start - toks[0].start].rstrip()
        return head if abs(v) < 1e-6 else "%s %s %s" % (head, "+" if v > 0 else "-", show(abs(v)))
    return "%s %s %s" % (text, "+" if d > 0 else "-", show(abs(d)))


ESC = {"n": "\n", "t": "\t", "r": "\r", "a": "\a", "b": "\b", "f": "\f", "v": "\v"}


def unquote(t):
    if t[0] == "[":
        n = t.index("[", 1) + 1
        return re.sub(r"^\r?\n", "", t[n:-n])
    return re.sub(r"\\(\d{1,3}|\r?\n|.)", lambda m: chr(int(m[1]) & 255) if m[1].isdigit() else ESC.get(m[1], m[1]), t[1:-1], flags=re.S)


def quote(v, like='"'):
    q = "'" if like[:1] == "'" else '"'
    return q + v.replace("\\", "\\\\").replace(q, "\\" + q).replace("\r", "").replace("\n", "\\n") + q


def patch(text, edits):
    """`edits` are (start, end, new) in the original text; they must not overlap."""
    out, at = [], 0
    for a, b, new in sorted(edits, key=lambda e: (e[0], e[1])):
        if a < at:
            raise ValueError("two changes to the same code")
        out += [text[at:a], new]
        at = b
    return "".join(out + [text[at:]])
