"""Parse and render the .SY map-label sprite sets (decompressed).  Used by sy_make_labels.py."""
import struct

def w(d, o): return struct.unpack_from('>H', d, o)[0]
def sw(v): return v - 0x10000 if v & 0x8000 else v

def parse(d):
    size = struct.unpack_from('>I', d, 0)[0]
    assert size + 4 == len(d), (size, len(d))
    head = d[4:0x3C]
    pal = [w(d, 0x3C + 2 * i) for i in range(16)]
    o = 0x5C
    frames = []
    for f in range(16):
        pieces = []
        while True:
            y, x, a = sw(w(d, o)), sw(w(d, o + 2)), w(d, o + 4)
            if a == 0xFFFF:
                o += 6; break
            b, c, t = w(d, o + 6), w(d, o + 8), w(d, o + 10)
            pieces.append(dict(y=y, x=x, a=a, b=b, c=c, t=t))
            o += 12
        frames.append(pieces)
    tiles = d[o:]
    return dict(head=head, pal=pal, frames=frames, tiles=tiles, tile_off=o)

def rgb(c):
    return (((c >> 1) & 7) * 36, ((c >> 5) & 7) * 36, ((c >> 9) & 7) * 36)

def tile_px(tiles, n):
    b = tiles[32 * n:32 * n + 32]
    if len(b) < 32: b = b + bytes(32 - len(b))
    return [[(b[4 * y + x // 2] >> (4 * (1 - x % 2))) & 15 for x in range(8)] for y in range(8)]

def piece_size(p):
    return (32 if p['b'] else 16), 16 * (1 + (p['c'] & 3))

def piece_pixels(s, p):
    """pixel grid of a piece: b=1 -> 4x2 tiles (32x16) else 2x2; c = extra stacked rows (+8 tiles, +16 px).
    Tiles are column-major inside each sprite; a = h-flip."""
    tw = 4 if p['b'] else 2
    W, H = piece_size(p)
    g = [[0] * W for _ in range(H)]
    for r in range(1 + (p['c'] & 3)):
        for k in range(tw * 2):
            tx, ty = k // 2, k % 2
            t = tile_px(s['tiles'], p['t'] * 4 + 8 * r + k)
            for y in range(8):
                for x in range(8): g[16 * r + ty * 8 + y][tx * 8 + x] = t[y][x]
    if p['a'] & 1: g = [row[::-1] for row in g]
    return g

def frame_bbox(s, f):
    ps = s['frames'][f]
    if not ps: return None
    return (min(p['x'] for p in ps), min(p['y'] for p in ps), max(p['x'] + piece_size(p)[0] for p in ps), max(p['y'] + piece_size(p)[1] for p in ps))

def render(s, scale=3):
    from PIL import Image          # only for previews (pip install pillow)
    boxes = [frame_bbox(s, f) for f in range(16)]
    used = [f for f in range(16) if boxes[f]]
    W = max(b[2] - b[0] for b in (boxes[f] for f in used)) + 4
    H = sum(boxes[f][3] - boxes[f][1] + 4 for f in used)
    im = Image.new('RGB', (max(W, 8), max(H, 8)), (40, 40, 60)); y0 = 0
    for f in used:
        x0b, y0b, x1b, y1b = boxes[f]
        for p in s['frames'][f]:
            g = piece_pixels(s, p)
            for y in range(len(g)):
                for x in range(len(g[0])):
                    if g[y][x]: im.putpixel((2 + p['x'] - x0b + x, y0 + 2 + p['y'] - y0b + y), rgb(s['pal'][g[y][x]]))
        y0 += y1b - y0b + 4
    return im.resize((im.width * scale, im.height * scale), Image.NEAREST)
