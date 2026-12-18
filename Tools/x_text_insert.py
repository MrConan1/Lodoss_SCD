"""Insert laid-out English text into a decompressed .X overlay.

    python x_text_insert.py <original.X.dec> <laid_out.csv> <dictionary.txt> <out.X.dec>

This is the replace step of the earlier xtext.c, rewritten in Python with the same rules, so
the output is byte-for-byte the same.  The CSV is the one x_text_layout.py writes (columns
type, record_offset, check, new_text): text already wrapped into lines, {n} = new line.

How text is stored
  One byte per character, two per word; dictionary codes (see dictionary.txt) print two
  characters each.  Odd-length records are padded with 1F.  %S %D %E %F are bytes 01-04,
  {n} is 0A, {XX} is any byte.  Records before script command 002F (name pool, STARTUP.X)
  are stored plain and padded with 00, because the 8x8 status screen has no dictionary.

How replacement works (no script command outside the text moves)
  Adjacent script text records form a run.  The script's text command appends each record to
  the message buffer with 818F between records, so a run may be merged or re-split.  A run
  whose new text fits its old span is rewritten in place (unused words 0000, or a jump over
  them when 12 bytes or more are left, which then become free space).  A run that grows fills
  its span and continues in free space through "0201 T" jumps and jumps back at the end.
  Engine strings (reached by LEA in the code) move when they grow and every LEA is rewritten.
  Free space: slack of shorter runs and strings, then the file tail up to 0x8800.
  Every changed run is then walked like the interpreter walks it and compared with the CSV.
"""
import sys, zlib, csv, io

LOAD_ADDR = 0x201000
CODE_START = 0x0010
COMMON_BASE = 0x370A
EVENT_TABLES = 0x6B0C
SCENE_BASE = 0x6D0A
FILE_LIMIT = 0x8800
MAX_REC_WORDS = 64
MAX_LEA = 8
NAME_CHARS = 11
T_ENGINE, T_DIALOGUE, T_NAME, T_WORD = 0, 1, 2, 3
TYPE_NAMES = ['engine', 'dialogue', 'name', 'word']
M32 = 0xFFFFFFFF


class XError(Exception):
    pass


# ----------------------------------------------------------------- dictionary
def is_dict_code(b):
    return 0x05 <= b <= 0x09 or 0x0B <= b <= 0x1E or b == 0x80 or 0x82 <= b <= 0xFF


def read_dictionary(path):
    """dictionary.txt -> list of (code, a, b).  Lines 'CODE FIRST SECOND ...' in hex, # comments."""
    ents = []
    used = set(); pairs = set()
    for ln, line in enumerate(open(path, 'rb').read().decode('latin-1').splitlines(), 1):
        p = line.lstrip(' \t')
        if not p or p[0] == '#':
            continue
        f = p.split()
        try:
            c, a, b = int(f[0], 16), int(f[1], 16), int(f[2], 16)
        except (ValueError, IndexError):
            raise XError('%s line %d: expected three hex numbers (CODE FIRST SECOND)' % (path, ln))
        if c > 255 or not is_dict_code(c):
            raise XError('%s line %d: %02X is not a usable dictionary code' % (path, ln, c))
        if not (0x20 <= a <= 0x7E and 0x20 <= b <= 0x7E):
            raise XError('%s line %d: the two bytes must be ASCII 20-7E' % (path, ln))
        if c in used:
            raise XError('%s line %d: code %02X appears twice' % (path, ln, c))
        if (a, b) in pairs:
            raise XError('%s: the pair "%c%c" appears twice' % (path, a, b))
        used.add(c); pairs.add((a, b))
        ents.append((c, a, b))
    return ents


def dict_encode(pair_code, src):
    """fewest-bytes encoding (dynamic programme from the end, pairs only if strictly better)"""
    n = len(src)
    if not pair_code:
        return bytes(src)
    cost = [0] * (n + 2)
    take = bytearray(n + 1)
    for i in range(n - 1, -1, -1):
        cost[i] = cost[i + 1] + 1
        if i + 1 < n and 0x20 <= src[i] <= 0x7E and 0x20 <= src[i + 1] <= 0x7E:
            pc = pair_code.get((src[i], src[i + 1]))
            if pc is not None and cost[i + 2] + 1 < cost[i]:
                cost[i] = cost[i + 2] + 1; take[i] = 1
    out = bytearray(); i = 0
    while i < n:
        if take[i]:
            out.append(pair_code[(src[i], src[i + 1])]); i += 2
        else:
            out.append(src[i]); i += 1
    return bytes(out)


