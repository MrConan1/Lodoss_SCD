"""Draw English map labels into the .SY sprite sets (optional tool, not run by the build).

    python sy_make_labels.py <Original_Files/SY> <Translation/SY/label_names.csv> <Translation/SY>

Redraws the label bitmaps Translation/SY/<NAME>.bmp from scratch: edit english_label in
label_names.csv, run this, then build.  It overwrites the bitmaps of every label listed in the
CSV, so hand edits made to those bitmaps are lost (to keep them, give a different out_dir and
copy over only the labels you want).  Characters available: A-Z a-z ' & . - and space
(sy_label_font.py).  Labels are checked to stay under 4 KB and 15 pieces.


Keeps: header, palette, icon pieces/tiles, frame pattern (even = normal, odd = highlight),
colour indices of the original text (ink / shadow / highlight ink).
Text is drawn with a small 1px-stroke VWF (sy_label_font.py, like the original kana) plus a 1px right/down drop shadow,
centred on the original text's centre, on the original text baseline.
"""
import sys, os, struct, collections, json
sys.path.insert(0, os.path.dirname(__file__))
import sy_format as sy
import sy_bmp
import lzss, csv, io

import sy_label_font as font5
MAXFILE = 0x1000     # SY is loaded at $200000; the overlay starts at $201000

def read_names(path):
    """label_names.csv: file,english_label"""
    rows = csv.DictReader(io.StringIO(open(path, 'rb').read().decode('utf-8-sig'), newline=''))
    return {r['file'].strip().upper(): r['english_label'] for r in rows if r.get('file', '').strip()}

def glyph(c): return font5.glyph(c)

def text_mask(s):
    """ink mask, HEIGHT+1 rows (font rows + shadow row)"""
    cols = []
    for i, c in enumerate(s):
        g = glyph(c)
        if i: cols.append([0] * font5.HEIGHT)       # 1 px gap (holds the shadow)
        for x in range(len(g[0])): cols.append([g[y][x] for y in range(font5.HEIGHT)])
    W = len(cols) + 1
    ink = [[0] * W for _ in range(font5.HEIGHT + 1)]
    for x, col in enumerate(cols):
        for y in range(font5.HEIGHT): ink[y][x] = col[y]
    return ink

def draw(s, main, shadow):
    ink = text_mask(s)
    H, W = len(ink), len(ink[0])
    g = [[0] * W for _ in range(H)]
    for y in range(H):
        for x in range(W):
            if ink[y][x]:
                g[y][x] = main
                for dx, dy in ((1, 0), (0, 1), (1, 1)):
                    if y + dy < H and x + dx < W and not ink[y + dy][x + dx]: g[y + dy][x + dx] = shadow
    # trim empty columns at both ends
    used = [x for x in range(W) if any(g[y][x] for y in range(H))]
    return [row[used[0]:used[-1] + 1] for row in g]

