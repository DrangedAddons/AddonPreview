"""Reads WDC5 tables from the game install: records, inline or offset strings, ID list and copy table.
Encrypted sections come through as zeros and are skipped."""
import struct


class Table:
    def __init__(self, raw):
        assert raw[:4] == b"WDC5", raw[:4]
        h = struct.unpack_from("<9I2H6I", raw, 136)
        (self.count, self.fields, self.rec_size, self.str_size, _, _, self.min_id, self.max_id, _,
         self.flags, self.id_index, self.total_fields, _, _, storage_size, common_size, pallet_size) = h[:17]
        n = struct.unpack_from("<I", raw, 200)[0]
        pos = 204
        sections = [struct.unpack_from("<Q8I", raw, pos + 40 * i) for i in range(n)]
        pos += 40 * n
        pos += 4 * self.total_fields
        self.storage = [struct.unpack_from("<HHIIIII", raw, pos + 24 * i) for i in range(storage_size // 24)]
        pos += storage_size
        self.pallet = raw[pos:pos + pallet_size]
        pos += pallet_size
        self.common = raw[pos:pos + common_size]
        self.pallet_at, self.common_maps = [], []
        p = c = 0
        for off, size, extra, kind, a, b, d in self.storage:
            self.pallet_at.append(p)
            m = {}
            if kind in (3, 4):
                p += extra
            elif kind == 2:
                for i in range(extra // 8):
                    k, v = struct.unpack_from("<II", self.common, c + 8 * i)
                    m[k] = v
                c += extra
            self.common_maps.append(m)
        self.raw = raw
        self.rows = {}          # id -> (record bytes, absolute position)
        self.parent = {}        # id -> the row it belongs to in another table
        self.strings = []       # (offset in the joined string data, size, position in the file)
        base = 0
        for key, off, recs, strsize, *_ in sections:
            self.strings.append((base, strsize, off + recs * self.rec_size))
            base += strsize
        before = 0
        total_rec = sum(s[2] for s in sections) * self.rec_size
        for key, off, recs, strsize, rec_end, idsize, relsize, mapcount, copycount in sections:
            if self.flags & 1:
                end = rec_end
                q = end
                ids = struct.unpack_from("<%dI" % (idsize // 4), raw, q); q += idsize
                copies = struct.unpack_from("<%dI" % (2 * copycount), raw, q); q += 8 * copycount
                omap = [struct.unpack_from("<IH", raw, q + 6 * i) for i in range(mapcount)]; q += 6 * mapcount
                for i, (o, s) in enumerate(omap):
                    if s and i < len(ids) and ids[i]:
                        self.rows[ids[i]] = (raw[o:o + s], o, 0)
            else:
                q = off + recs * self.rec_size + strsize
                ids = struct.unpack_from("<%dI" % (idsize // 4), raw, q); q += idsize
                copies = struct.unpack_from("<%dI" % (2 * copycount), raw, q)
                if key and not any(raw[off:off + 64]):
                    before += recs
                    continue
                for i in range(recs):
                    o = off + i * self.rec_size
                    rec = raw[o:o + self.rec_size]
                    rid = ids[i] if ids else None
                    if rid is None:
                        rid = self._value(rec, self.id_index, 0)
                    self.rows[rid] = (rec, o, (before, recs, off, strsize, total_rec))
                if relsize:
                    q += 8 * copycount + 6 * mapcount
                    for i in range(struct.unpack_from("<I", raw, q)[0]):
                        owner, at = struct.unpack_from("<II", raw, q + 12 + 8 * i)
                        if at < recs:
                            self.parent[ids[at] if ids else self._value(raw[off + at * self.rec_size:off + (at + 1) * self.rec_size], self.id_index, 0)] = owner
                before += recs
            for i in range(copycount):
                new, old = copies[2 * i], copies[2 * i + 1]
                if old in self.rows:
                    self.rows[new] = self.rows[old]
                    if old in self.parent:
                        self.parent[new] = self.parent[old]

    def _bits(self, rec, off, size):
        v = int.from_bytes(rec[off // 8:(off + size + 7) // 8], "little")
        return (v >> (off % 8)) & ((1 << size) - 1)

    def _value(self, rec, f, rid, idx=0):
        off, size, extra, kind, a, b, d = self.storage[f]
        if kind == 0:
            return self._bits(rec, off, size)
        if kind == 1 or kind == 5:
            v = self._bits(rec, off, size)
            if kind == 5 and v >> (size - 1):
                v -= 1 << size
            return v
        if kind == 2:
            return self.common_maps[f].get(rid, a)
        i = self._bits(rec, off, size)
        if kind == 4:
            i = i * d + idx
        return struct.unpack_from("<I", self.pallet, self.pallet_at[f] + 4 * i)[0]

    def get(self, rid, f, idx=0, width=0):
        """Field f of a row; idx/width (bits) pick an element of a plain array."""
        rec = self.rows[rid][0]
        off, size, extra, kind = self.storage[f][:4]
        if kind == 0 and width:
            return self._bits(rec, off + idx * width, width)
        return self._value(rec, f, rid, idx)

    def string(self, rid, f):
        rec, o, where = self.rows[rid]
        before, recs, off, strsize, total = where
        fo = self.storage[f][0] // 8
        v = struct.unpack_from("<I", rec, fo)[0]
        if not v:
            return ""
        # Offsets run through every section's records first, then every section's strings.
        rel = before * self.rec_size + (o - off) + fo + v - total
        for base, size, at in self.strings:
            if base <= rel < base + size:
                at += rel - base
                return self.raw[at:self.raw.index(b"\0", at)].decode("utf-8", "replace")
        return ""

    def inline_strings(self, rid, start, n):
        """n zero-terminated strings from byte `start` of a sparse row; also where they end."""
        rec = self.rows[rid][0]
        out = []
        for _ in range(n):
            e = rec.index(b"\0", start)
            out.append(rec[start:e].decode("utf-8", "replace"))
            start = e + 1
        return out, start