# ----------------------------------------------------------------- text encoding
def hexval(c):
    return int(c, 16) if c in '0123456789abcdefABCDEF' else -1


def text_to_bytes(s, allow_del, where):
    """new_text -> plain game bytes; returns None for {DEL}"""
    b = bytearray(); i = 0; n = len(s)
    while i < n:
        c = s[i]
        if c == '{':
            e = s.find('}', i)
            if e < 0:
                raise XError("%s: '{' without '}'" % where)
            t = s[i + 1:e]
            if t in ('n', 'N'):
                code = 0x0A
            elif t.upper() == 'DEL':
                if not allow_del:
                    raise XError('%s: {DEL} is only allowed for dialogue lines' % where)
                if n != 5:
                    raise XError('%s: {DEL} must be the whole text' % where)
                return None
            elif len(t) == 2 and hexval(t[0]) >= 0 and hexval(t[1]) >= 0:
                code = int(t, 16)
                if code == 0:
                    raise XError('%s: {00} would end the text' % where)
                if code == 0x81:
                    raise XError('%s: {81} is reserved (81 8F separates records)' % where)
            else:
                raise XError('%s: unknown code {%s} (use {n}, {DEL} or {XX})' % (where, t))
            i = e + 1
        elif c == '%' and i + 1 < n and s[i + 1] in 'SDEFsdef':
            code = 1 + 'SDEF'.index(s[i + 1].upper()); i += 2
        elif 0x20 <= ord(c) <= 0x7E:
            code = ord(c); i += 1
        else:
            raise XError('%s: character %r is not printable ASCII (write {XX} for a raw byte)' % (where, c))
        b.append(code)
    return bytes(b)


