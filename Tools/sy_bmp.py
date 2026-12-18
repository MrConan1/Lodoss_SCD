"""Convert the .SY map labels between the game format and editable bitmaps.

    python sy_bmp.py to-bmp   <NAME.SY.dec or .bin> <NAME.bmp>
    python sy_bmp.py from-bmp <NAME.bmp> <Original_Files/SY/NAME.SY> <out NAME.SY.dec>

The bitmap (256 x 128, 16-colour indexed) shows the label as the game draws it:
    top half    (rows  0-63)   the normal label        (frames 0, 2, 4 ...)
    bottom half (rows 64-127)  the highlighted label   (frames 1, 3, 5 ...)
In each half the label's anchor point (the map position the game places it at) is pixel
(96, 16), so the picture may use x -96..159 and y -16..47 around it.

Colours are the label's own 16 palette entries, in the same order as in the game:
    index 0   transparent; shown as magenta (255, 0, 255)
    1-14      the label's palette
    15        light grey: the game always shows colour 15 as $CCC on the map
Draw only with these colours and keep the image in indexed (16- or 256-colour) mode, so every
pixel keeps its palette index.  An RGB image is accepted when every colour matches one of the
palette colours exactly (several entries can share a colour; then the lowest index is used).

from-bmp builds the sprite list the same way the English labels were made (sy_make_labels.py):
  * the icon pieces of the original Japanese file (castle, cave ...; pieces shared by the normal
    and highlighted frames) keep their size and place; their pixels come from the bitmap
    (normal half);
  * every other non-transparent pixel is text: its bounding box is covered with 32x16 sprites
    (a 16x16 one at the end when 16 pixels or fewer are left), row by row from the top-left;
  * tiles: icon, then normal text, then highlighted text; the header, palette and the number of
    frames (16, or 2 for the town labels) come from the original file.
Limits: 15 sprites per frame, sprite x -128..127, and the file under 4,096 bytes.
"""
import os, struct, sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import sy_format as sy

CW, CH = 256, 64          # canvas of one frame
OX, OY = 96, 16           # anchor point inside it
MAXFILE = 0x1000
TRANSPARENT = (255, 0, 255)


class SYError(Exception):
    pass


def bmp_palette(pal):
    out = [TRANSPARENT]
    for i in range(1, 16):
        out.append(sy.rgb(0x0CCC if i == 15 else pal[i]))
    return out


def piece_key(p):
    return (p['x'], p['y'], p['a'], p['b'], p['c'], p['t'])


def render_frame(s, f):
    """frame f -> CH rows x CW indices, sprite priority respected (first piece on top)"""
    g = [[0] * CW for _ in range(CH)]
    for p in reversed(s['frames'][f]):
        px = sy.piece_pixels(s, p)
        for y, row in enumerate(px):
            for x, v in enumerate(row):
                cx, cy = OX + p['x'] + x, OY + p['y'] + y
                if v and 0 <= cx < CW and 0 <= cy < CH:
                    g[cy][cx] = v
    return g


