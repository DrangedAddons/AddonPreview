"""Reads files out of a local World of Warcraft install (the CASC store in Data/).

Started as OST's tools/casc.py. Adds lookup by path hash, and keeps the readable
parts of a file that has encrypted blocks. No downloads; a file the launcher hasn't fetched yet
reads as None.

    store = Casc(r"D:\\Games\\World of Warcraft", "wowf")
    store.version            -> "1.60.1.71139"
    store.root               -> {fileDataID: content key}
    store.read(fileDataID)   -> bytes or None
"""
import csv
import os
import struct
import zlib


class Casc:
    def __init__(self, game_dir, product):
        self.dir = game_dir
        self.data = os.path.join(game_dir, "Data", "data")
        self.buckets = {}
        self.handles = {}
        self.by_hash = {}           # lookup3 path hash -> file ID (files that carry one)
        info = self._build_info(product)
        self.version = info["Version"]
        config = self._config(info["Build Key"])
        enc_ekey = bytes.fromhex(config["encoding"].split()[1])
        self.encoding = self._parse_encoding(self._read_ekey(enc_ekey))
        root_ckey = bytes.fromhex(config["root"].split()[0])
        self.root = self._parse_root(self._read_ckey(root_ckey))

    # -- install files -------------------------------------------------
    def _build_info(self, product):
        with open(os.path.join(self.dir, ".build.info"), newline="") as f:
            rows = list(csv.reader(f, delimiter="|"))
        names = [c.split("!")[0] for c in rows[0]]
        for row in rows[1:]:
            d = dict(zip(names, row))
            if d.get("Product") == product:
                return d
        raise SystemExit("product %s is not installed in %s" % (product, self.dir))

    def _config(self, key):
        path = os.path.join(self.dir, "Data", "config", key[0:2], key[2:4], key)
        out = {}
        with open(path) as f:
            for line in f:
                if "=" in line:
                    k, v = line.split("=", 1)
                    out[k.strip()] = v.strip()
        return out

    # -- index: 9-byte encoded-key prefix -> (archive, offset, size) ----
    def _bucket(self, key9):
        i = 0
        for b in key9:
            i ^= b
        return (i & 0xF) ^ (i >> 4)

    def _load_bucket(self, n):
        best = None
        for name in os.listdir(self.data):
            if name.endswith(".idx") and int(name[0:2], 16) == n:
                if best is None or int(name[2:10], 16) > int(best[2:10], 16):
                    best = name
        table = {}
        with open(os.path.join(self.data, best), "rb") as f:
            raw = f.read()
        header_size = struct.unpack_from("<I", raw, 0)[0]
        _, _, _, size_len, offset_len, key_len, offset_bits = struct.unpack_from("<HBBBBBB", raw, 8)
        pos = (8 + header_size + 0x0F) & ~0x0F
        entries_size = struct.unpack_from("<I", raw, pos)[0]
        pos += 8
        step = key_len + offset_len + size_len
        for at in range(pos, pos + entries_size, step):
            key = raw[at:at + key_len]
            packed = int.from_bytes(raw[at + key_len:at + key_len + offset_len], "big")
            size = int.from_bytes(raw[at + key_len + offset_len:at + step], "little")
            if key not in table:
                table[key] = (packed >> offset_bits, packed & ((1 << offset_bits) - 1), size)
        self.buckets[n] = table
        return table

    def _locate(self, ekey):
        key9 = ekey[:9]
        n = self._bucket(key9)
        table = self.buckets.get(n) or self._load_bucket(n)
        return table.get(key9)

    # -- archives ------------------------------------------------------
    def _read_ekey(self, ekey):
        where = self._locate(ekey)
        if not where:
            return None
        archive, offset, size = where
        f = self.handles.get(archive)
        if f is None:
            f = self.handles[archive] = open(os.path.join(self.data, "data.%03d" % archive), "rb")
        f.seek(offset + 30)        # 30-byte record header in front of the BLTE data
        return self._blte(f.read(size - 30))

    def _blte(self, raw):
        if raw[:4] != b"BLTE":
            return None
        header_size = struct.unpack_from(">I", raw, 4)[0]
        if header_size == 0:
            return self._chunk(raw[8:])
        count = int.from_bytes(raw[9:12], "big")
        pos = header_size
        out = []
        for i in range(count):
            comp, plain = struct.unpack_from(">II", raw, 12 + i * 24)
            part = self._chunk(raw[pos:pos + comp])
            if part is None:
                part = bytes(plain)     # encrypted: zeros, so the readable parts stay in place
            out.append(part)
            pos += comp
        return b"".join(out)

    def _chunk(self, raw):
        mode = raw[:1]
        if mode == b"N":
            return raw[1:]
        if mode == b"Z":
            return zlib.decompress(raw[1:])
        return None                 # encrypted or nested: not needed here

    # -- encoding: content key -> encoded key --------------------------
    def _parse_encoding(self, raw):
        if raw[:2] != b"EN":
            raise SystemExit("could not read the encoding file")
        ckey_len, ekey_len = raw[3], raw[4]
        page_kb = struct.unpack_from(">H", raw, 5)[0]
        page_count = struct.unpack_from(">I", raw, 9)[0]
        espec = struct.unpack_from(">I", raw, 18)[0]
        pos = 22 + espec + page_count * (ckey_len + 16)
        page = page_kb * 1024
        table = {}
        for p in range(page_count):
            at = pos + p * page
            end = at + page
            while at + 6 + ckey_len <= end:
                keys = raw[at]
                if keys == 0:
                    break
                ckey = raw[at + 6:at + 6 + ckey_len]
                table[ckey] = raw[at + 6 + ckey_len:at + 6 + ckey_len + ekey_len]
                at += 6 + ckey_len + keys * ekey_len
        return table

    def _read_ckey(self, ckey):
        ekey = self.encoding.get(ckey)
        return self._read_ekey(ekey) if ekey else None

    # -- root: file ID -> content key ----------------------------------
    def _parse_root(self, raw):
        if raw is None or raw[:4] != b"TSFM":
            raise SystemExit("could not read the root file")
        second = struct.unpack_from("<I", raw, 4)[0]
        if second < 1000:           # header size first: the layout with a version field
            version = struct.unpack_from("<I", raw, 8)[0]
            pos = second
        else:
            version = 0
            pos = 12
        table = {}
        ENUS = 0x2
        n = len(raw)
        while pos < n:
            if version >= 2:
                count, locale, f1, f2, f3 = struct.unpack_from("<IIIIB", raw, pos)
                flags = f1 | f2 | (f3 << 17)
                pos += 17
            else:
                count, flags, locale = struct.unpack_from("<III", raw, pos)
                pos += 12
            deltas = struct.unpack_from("<%di" % count, raw, pos)
            pos += 4 * count
            keys = pos
            pos += 16 * count
            hashes = None
            if not flags & 0x10000000:
                hashes = pos
                pos += 8 * count
            fdid = -1
            for i in range(count):
                fdid += deltas[i] + 1
                if hashes is not None:
                    self.by_hash[raw[hashes + 8 * i:hashes + 8 * i + 8]] = fdid
                if fdid not in table or (locale & ENUS):
                    table[fdid] = raw[keys + 16 * i:keys + 16 * i + 16]
        return table

    def read(self, fdid):
        ckey = self.root.get(fdid)
        return self._read_ckey(ckey) if ckey else None