def encode_name(s, where):
    b = bytearray(); i = 0
    while i < len(s):
        c = s[i]
        if c == '{':
            if i + 3 < len(s) + 1 and i + 3 < len(s) and hexval(s[i + 1]) >= 0 and hexval(s[i + 2]) >= 0 and s[i + 3] == '}':
                v = int(s[i + 1:i + 3], 16)
                if v == 0:
                    raise XError('%s: {00} would end the name' % where)
                b.append(v); i += 4; continue
            raise XError('%s: names accept only {XX} (two hex digits)' % where)
        if not 0x20 <= ord(c) <= 0x7E:
            raise XError('%s: character %r cannot be shown in a name (ASCII 20-7E)' % (where, c))
        b.append(ord(c)); i += 1
    if len(b) & 1:
        b.append(0)
    return [b[2 * k] << 8 | b[2 * k + 1] for k in range(len(b) // 2)]


# ----------------------------------------------------------------- scanning
class Item:
    __slots__ = ('type', 'rec', 'text', 'nwords', 'base', 'lea', 'crc', 'change', 'nw', 'moved', 'newpos')

    def __init__(self, type_, rec, text, nwords, base, crc):
        self.type = type_; self.rec = rec; self.text = text; self.nwords = nwords; self.base = base
        self.lea = []; self.crc = crc; self.change = 0; self.nw = None; self.moved = 0; self.newpos = 0

    def end(self):
        return self.rec + 4 + 2 * self.nwords


class XFile:
    def __init__(self, data, name='?'):
        self.name = name
        self.orig = bytes(data)
        if len(data) < SCENE_BASE + 4 or data[0:4] != (LOAD_ADDR + SCENE_BASE).to_bytes(4, 'big') or \
                data[4:8] != (LOAD_ADDR + COMMON_BASE).to_bytes(4, 'big') or data[8:12] != b'INTR':
            raise XError('%s is not a decompressed .X file' % name)
        if len(data) > FILE_LIMIT:
            raise XError('%s is larger than 0x%X bytes' % (name, FILE_LIMIT))
        self.d = bytearray(max(FILE_LIMIT + 16, len(data) + 16))
        self.d[:len(data)] = data
        self.len = len(data)
        self.items = []
        self.scan_engine_strings()
        self.scan_script(COMMON_BASE, EVENT_TABLES, COMMON_BASE)
        self.scan_script(SCENE_BASE, self.len, SCENE_BASE)

    def rd16(self, o):
        return self.d[o] << 8 | self.d[o + 1]

    def rd32(self, o):
        return self.rd16(o) << 16 | self.rd16(o + 2)

    def wr16(self, o, v):
        self.d[o] = (v >> 8) & 0xFF; self.d[o + 1] = v & 0xFF

    def wr32(self, o, v):
        self.wr16(o, (v >> 16) & 0xFFFF); self.wr16(o + 2, v & 0xFFFF)

    @staticmethod
    def is_sjis_word(w):
        hi, lo = w >> 8, w & 0xFF
        return (0x81 <= hi <= 0x9F or 0xE0 <= hi <= 0xFC) and (0x40 <= lo <= 0x7E or 0x80 <= lo <= 0xFC)

    def is_sjis_text(self, o, n, allow_marker):
        kanji = False
        for i in range(n):
            w = self.rd16(o + 2 * i)
            if w == 0x818F and allow_marker:
                continue
            if self.is_sjis_word(w):
                kanji = True; continue
            if w in (0x2544, 0x2553):
                continue
            return False
        return kanji

    def is_halfwidth_text(self, o, n):
        kana = False
        for i in range(2 * n):
            b = self.d[o + i]
            if 0xA1 <= b <= 0xDF:
                kana = True; continue
            if 0x20 <= b <= 0x7E:
                continue
            if b == 0 and i == 2 * n - 1:
                continue
            return False
        return kana

    def scan_engine_strings(self):
        found = {}
        o = CODE_START
        while o + 6 <= COMMON_BASE:
            if self.rd16(o) == 0x45F9:
                a = self.rd32(o + 2)
                if LOAD_ADDR + CODE_START <= a < LOAD_ADDR + COMMON_BASE and not a & 1:
                    s = a - LOAD_ADDR
                    n = 0
                    while s + 2 * n + 2 <= COMMON_BASE and n <= MAX_REC_WORDS and self.rd16(s + 2 * n) != 0:
                        n += 1
                    if 0 < n <= MAX_REC_WORDS and s + 2 * n + 2 <= COMMON_BASE and self.is_sjis_text(s, n, True):
                        it = found.get(s)
                        if it is None:
                            it = Item(T_ENGINE, s, s, n, 0, zlib.crc32(bytes(self.d[s:s + 2 * n])))
                            found[s] = it
                        if len(it.lea) < MAX_LEA:
                            it.lea.append(o + 2)
            o += 2
        self.items.extend(sorted(found.values(), key=lambda it: it.rec))

    def scan_script(self, frm, to, base):
        o = frm
        while o + 4 <= to:
            if self.rd16(o) == 0x0026:
                n = self.rd16(o + 2)
                if 1 <= n <= MAX_REC_WORDS and o + 4 + 2 * n <= to:
                    t = None
                    if self.is_sjis_text(o + 4, n, True):
                        t = T_DIALOGUE
                    elif self.is_halfwidth_text(o + 4, n):
                        t = T_NAME
                    if t is not None:
                        self.items.append(Item(t, o, o + 4, n, base, zlib.crc32(bytes(self.d[o + 4:o + 4 + 2 * n]))))
                        o += 4 + 2 * n
                        continue
            o += 2

    # ------------------------------------------------------------- replace
    def replace(self, rows, pair_code):
        """rows: list of dicts with type, record_offset, check, new_text, _line"""
        errors = []; warnings = []
        wps = []
        by_off = {}
        for it in self.items:
            by_off.setdefault((it.rec, it.type), it)
        for row in rows:
            newt = row.get('new_text', '')
            if not newt:
                continue
            where = '%s line %s' % (self.name, row.get('_line', '?'))
            ts, os_, cs = row.get('type', ''), row.get('record_offset', ''), row.get('check', '')
            if ts not in TYPE_NAMES:
                errors.append('%s: bad type %r' % (where, ts)); continue
            ty = TYPE_NAMES.index(ts)
            try:
                off = int(os_, 0)
            except ValueError:
                errors.append('%s: bad record_offset %r' % (where, os_)); continue
            if ty == T_WORD:
                try:
                    val = int(newt, 0)
                except ValueError:
                    errors.append('%s: word value must be a number' % where); continue
                chk = int(cs[1:], 16) if cs[:1].upper() == 'W' else 0x10000
                if val > 0xFFFF or off & 1 or off < 0x10 or off + 2 > self.len:
                    errors.append('%s: word rows need an even offset past the header and a value 0-0xFFFF' % where); continue
                if chk != self.rd16(off):
                    errors.append('%s: check %s does not match the word 0x%04X at 0x%04X' % (where, cs, self.rd16(off), off)); continue
                if any(i.type != T_ENGINE and i.rec <= off < i.end() for i in self.items):
                    errors.append('%s: offset 0x%04X is inside a text record' % (where, off)); continue
                wps.append((off, chk, val, where))
                continue
            it = by_off.get((off, ty))
            if it is None:
                errors.append('%s: no %s text at offset 0x%04X in this file' % (where, ts, off)); continue
            if len(cs) != 9 or cs[0].upper() != 'C' or int(cs[1:], 16) != it.crc:
                errors.append('%s: check %s does not match the original text at 0x%04X (expected C%08X)'
                              ' - the original file or the CSV is not the right one' % (where, cs, off, it.crc)); continue
            if it.change:
                errors.append('%s: offset 0x%04X appears twice' % (where, off)); continue
            try:
                if ty == T_NAME:
                    it.nw = encode_name(newt, where)
                    if len(newt) > NAME_CHARS:
                        warnings.append('%s: name longer than %d characters' % (where, NAME_CHARS))
                    rc = 0
                else:
                    plain = text_to_bytes(newt, ty == T_DIALOGUE, where)
                    if plain is None:
                        rc = 1
                    else:
                        rc = 0
                        e = it.end()
                        pool = ty == T_DIALOGUE and e + 2 <= len(self.orig) and \
                            (self.orig[e] << 8 | self.orig[e + 1]) == 0x002F
                        if pool:
                            if any(not 0x20 <= c <= 0x7E for c in plain):
                                errors.append('%s: a pool name (record before command 002F) may only hold ASCII 20-7E' % where)
                                continue
                            packed = bytearray(plain)
                        else:
                            packed = bytearray(dict_encode(pair_code, plain))
                        if len(packed) & 1:
                            packed.append(0x00 if pool else 0x1F)
                        it.nw = [packed[2 * k] << 8 | packed[2 * k + 1] for k in range(len(packed) // 2)]
                        if not it.nw:
                            errors.append('%s: empty text (write {DEL} to remove a line)' % where); continue
            except XError as ex:
                errors.append(str(ex)); continue
            it.change = 2 if rc == 1 else 1
        if errors:
            raise XError('\n'.join(errors))
        self.untranslated = sum(1 for it in self.items if not it.change)
        self.plan_and_write()
        for off, old, val, where in wps:
            if self.rd16(off) != old:
                raise XError('%s: the word at 0x%04X was overwritten by moved text' % (where, off))
            self.wr16(off, val)
        return bytes(self.d[:self.len]), warnings

    # helpers used by the planner
    def unit_words(self, it):
        return len(it.nw) if it.change else it.nwords

    def unit_word(self, it, i):
        if it.change:
            return it.nw[i]
        return self.orig[it.text + 2 * i] << 8 | self.orig[it.text + 2 * i + 1]

    def add_hole(self, start, size):
        self.holes.append([start, size])

    def plan_and_write(self):
        items = self.items
        # possible jump targets
        target = bytearray(FILE_LIMIT + 2)
        o = COMMON_BASE
        while o + 2 <= self.len:
            v = self.rd16(o)
            if COMMON_BASE + v < FILE_LIMIT: target[COMMON_BASE + v] = 1
            if SCENE_BASE + v < FILE_LIMIT: target[SCENE_BASE + v] = 1
            o += 2
        self.holes = []
        runs = []
        i = 0; n = len(items)
        while i < n:
            if items[i].type == T_ENGINE:
                i += 1; continue
            j = i
            while j + 1 < n and items[j + 1].type != T_ENGINE and items[j + 1].base == items[i].base and \
                    items[j + 1].rec == items[j].end() and not target[items[j + 1].rec]:
                j += 1
            r = {'first': i, 'last': j, 'base': items[i].base, 'start': items[i].rec, 'end': items[j].end(),
                 'moved': 0}
            if any(items[k].change for k in range(i, j + 1)):
                r['newsize'] = self.run_packed_size(r)
                runs.append(r)
            i = j + 1
        tail = (len(self.orig) + 1) & ~1
        if tail > self.len:
            self.d[self.len:tail] = bytes(tail - self.len); self.len = tail
        # 1: runs that fit
        for r in runs:
            span = r['end'] - r['start']
            if r['newsize'] > span:
                r['moved'] = 1; continue
            self.d[r['start']:r['end']] = bytes(span)
            e = {'pos': r['start'], 'segend': r['end'], 'rec': 0, 'rec_is_text': 0, 'in_span': 1, 'fits': 1}
            lastk = r['last']
            while lastk > r['first'] and items[lastk].change == 2:
                lastk -= 1
            for k in range(r['first'], r['last'] + 1):
                if items[k].change != 2:
                    self.emit_unit(e, r, items[k], k == lastk)
            self.emit_close(e)
            if r['end'] - e['pos'] >= 12:
                self.wr16(e['pos'], 0x0201); self.wr16(e['pos'] + 2, r['end'] - r['base'])
                self.add_hole(e['pos'] + 4, r['end'] - e['pos'] - 4)
        self.add_hole(tail, FILE_LIMIT - tail)
        short_by = 0
        # 2: engine strings
        for it in items:
            if it.type != T_ENGINE or not it.change or len(it.nw) > it.nwords:
                continue
            for k in range(it.nwords + 1):
                self.wr16(it.text + 2 * k, it.nw[k] if k < len(it.nw) else 0)
            slack = 2 * (it.nwords - len(it.nw))
            if slack >= 4:
                self.add_hole(it.text + 2 * (len(it.nw) + 1), slack)
        for it in items:
            if it.type != T_ENGINE or not it.change or len(it.nw) <= it.nwords:
                continue
            it.moved = 1
            need = 2 * (len(it.nw) + 1)
            bi = None
            for lim in (COMMON_BASE, SCENE_BASE, FILE_LIMIT):
                for h in self.holes:
                    if h[0] < lim and h[1] >= need and (bi is None or h[1] < bi[1]):
                        bi = h
                if bi is not None:
                    break
            if bi is None:
                short_by += need; continue
            it.newpos = bi[0]
            bi[0] += need; bi[1] -= need
            if it.newpos + need > self.len:
                self.len = it.newpos + need
            for k, w in enumerate(it.nw):
                self.wr16(it.newpos + 2 * k, w)
            self.wr16(it.newpos + 2 * len(it.nw), 0)
            for l in it.lea:
                self.wr32(l, LOAD_ADDR + it.newpos)
        # 3: runs that grow, scene script first
        for want_base in (SCENE_BASE, COMMON_BASE):
            for r in runs:
                if not r['moved'] or r['base'] != want_base:
                    continue
                self.d[r['start']:r['end']] = bytes(r['end'] - r['start'])
                e = {'pos': r['start'], 'segend': r['end'], 'rec': 0, 'rec_is_text': 0, 'in_span': 1, 'fits': 0}
                lastk = r['last']
                while lastk > r['first'] and items[lastk].change == 2:
                    lastk -= 1
                failed = False
                for k in range(r['first'], r['last'] + 1):
                    it = items[k]
                    if it.change == 2:
                        continue
                    if failed:
                        short_by += 4 + 2 * self.unit_words(it); continue
                    if not self.emit_unit(e, r, it, k == lastk):
                        failed = True; short_by += 4 + 2 * self.unit_words(it); continue
                    if not e['in_span']:
                        it.moved = 1
                if failed:
                    short_by += 4; continue
                self.emit_close(e)
                if not e['in_span']:
                    self.wr16(e['pos'], 0x0201); self.wr16(e['pos'] + 2, r['end'] - r['base'])
                    if e['pos'] + 4 > self.len:
                        self.len = e['pos'] + 4
                    if ((e['segend'] - (e['pos'] + 4)) & M32) >= 8:
                        self.add_hole(e['pos'] + 4, (e['segend'] - e['pos'] - 4) & M32)
        if short_by:
            free = sum(h[1] for h in self.holes)
            raise XError('%s: not enough free space: about %d more bytes are needed (%d free bytes are left in '
                         'pieces too small to use).  Shorten some of the longer lines.' % (self.name, short_by, free))
        # verify
        for r in runs:
            msg = self.verify_run(r)
            if msg:
                raise XError('%s: internal check failed for the lines at 0x%04X: %s' % (self.name, r['start'], msg))
        for it in items:
            if it.type != T_ENGINE or not it.change:
                continue
            for l in it.lea:
                st = self.rd32(l) - LOAD_ADDR
                for w in range(len(it.nw) + 1):
                    if self.rd16(st + 2 * w) != (it.nw[w] if w < len(it.nw) else 0):
                        raise XError('%s: internal check failed for the engine string at 0x%04X' % (self.name, it.rec))

    def run_packed_size(self, r):
        sz = 0; open_text = False
        for k in range(r['first'], r['last'] + 1):
            it = self.items[k]
            if it.change == 2:
                continue
            text = it.type == T_DIALOGUE
            sz += (2 if text and open_text else 4) + 2 * self.unit_words(it)
            open_text = text
        return sz

    def emit_close(self, e):
        if e['rec']:
            self.wr16(e['rec'] + 2, (e['pos'] - e['rec'] - 4) // 2)
        e['rec'] = 0

    def emit_unit(self, e, r, it, last):
        c = self.unit_words(it)
        text = it.type == T_DIALOGUE
        join = bool(e['rec']) and e['rec_is_text'] and text
        cost = 2 + 2 * c if join else 4 + 2 * c
        reserve = 0 if (e['fits'] or (e['in_span'] and last)) else 4
        if e['pos'] + cost + reserve > e['segend']:
            self.emit_close(e)
            bi = None
            for pref in (0, 1):
                for h in self.holes:
                    if h[0] >= r['base'] and h[1] >= 4 + 2 * c + 4 and \
                            (pref == 1 or r['base'] != COMMON_BASE or h[0] < SCENE_BASE) and \
                            (bi is None or h[1] < bi[1]):
                        bi = h
                if bi is not None:
                    break
            if bi is None:
                return False
            ns, ne = bi[0], bi[0] + bi[1]
            bi[1] = 0
            self.wr16(e['pos'], 0x0201); self.wr16(e['pos'] + 2, ns - r['base'])
            if ((e['segend'] - (e['pos'] + 4)) & M32) >= 8:
                self.add_hole(e['pos'] + 4, (e['segend'] - e['pos'] - 4) & M32)
            e['pos'] = ns; e['segend'] = ne; e['in_span'] = 0
            join = False
        if join:
            self.wr16(e['pos'], 0x818F); e['pos'] += 2
        else:
            self.emit_close(e)
            e['rec'] = e['pos']; e['rec_is_text'] = text
            self.wr16(e['pos'], 0x0026); e['pos'] += 4
        for i in range(c):
            self.wr16(e['pos'], self.unit_word(it, i)); e['pos'] += 2
        if e['pos'] > self.len:
            self.len = e['pos']
        return True

    def expected(self, r):
        out = []
        for k in range(r['first'], r['last'] + 1):
            it = self.items[k]
            if it.change == 2:
                continue
            if out:
                out.append(0x818F)
            out.extend(self.unit_word(it, i) for i in range(self.unit_words(it)))
        return out

    def verify_run(self, r):
        want = self.expected(r)
        got = []
        pc = r['start']
        for steps in range(20000):
            if pc == r['end'] and steps > 0:
                return None if got == want else 'text differs'
            if pc + 4 > self.len:
                return 'ran off the file'
            w = self.rd16(pc)
            if w == 0x0026:
                c = self.rd16(pc + 2)
                if got:
                    got.append(0x818F)
                got.extend(self.rd16(pc + 4 + 2 * i) for i in range(c))
                if len(got) > len(want) + 1:
                    return 'text longer than expected'
                pc += 4 + 2 * c
            elif w == 0x0000:
                pc += 2
            elif w == 0x0201:
                pc = r['base'] + self.rd16(pc + 2)
            else:
                return 'unexpected command %04X at 0x%04X' % (w, pc)
        return 'walk did not return'


def read_layout_csv(path):
    text = open(path, 'rb').read().decode('utf-8-sig')
    rows = []
    rd = csv.DictReader(io.StringIO(text, newline=''))
    for k, r in enumerate(rd, 2):
        r['_line'] = k
        rows.append(r)
    return rows


def insert(orig_dec, rows, dictionary, name='?'):
    pair_code = {(a, b): c for c, a, b in dictionary}
    xf = XFile(orig_dec, name)
    return xf.replace(rows, pair_code)


if __name__ == '__main__':
    if len(sys.argv) != 5:
        sys.exit(__doc__)
    try:
        out, warns = insert(open(sys.argv[1], 'rb').read(), read_layout_csv(sys.argv[2]),
                            read_dictionary(sys.argv[3]), sys.argv[1])
    except XError as e:
        sys.exit('error: %s' % e)
    for w in warns:
        print('warning:', w)
    open(sys.argv[4], 'wb').write(out)
