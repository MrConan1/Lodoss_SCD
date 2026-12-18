"""Fit the English text of one .X file into the game's windows.

    python x_text_layout.py <original.X.dec> <Translation/X/NNN.X.csv> <font.bin> <names_px> <out_layout.csv>

Reads the translator's CSV (one row per text record, see Docs/Translation_CSV_Format.txt) and
writes the CSV that x_text_insert.py reads: every message wrapped into lines that fit its
window, every menu entry padded/centred, plus "word" rows for window widths and code patches.

Rules (the same ones the v16 build used, so the output is identical):
  * Pixel widths come from the dialogue font: glyph width + 1 px gap; space = 3 + 1.
    %S counts as the widest name or item name of the whole game (names_px, measured by
    build_all.py over every name and pool row), %D %E %F as 36 px.
  * Messages (text followed by a "show window" command): the width limit is the window's
    min(216, 24 * (w // 3)) px, but never less than the Japanese line needed (12 px per
    character, at most 216).  Words are wrapped greedily; {n} forces a new line.  The lines
    are spread over the message's records; leftover records become {DEL}.  The number of
    lines may not exceed the window height (or the Japanese line count).
  * autowrap = yes: the message is stored on one line and the game's printer wraps it at
    216 px itself (only for one-record messages in a full-width window).
  * Menus: each entry may use 24 px per 2 Japanese characters, or the window width (8 px per
    tile) when the width is found in the script after the menu.  "^text" centres the entry,
    "left~right" puts right at the right edge.  <blank> is an empty entry.
  * window_width (+ optional width_offset) widens a window: the 011D ... 0E88 script word
    found after the menu (or the word at width_offset) gets the new width.
  * Engine strings (code area): Japanese of 5 characters or fewer = one menu line of
    24 px per 2 characters (party names: 80 px); longer ones wrap at 216 px, 2 lines.
  * Names: at most 11 characters.  Pool names (STARTUP.X): 9 characters for the party,
    13 for items (status screen).
  * Titles printed into VRAM $D800 just below another window's text are checked against the
    8 px cells they have.
Problems are reported as warnings; the text is still written.
"""
import sys, os, csv, io

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from x_text_insert import XFile, T_ENGINE, T_DIALOGUE, T_NAME, TYPE_NAMES

COMMON, SCENE = 0x370A, 0x6D0A
SPACE_W = 3
D_PX = 36

# common code, every .X file: the party-member menu (names appended by Msg_AppendStringByIndex,
# $20268C) opens with moveq #9,d3 at $2026EA; 'Woodchuck' needs 10 tiles -> moveq #10,d3
CODEPATCH = [(0x16EA, 0x7609, 0x760A, 'party menu width (moveq #n,d3)')]
PARTY_NAMES = ('Parn', 'Etoh', 'Slayn', 'Ghim', 'Deedlit', 'Woodchuck', 'Neese', 'Fianna')

USER_FIELDS = ['id', 'type', 'region', 'record_offset', 'words', 'check', 'window',
               'window_width', 'width_offset', 'autowrap', 'original_text', 'new_text']
LAYOUT_FIELDS = ['id', 'type', 'region', 'record_offset', 'text_offset', 'words', 'in_place_limit',
                 'lea_operands', 'check', 'original_text', 'new_text']


# ------------------------------------------------------------------ font metrics
def font_widths(font):
    """width table exactly as the VWF code gets it (vwf_asm_patch.py writes the same into 1216.FNT)"""
    if len(font) != 96 * 24:
        raise ValueError('the font must be 96 glyphs of 12x16 1bpp (2304 bytes), not %d bytes' % len(font))
    ws = []
    for g in range(96):
        bits = int.from_bytes(font[g * 24:g * 24 + 24], 'big')
        o = 0
        for y in range(16):
            o |= (bits >> (192 - 12 * (y + 1))) & 0xFFF
        w = max((x + 1 for x in range(12) if o & (1 << (11 - x))), default=0)
        ws.append(w if w else SPACE_W)
    return ws