def path_hash(path):
    """Bob Jenkins' lookup3 hashlittle2 over the upper-cased path, as the root file stores it."""
    M = 0xFFFFFFFF
    k = path.replace("/", "\\").upper().encode()
    n = len(k)
    a = b = c = (0xDEADBEEF + n) & M
    if n == 0:
        return struct.pack("<II", b, c)
    rot = lambda x, r: ((x << r) | (x >> (32 - r))) & M
    k += b"\0" * ((12 - n % 12) % 12)
    w = struct.unpack("<%dI" % (len(k) // 4), k)
    i = 0
    while i < len(w) - 3:
        a = (a + w[i]) & M; b = (b + w[i + 1]) & M; c = (c + w[i + 2]) & M
        a = (a - c) & M; a ^= rot(c, 4); c = (c + b) & M
        b = (b - a) & M; b ^= rot(a, 6); a = (a + c) & M
        c = (c - b) & M; c ^= rot(b, 8); b = (b + a) & M
        a = (a - c) & M; a ^= rot(c, 16); c = (c + b) & M
        b = (b - a) & M; b ^= rot(a, 19); a = (a + c) & M
        c = (c - b) & M; c ^= rot(b, 4); b = (b + a) & M
        i += 3
    a = (a + w[i]) & M; b = (b + w[i + 1]) & M; c = (c + w[i + 2]) & M
    c ^= b; c = (c - rot(b, 14)) & M
    a ^= c; a = (a - rot(c, 11)) & M
    b ^= a; b = (b - rot(a, 25)) & M
    c ^= b; c = (c - rot(b, 16)) & M
    a ^= c; a = (a - rot(c, 4)) & M
    b ^= a; b = (b - rot(a, 14)) & M
    c ^= b; c = (c - rot(b, 24)) & M
    return struct.pack("<II", b, c)