def tiles_of(grid, x0, wpx):
    """column-major tiles of a 16-row slice [x0, x0+wpx)"""
    out = b''
    for tx in range(wpx // 8):
        for ty in range(2):
            for y in range(8):
                row = grid[ty * 8 + y]
                px = [row[x0 + tx * 8 + x] if x0 + tx * 8 + x < len(row) else 0 for x in range(8)]
                out += bytes((px[i] << 4) | px[i + 1] for i in range(0, 8, 2))
    return out

def key(p): return (p['x'], p['y'], p['a'], p['b'], p['c'], p['t'])

def ink_box(s, pieces):
    xs, ys = [], []
    for p in pieces:
        for y, row in enumerate(sy.piece_pixels(s, p)):
            for x, v in enumerate(row):
                if v: xs.append(p['x'] + x); ys.append(p['y'] + y)
    return min(xs), max(xs), min(ys), max(ys)

def build(name, data, text):
    s = sy.parse(data)
    fr = s['frames']
    s1 = set(map(key, fr[1]))
    icon = [p for p in fr[0] if key(p) in s1]
    txt0 = [p for p in fr[0] if key(p) not in s1]
    txt1 = [p for p in fr[1] if key(p) not in {key(q) for q in icon}]
    h0, h1 = collections.Counter(), collections.Counter()
    for h, ps in ((h0, txt0), (h1, txt1)):
        for p in ps:
            for row in sy.piece_pixels(s, p):
                for v in row:
                    if v: h[v] += 1
    shadow = (set(h0) & set(h1)) if h1 else None
    if h1:
        shadow = max(shadow, key=lambda c: h0[c])
        main0 = max((c for c in h0 if c != shadow), key=lambda c: h0[c])
        main1 = max((c for c in h1 if c != shadow), key=lambda c: h1[c])
    else:
        shadow, main0 = h0.most_common(2)[1][0], h0.most_common(1)[0][0]
        main1 = main0
    x0, x1, y0, y1 = ink_box(s, txt0)
    cx = (x0 + x1 + 1) / 2
    # caps rows 0..6, their shadow row 7 rests on the original text's bottom row
    g0 = draw(text, main0, shadow); g1 = draw(text, main1, shadow)
    W = len(g0[0])
    left = int(round(cx - W / 2))
    py = y1 - 7
    pad = lambda g: g + [[0] * W for _ in range(16 - len(g))]
    g0 = pad(g0); g1 = pad(g1)
    # tiles: icon first (copied), then normal text, then highlight text
    tiles = b''; icon_out = []
    for p in icon:
        n = (8 if p['b'] else 4) * (1 + (p['c'] & 3))
        icon_out.append(dict(p, t=len(tiles) // 128))
        assert len(tiles) % 128 == 0
        tiles += s['tiles'][p['t'] * 128:p['t'] * 128 + n * 32]
    layouts = []
    for g in (g0, g1):
        ps = []
        x = 0
        while x < W:
            rem = W - x
            wpx = 32 if rem > 16 else 16
            assert len(tiles) % 128 == 0
            ps.append(dict(y=py, x=left + x, a=0, b=1 if wpx == 32 else 0, c=0, t=len(tiles) // 128))
            tiles += tiles_of(g, x, wpx)
            x += wpx
        layouts.append(icon_out + ps)
    for L in layouts:
        assert len(L) <= 15
        for p in L: assert -128 <= p['x'] <= 127 and -128 <= p['y'] <= 127
    # frames
    body = b''
    for k in range(16):
        if fr[k]:
            for p in layouts[k % 2]:
                body += struct.pack('>hhHHHH', p['y'], p['x'], p['a'], p['b'], p['c'], p['t'])
        body += struct.pack('>hhH', 0, 0, 0xFFFF)
    out = s['head'] + data[0x3C:0x5C] + body + tiles
    out = struct.pack('>I', len(out)) + out
    info = dict(name=name, text=text, width=W, orig_width=x1 - x0 + 1, left=left, right=left + W - 1,
                y=py, pieces=len(layouts[0]) - len(icon_out), tiles=len(tiles) // 32,
                orig_tiles=len(s['tiles']) // 32, size=len(out), orig_size=len(data),
                colours=(main0, main1, shadow))
    assert len(out) <= MAXFILE, info
    return out, info

if __name__ == '__main__':
    if len(sys.argv) != 4:
        sys.exit('usage: python sy_make_labels.py <Original_Files/SY> <label_names.csv> <out_dir>\n'
                 'Draws every label named in label_names.csv from the original (compressed) .SY file and\n'
                 'writes the editable English bitmap <out_dir>/<NAME>.bmp (see sy_bmp.py).')
    src, names_csv, dst = sys.argv[1:4]
    os.makedirs(dst, exist_ok=True)
    for n, t in read_names(names_csv).items():
        data = lzss.decompress(open(os.path.join(src, n + '.SY'), 'rb').read())
        out, info = build(n, data, t)
        sy.parse(out)                            # sanity: re-parse
        sy_bmp.to_bmp(out, os.path.join(dst, n + '.bmp'))
        print('%-9s %-18s w=%3d (jp %3d) x=%4d..%4d pieces=%d tiles %3d (was %3d) size %4d' % (
            n, t, info['width'], info['orig_width'], info['left'], info['right'], info['pieces'],
            info['tiles'], info['orig_tiles'], info['size']))