class Metrics:
    def __init__(self, widths, names_px=70):
        self.wid = widths
        self.names_px = names_px

    def px(self, s):
        t = 0; i = 0
        while i < len(s):
            if s[i] == '%' and i + 1 < len(s) and s[i + 1] in 'SDEF':
                t += self.names_px if s[i + 1] == 'S' else D_PX; i += 2; continue
            c = ord(s[i])
            if not 0x20 <= c <= 0x7F:
                raise ValueError('character %r is not in the font' % s[i])
            t += self.wid[c - 32] + 1; i += 1
        return t

    def wrap(self, text, lim):
        out = []
        for seg in text.split('|'):
            cur = ''
            for wd in seg.split(' '):
                cand = wd if not cur else cur + ' ' + wd
                if self.px(cand) <= lim or not cur:
                    cur = cand
                else:
                    out.append(cur); cur = wd
            out.append(cur)
        return out

    def fmt_menu(self, text, lim):
        sp = self.px(' ')
        if text.startswith('^'):
            t = text[1:]
            pad = max(0, (lim - self.px(t)) // 2) // sp
            return ' ' * pad + t
        if '~' in text:
            a, b = text.split('~', 1)
            n = 1
            while self.px(a + ' ' * (n + 1) + b) <= lim:
                n += 1
            return a + ' ' * n + b
        return text


def limit_px(w):
    return min(216, 24 * (w // 3))


def jlen(s):
    return len(s.replace('%D', 'X').replace('%S', 'X'))


def esc(s):
    return s.replace('{', '{7B}').replace('}', '{7D}') if ('{' in s or '}' in s) else s


def unesc(s):
    """translator text -> layout text: {n} -> |, {7B} {7D} -> { }"""
    return s.replace('{n}', '|').replace('{N}', '|').replace('{7B}', '{').replace('{7D}', '}') \
            .replace('{7b}', '{').replace('{7d}', '}')


def blank(s):
    return ' ' if s == '<blank>' else s


# ------------------------------------------------------------------ script analysis
def w16(d, o):
    return d[o] << 8 | d[o + 1]


SHOW = (0x13, 0x31)


def last_assign(d, var, before, lo):
    o = before - 8
    o -= o & 1
    while o >= lo:
        if w16(d, o) == 0x011D and w16(d, o + 6) == var:
            return (w16(d, o + 2) << 16) | w16(d, o + 4)
        o -= 2
    return None


def next_assign(d, var, after, maxwords=200):
    o = after
    while o < min(len(d) - 8, after + 2 * maxwords):
        if w16(d, o) == 0x011D and w16(d, o + 6) == var:
            return (w16(d, o + 2) << 16) | w16(d, o + 4), o + 4
        o += 2
    return None, None


def sub_window(d, pc, base, depth=0):
    """follow the script after a text run: window variables set before a show-window call"""
    got = {}
    for _ in range(60):
        if pc + 2 > len(d):
            break
        op = w16(d, pc)
        if op == 0x011D:
            got[w16(d, pc + 6)] = (w16(d, pc + 2) << 16) | w16(d, pc + 4); pc += 8
        elif op == 0x0127:
            fn = w16(d, pc + 4); pc += 6
            if fn in SHOW:
                got['show'] = fn; break
        elif op == 0x0202 and depth < 3:
            g = sub_window(d, base + w16(d, pc + 2), base, depth + 1)
            for k, v in g.items():
                got[k] = v
            if 'show' in g:
                break
            pc += 4
        elif op == 0x0024 and depth < 3:
            g = sub_window(d, COMMON + w16(d, pc + 2), COMMON, depth + 1)
            got.update(g)
            if 'show' in g:
                break
            pc += 4
        else:
            break
    return got


def groups(d, items):
    """adjacent script records -> [(items, info)], info = w, h, vram, show"""
    recs = [it for it in items if it.type != T_ENGINE]
    out = []
    i = 0
    while i < len(recs):
        j = i
        while j + 1 < len(recs) and recs[j + 1].rec == recs[j].end():
            j += 1
        g = recs[i:j + 1]
        start, end = g[0].rec, g[-1].end()
        base = SCENE if start >= SCENE else COMMON
        win = sub_window(d, end, base)
        info = {}
        for k, var in (('w', 0x0E88), ('h', 0x0E8C), ('vram', 0x0E90)):
            info[k] = win[var] if var in win else last_assign(d, var, start, base)
        info['show'] = win.get('show')
        out.append((g, info))
        i = j + 1
    return out


def classify(d, items, name):
    """record offset -> (kind, group index); kinds: engine name message message_cont menu pool"""
    kinds = {}
    gl = groups(d, items)
    for gi, (g, info) in enumerate(gl):
        if g[0].type != T_DIALOGUE:
            for it in g:
                kinds[it.rec] = ('name' if it.type == T_NAME else 'menu', gi)
            continue
        if info['show']:
            for k, it in enumerate(g):
                kinds[it.rec] = ('message' if k == 0 else 'message_cont', gi)
        elif name == 'STARTUP.X' and d[g[-1].end()] == 0 and d[g[-1].end() + 1] == 0x2F:
            for it in g:
                kinds[it.rec] = ('pool', gi)
        else:
            for it in g:
                kinds[it.rec] = ('menu', gi)
    for it in items:
        if it.type == T_ENGINE:
            kinds[it.rec] = ('engine', None)
    return kinds, gl


# ------------------------------------------------------------------ CSV helpers
def read_csv(path):
    raw = open(path, 'rb').read()
    try:
        text = raw.decode('utf-8-sig')
    except UnicodeDecodeError:
        # saved by a spreadsheet as "CSV (comma delimited)": the Japanese column is lost, the English
        # is plain ASCII and still usable (the record checks come from the original files)
        text = raw.decode('cp1252', errors='replace')
    rows = list(csv.DictReader(io.StringIO(text, newline='')))
    for k, r in enumerate(rows, 2):
        r['_line'] = k
    return rows


def write_csv(path, fields, rows):
    with open(path, 'w', encoding='utf-8-sig', newline='') as o:
        w = csv.DictWriter(o, fieldnames=fields, lineterminator='\r\n', quoting=csv.QUOTE_MINIMAL,
                           extrasaction='ignore')
        w.writeheader()
        for r in rows:
            w.writerow(r)


# ------------------------------------------------------------------ layout
def layout(name, dec, user_rows, met):
    """returns (layout rows, warnings)"""
    xf = XFile(dec, name)
    items = xf.items
    d = dec
    kinds, gl = classify(d, items, name)
    warn = []
    by_off = {}
    for r in user_rows:
        try:
            off = int(r['record_offset'], 16)
        except (KeyError, ValueError):
            raise ValueError('%s line %s: bad record_offset' % (name, r.get('_line')))
        if off in by_off:
            raise ValueError('%s line %s: record 0x%04X appears twice' % (name, r['_line'], off))
        by_off[off] = r
    for it in items:
        if it.rec not in by_off:
            raise ValueError('%s: the CSV has no row for the text at 0x%04X' % (name, it.rec))
        r = by_off[it.rec]
        kind = kinds[it.rec][0]
        if r.get('type') != kind:
            raise ValueError('%s line %s: type should be %s (it is %r)' % (name, r['_line'], kind, r.get('type')))
        if r.get('check') != 'C%08X' % it.crc:
            raise ValueError('%s line %s: check %s does not match the original file (C%08X) - wrong original '
                             'file, or the CSV belongs to another .X' % (name, r['_line'], r.get('check'), it.crc))
    if len(by_off) != len(items):
        extra = sorted(set(by_off) - {it.rec for it in items})
        raise ValueError('%s: the CSV has rows for offsets that hold no text: %s' % (name, ', '.join('0x%04X' % o for o in extra)))

    def problem(rec, msg):
        warn.append('%s %s: %s' % (name, rec, msg))

    def check(rec, lines, lim, maxlines):
        for l in lines:
            if met.px(l) > lim:
                problem(rec, 'line too wide (%d > %d px): %s' % (met.px(l), lim, l))
        if len(lines) > maxlines:
            problem(rec, '%d lines, the window has %d' % (len(lines), maxlines))

    new = {}
    winpatch = {}          # script offset -> width
    # pre-pass: window widths requested in the CSV
    menu_wn = {}
    for gi, (g, info) in enumerate(gl):
        if g[0].type != T_DIALOGUE:
            continue
        rows = [by_off[it.rec] for it in g]
        kind = kinds[g[0].rec][0]
        if kind == 'message':
            r = rows[0]
            if (r.get('window_width') or '').strip():
                if not (r.get('width_offset') or '').strip():
                    raise ValueError('%s line %s: a message window_width needs width_offset' % (name, r['_line']))
                winpatch[int(r['width_offset'], 16)] = int(r['window_width'])
        elif kind == 'menu':
            wn, wo = next_assign(d, 0x0E88, g[-1].end(), 60)
            for r in rows:
                ww = (r.get('window_width') or '').strip()
                if not ww:
                    continue
                ww = int(ww)
                if (r.get('width_offset') or '').strip():
                    winpatch[int(r['width_offset'], 16)] = ww
                    wn = ww
                elif wo is not None and wn and ww > wn:
                    winpatch[wo] = ww
                elif wo is None or not wn:
                    problem(r['record_offset'], 'window_width given but no window width was found after the '
                            'menu; set width_offset')
            menu_wn[gi] = (wn, wo)

    for it in items:
        r = by_off[it.rec]
        rec = r['record_offset']
        if it.type == T_ENGINE:
            j = r['original_text']
            e = unesc(r['new_text'])
            if jlen(j) <= 5:
                lim = 24 * ((jlen(j) + 1) // 2)
                if 0x17D4 <= it.rec <= 0x187C:
                    lim = 80                     # party names: 10-tile menu
                check(rec, [e], lim, 1)
                new[it.rec] = esc(e) if ('{' in e or '}' in e) else e
            else:
                ls = met.wrap(e, 216)
                check(rec, ls, 216, 2)
                new[it.rec] = '{n}'.join(esc(x) for x in ls)
        elif kinds[it.rec][0] == 'name':
            e = r['new_text']
            if len(e) > 11:
                problem(rec, 'name longer than 11 characters: %s' % e)
            new[it.rec] = e
    for gi, (g, info) in enumerate(gl):
        if g[0].type != T_DIALOGUE:
            continue
        rows = [by_off[it.rec] for it in g]
        kind = kinds[g[0].rec][0]
        L = []
        for r in rows:
            L.extend(r['original_text'].split('{n}'))
        if kind == 'message':
            r0 = rows[0]
            for r in rows[1:]:
                if r['new_text'].strip():
                    raise ValueError('%s line %s: message_cont rows must be empty - the whole message goes in '
                                     'the message row above (line %s)' % (name, r['_line'], r0['_line']))
            e = unesc(r0['new_text'])
            if not e:
                raise ValueError('%s line %s: the message has no new_text' % (name, r0['_line']))
            wq = info['w']
            if (r0.get('window_width') or '').strip():
                wq = int(r0['window_width'])
            lim = max(limit_px(wq), min(216, 12 * max(jlen(x) for x in L)))
            h = max(info['h'], len(L))
            lines = met.wrap(e, lim)
            check(r0['record_offset'], lines, lim, h)
            if (r0.get('autowrap') or '').strip().lower() in ('yes', 'y', '1', 'true', 'x') and len(g) == 1 and lim == 216:
                lines = [e]
            k = len(g)
            for i, it in enumerate(g):
                if i < k - 1:
                    t = esc(lines[i]) if i < len(lines) else None
                else:
                    t = '{n}'.join(esc(x) for x in lines[i:]) if i < len(lines) else None
                new[it.rec] = t if t is not None else '{DEL}'
        elif kind == 'pool':
            for it in g:
                e = blank(rows[0]['new_text'] if len(rows) == 1 else by_off[it.rec]['new_text'])
                lim = 9 if e in PARTY_NAMES else 13
                if len(e) > lim:
                    problem(by_off[it.rec]['record_offset'], 'pool name too long for the status screen: %s' % e)
                new[it.rec] = e
        else:
            wn, wo = menu_wn.get(gi, next_assign(d, 0x0E88, g[-1].end(), 60))
            if wo in winpatch:
                wn = winpatch[wo]
            for it, r in zip(g, rows):
                parts = r['original_text'].split('{n}')
                eparts = r['new_text'].split('{n}')
                if len(eparts) != len(parts):
                    raise ValueError('%s line %s: this menu record has %d entries ({n} between them), the new_text '
                                     'has %d' % (name, r['_line'], len(parts), len(eparts)))
                outp = []
                for p, ep in zip(parts, eparts):
                    lim = 24 * ((jlen(p) + 1) // 2)
                    if wn:
                        lim = max(lim, min(216, 8 * wn))
                    t = met.fmt_menu(blank(unesc(ep)), lim)
                    check(r['record_offset'], [t], lim, 1)
                    outp.append(esc(t))
                new[it.rec] = '{n}'.join(outp)
    # titles at VRAM $D800 with the next window's text just above
    for it in items:
        if it.type != T_DIALOGUE:
            continue
        e = it.end()
        if e + 4 > len(d) or w16(d, e) != 0x0024 or w16(d, e + 2) != 0x0470:
            continue
        p, nxt = e + 4, None
        while p < min(len(d) - 8, e + 0x300):
            if w16(d, p) == 0x011D and w16(d, p + 6) == 0x0E90:
                nxt = w16(d, p + 2) << 16 | w16(d, p + 4); break
            if w16(d, p) == 0x0023:
                break
            p += 2
        if nxt is None or not 0xD800 < nxt <= 0xE000:
            continue
        cells = (nxt - 0xD800) // 64
        if 12 * jlen(by_off[it.rec]['original_text']) > 8 * cells:
            continue
        t = new[it.rec].replace('{7B}', '{').replace('{7D}', '}')
        need = sum(-(-met.px(l) // 8) for l in t.split('{n}'))
        if need > cells:
            problem(by_off[it.rec]['record_offset'], 'title needs %d cells, only %d before VRAM $%X: %s'
                    % (need, cells, nxt, t))
    # output rows
    out = []
    region = lambda it: 'code' if it.type == T_ENGINE else ('common' if it.base == COMMON else 'scene')
    for it in items:
        r = by_off[it.rec]
        out.append({'id': r.get('id', ''), 'type': TYPE_NAMES[it.type], 'region': region(it),
                    'record_offset': '0x%04X' % it.rec, 'text_offset': '0x%04X' % it.text,
                    'words': str(it.nwords), 'in_place_limit': str(2 * it.nwords if it.type == T_NAME else it.nwords),
                    'lea_operands': ' '.join('0x%04X' % l for l in it.lea), 'check': 'C%08X' % it.crc,
                    'original_text': r['original_text'], 'new_text': new[it.rec]})
    for off, old, val, what in CODEPATCH:
        out.append({'type': 'word', 'region': 'code', 'record_offset': '0x%04X' % off, 'text_offset': '0x%04X' % off,
                    'words': '1', 'check': 'W%04X' % old, 'original_text': what, 'new_text': '0x%04X' % val})
    for off, val in winpatch.items():
        old = w16(d, off)
        out.append({'type': 'word', 'region': 'script', 'record_offset': '0x%04X' % off, 'text_offset': '0x%04X' % off,
                    'words': '1', 'check': 'W%04X' % old, 'original_text': 'window width (011D ... 0E88)',
                    'new_text': '0x%04X' % val})
    return out, warn


if __name__ == '__main__':
    if len(sys.argv) != 6:
        sys.exit(__doc__)
    met = Metrics(font_widths(open(sys.argv[3], 'rb').read()), int(sys.argv[4]))
    name = os.path.basename(sys.argv[2])
    name = name[:-4] if name.lower().endswith('.csv') else name
    rows, warns = layout(name, open(sys.argv[1], 'rb').read(), read_csv(sys.argv[2]), met)
    for w in warns:
        print('warning:', w)
    write_csv(sys.argv[5], LAYOUT_FIELDS, rows)