# ------------------------------------------------------------------ BMP writer (4 bpp, uncompressed)
def write_bmp4(path, rows, palette):
    h, w = len(rows), len(rows[0])
    stride = ((w + 1) // 2 + 3) & ~3
    pix = bytearray()
    for row in reversed(rows):
        line = bytearray((row[x] << 4) | (row[x + 1] if x + 1 < w else 0) for x in range(0, w, 2))
        pix += line + bytes(stride - len(line))
    pal = b''.join(bytes((b, g, r, 0)) for r, g, b in palette)
    off = 14 + 40 + len(pal)
    hdr = b'BM' + struct.pack('<IHHI', off + len(pix), 0, 0, off)
    info = struct.pack('<IiiHHIIiiII', 40, w, h, 1, 4, 0, len(pix), 2835, 2835, 16, 16)
    open(path, 'wb').write(hdr + info + pal + pix)


def to_bmp(dec, path):
    s = sy.parse(dec)
    used = [f for f in range(16) if s['frames'][f]]
    for f in used:
        for p in s['frames'][f]:
            w, h = sy.piece_size(p)
            if not (0 <= OX + p['x'] and OX + p['x'] + w <= CW and 0 <= OY + p['y'] and OY + p['y'] + h <= CH):
                raise SYError('a sprite lies outside the bitmap area')
    rows = render_frame(s, 0) + render_frame(s, 1 if len(used) > 1 else 0)
    write_bmp4(path, rows, bmp_palette(s['pal']))


# ------------------------------------------------------------------ BMP reader
def read_bmp(path, pal):
    try:
        from PIL import Image
    except ImportError:
        raise SYError('reading the label bitmaps needs Pillow: %s -m pip install pillow'
                      % ('py' if os.name == 'nt' else 'python3'))
    im = Image.open(path)
    if im.size != (CW, 2 * CH):
        raise SYError('%s: must be %dx%d, is %dx%d' % (path, CW, 2 * CH, im.size[0], im.size[1]))
    note = None
    if im.mode == 'P':
        idx = list(im.tobytes())
        if max(idx) > 15:
            raise SYError('%s: uses palette index %d; only 0-15 exist' % (path, max(idx)))
        bp = im.getpalette()[:48]
        want = [c for rgb in bmp_palette(pal) for c in rgb]
        if bp and len(bp) >= 48 and bp[3:48] != want[3:48]:
            note = 'its palette was changed; the pixels are read by index with the game palette'
    else:
        lut = {}
        for i, rgb in enumerate(bmp_palette(pal)):
            lut.setdefault(rgb, i)
        idx = []
        bad = set()
        raw = im.convert('RGB').tobytes()
        for c in (tuple(raw[i:i + 3]) for i in range(0, len(raw), 3)):
            if c in lut:
                idx.append(lut[c])
            else:
                bad.add(c); idx.append(0)
        if bad:
            raise SYError('%s: is not indexed and uses %d colour(s) that are not in the label palette, e.g. '
                          '%s.  Use only the palette colours (indexed mode).' % (path, len(bad), sorted(bad)[0]))
        note = 'not an indexed image; colours were matched to the palette by value'
    rows = [idx[y * CW:(y + 1) * CW] for y in range(2 * CH)]
    return rows[:CH], rows[CH:], note


# ------------------------------------------------------------------ BMP -> SY
def piece_tiles(grid, x0, y0, b, c, a):
    """tiles of a sprite whose top-left is at canvas (x0, y0); inverse of sy.piece_pixels"""
    tw = 4 if b else 2
    out = bytearray()
    for r in range(1 + (c & 3)):
        for k in range(tw * 2):
            tx, ty = k // 2, k % 2
            for y in range(8):
                row = []
                for x in range(8):
                    gx = tx * 8 + x
                    if a & 1:
                        gx = tw * 8 - 1 - gx
                    cx, cy = x0 + gx, y0 + 16 * r + ty * 8 + y
                    row.append(grid[cy][cx] if 0 <= cx < CW and 0 <= cy < CH else 0)
                out += bytes((row[i] << 4) | row[i + 1] for i in range(0, 8, 2))
    return bytes(out)


def from_bmp(path, orig_dec, name='?'):
    s = sy.parse(orig_dec)
    fr = s['frames']
    s1 = set(map(piece_key, fr[1]))
    icon = [p for p in fr[0] if piece_key(p) in s1]
    g0, g1, note = read_bmp(path, s['pal'])
    warnings = [('%s: %s' % (name, note))] if note else []
    covered = [[False] * CW for _ in range(CH)]
    for p in icon:
        w, h = sy.piece_size(p)
        for y in range(h):
            for x in range(w):
                cx, cy = OX + p['x'] + x, OY + p['y'] + y
                if 0 <= cx < CW and 0 <= cy < CH:
                    covered[cy][cx] = True
    tiles = bytearray()
    icon_out = []
    for p in icon:
        icon_out.append(dict(p, t=len(tiles) // 128))
        tiles += piece_tiles(g0, OX + p['x'], OY + p['y'], p['b'], p['c'], p['a'])
    if any(g0[y][x] != g1[y][x] for y in range(CH) for x in range(CW) if covered[y][x]):
        warnings.append('%s: the icon differs between the normal and highlighted halves; the normal one is used' % name)
    layouts = []
    for g in (g0, g1):
        pts = [(x, y) for y in range(CH) for x in range(CW) if g[y][x] and not covered[y][x]]
        ps = []
        if pts:
            x0 = min(p[0] for p in pts); x1 = max(p[0] for p in pts)
            y0 = min(p[1] for p in pts); y1 = max(p[1] for p in pts)
            W = x1 - x0 + 1
            for ry in range(y0, y1 + 1, 16):
                x = 0
                while x < W:
                    wpx = 32 if W - x > 16 else 16
                    t = piece_tiles(g, x0 + x, ry, 1 if wpx == 32 else 0, 0, 0)
                    if any(t):
                        ps.append(dict(y=ry - OY, x=x0 + x - OX, a=0, b=1 if wpx == 32 else 0, c=0, t=len(tiles) // 128))
                        tiles += t
                    x += wpx
        layouts.append(icon_out + ps)
    for L in layouts:
        if len(L) > 15:
            raise SYError('%s: %d sprites in one frame; the game allows 15' % (name, len(L)))
        for p in L:
            if not (-128 <= p['x'] <= 127 and -128 <= p['y'] <= 127):
                raise SYError('%s: a sprite starts at x %d, y %d; the game allows -128..127' % (name, p['x'], p['y']))
    body = b''
    for k in range(16):
        if fr[k]:
            for p in layouts[k % 2]:
                body += struct.pack('>hhHHHH', p['y'], p['x'], p['a'], p['b'], p['c'], p['t'])
        body += struct.pack('>hhH', 0, 0, 0xFFFF)
    out = s['head'] + orig_dec[0x3C:0x5C] + body + bytes(tiles)
    out = struct.pack('>I', len(out)) + out
    if len(out) > MAXFILE:
        raise SYError('%s: %d bytes decompressed; a .SY must stay under %d (it is loaded just below the '
                      'scene code)' % (name, len(out), MAXFILE))
    sy.parse(out)
    return out, warnings


def load_original(b):
    """original .SY, compressed (as on the disc) or already decompressed"""
    import lzss
    try:
        d = lzss.decompress(b)
        sy.parse(d)
        return d
    except Exception:
        sy.parse(b)
        return b


if __name__ == '__main__':
    a = sys.argv
    try:
        if len(a) == 4 and a[1] == 'to-bmp':
            to_bmp(open(a[2], 'rb').read(), a[3])
        elif len(a) == 5 and a[1] == 'from-bmp':
            orig = load_original(open(a[3], 'rb').read())
            out, warns = from_bmp(a[2], orig, os.path.basename(a[2]))
            for w in warns:
                print('warning:', w)
            open(a[4], 'wb').write(out)
        else:
            sys.exit(__doc__)
    except SYError as e:
        sys.exit('error: %s' % e)
