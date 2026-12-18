#!/usr/bin/env python3
"""
bg_text.py - add text to the bottom of a Sega Genesis START.BG title screen.

    python bg_text.py START.BG bg_text.txt -o START_new.BG [--preview preview.png]

What it does
  1. Reads the ORIGINAL START.BG and decompresses it (LZSS).
  2. Reads a formatted text file (see bg_text.txt) describing the text to add.
  3. Draws the text into the image using colours from the image's own palette.
  4. Rebuilds the tile set / tilemap (new tiles are appended, originals untouched).
  5. Recompresses to a new .BG file (same LZSS format + 4-byte length header).

BG file layout (after LZSS decompression)
  32 bytes     palette, 16 x big-endian 0BGR words
  W*H*2 bytes  tilemap (W x H words; 32x28 for this file => 256x224 image)
  n*32 bytes   tiles, 8x8 pixels, 4 bits per pixel

LZSS variant: 4-byte big-endian compressed length, then flag bytes (LSB first,
1 = literal, 0 = 2-byte reference), 4096-byte zero-filled window, write pointer
starting at 0xFEE, 12-bit offset / 4-bit (length-3).

Requires: Python 3.8+ and Pillow >= 10.1 (only used to rasterise the text).

Text file format  (see bg_text.txt for an example)
  # comment                 lines starting with '#' are ignored
  key = value               settings (all optional):
      font_size   = 8       pixel size of the font
      font        = default 'default' or a path to a .ttf/.otf file
      baseline_y  = 221     y of the text baseline of the LAST row (0-223)
      gap         = 16      pixels between items on the same row
      line_spacing= 10      pixels between rows
      align       = center  center | left | right
      margin      = 4       left/right margin in pixels for left/right align
  [row]                     starts a new row (rows are listed top to bottom)
  text | colour             one item; items in a row are laid out left to right
  Colour is a name (yellow, gold, blue, red, white, green, darkblue, black,
  purple), a palette index (0-15), or #RRGGBB (nearest palette colour is used).
  If the file has no [row] lines, all items go on a single row.
"""
import argparse
import struct
import sys

try:
    from PIL import Image, ImageDraw, ImageFont
except ImportError:
    sys.exit("This script needs Pillow:  pip install pillow")

N, F, T = 4096, 18, 3          # LZSS window, max match, min match
R0 = N - F                      # initial write position (0xFEE)

# name -> RGB chosen so that the nearest palette entry of START.BG is the
# intended one (yellow = pal 6, gold = pal 5, blue = pal 14, red = pal 9, ...).
NAMED = {
    "yellow": (255, 255, 145), "gold": (218, 182, 72), "blue": (145, 182, 255),
    "red": (255, 0, 72), "white": (255, 255, 255), "green": (0, 218, 0),
    "darkblue": (0, 0, 145), "black": (0, 0, 0), "purple": (36, 0, 72),
}


# ----------------------------------------------------------------- LZSS ----
def lzss_decode(src):
    win = bytearray(N)
    r = R0
    out = bytearray()
    i = 0
    n = len(src)
    while i < n:
        flags = src[i]
        i += 1
        for b in range(8):
            if i >= n:
                break
            if flags >> b & 1:
                c = src[i]
                i += 1
                out.append(c)
                win[r] = c
                r = (r + 1) % N
            else:
                if i + 1 >= n:
                    break
                a, bb = src[i], src[i + 1]
                i += 2
                off = a | ((bb & 0xF0) << 4)
                for k in range((bb & 0x0F) + T):
                    c = win[(off + k) % N]
                    out.append(c)
                    win[r] = c
                    r = (r + 1) % N
    return bytes(out)


def lzss_encode(data):
    """Greedy LZSS using a 3-byte hash chain (fast enough for ~20 KB)."""
    data = bytes(data)
    n = len(data)
    V = bytes(N) + data               # virtual stream: zeroed window + data
    chains = {}
    ins = 0
    out = bytearray()
    i = 0
    while i < n:
        flag_pos = len(out)
        out.append(0)
        flag = 0
        for b in range(8):
            if i >= n:
                break
            c = N + i
            while ins < c:            # index every position before c
                if ins + 2 < len(V):
                    chains.setdefault(V[ins:ins + 3], []).append(ins)
                ins += 1
            best, best_s = 0, 0
            if n - i >= T:
                maxk = min(F, n - i)
                for s in reversed(chains.get(V[c:c + 3], ())):
                    if s < c - N + F:         # stay clear of the write pointer
                        break
                    k = 3
                    while k < maxk and V[s + k] == V[c + k]:
                        k += 1
                    if k > best:
                        best, best_s = k, s
                        if k == maxk:
                            break
            if best >= T:
                off = (best_s - F) % N        # ring index of virtual pos s
                out += bytes((off & 0xFF, ((off >> 4) & 0xF0) | (best - T)))
                i += best
            else:
                flag |= 1 << b
                out.append(data[i])
                i += 1
        out[flag_pos] = flag
    return bytes(out)


# ------------------------------------------------------------ BG format ----
def parse_bg(raw, map_size=None):
    if len(raw) < 8:
        sys.exit("File too small to be a BG file.")
    hdr = struct.unpack(">I", raw[:4])[0]
    if hdr != len(raw) - 4:
        print(f"warning: header says {hdr} compressed bytes but file has "
              f"{len(raw) - 4}; continuing anyway", file=sys.stderr)
    data = lzss_decode(raw[4:])
    cands = [map_size] if map_size else [(32, 28), (40, 28), (32, 30), (40, 30)]
    for W, H in cands:
        body = len(data) - 32 - W * H * 2
        if body < 0 or body % 32:
            continue
        tm = list(struct.unpack(f">{W * H}H", data[32:32 + W * H * 2]))
        nt = body // 32
        if max(t & 0x7FF for t in tm) < nt:
            break
    else:
        sys.exit("Could not work out the tilemap size; try --map-size WxH")
    pal = list(struct.unpack(">16H", data[:32]))
    base = 32 + W * H * 2
    tiles = []
    for k in range(nt):
        px = []
        for byte in data[base + k * 32: base + k * 32 + 32]:
            px += (byte >> 4, byte & 15)
        tiles.append(tuple(px))
    return pal, tm, tiles, W, H


def build_bg(pal, tm, tiles):
    out = bytearray(struct.pack(">16H", *pal))
    out += struct.pack(f">{len(tm)}H", *tm)
    for t in tiles:
        out += bytes(t[i] << 4 | t[i + 1] for i in range(0, 64, 2))
    comp = lzss_encode(out)
    if lzss_decode(comp) != bytes(out):
        sys.exit("internal error: compression round-trip failed")
    return struct.pack(">I", len(comp)) + comp, bytes(out)


def pal_rgb(w):
    return ((w & 0xE) * 255 // 14, ((w >> 4) & 0xE) * 255 // 14,
            ((w >> 8) & 0xE) * 255 // 14)


# ------------------------------------------------------------ text file ----
def parse_textfile(path):
    cfg = dict(font_size=8, font="default", baseline_y=221, gap=16,
               line_spacing=10, align="center", margin=4)
    rows, cur = [], []
    with open(path, encoding="utf-8-sig") as fh:
        for ln, line in enumerate(fh, 1):
            line = line.rstrip("\r\n")
            s = line.strip()
            if not s or s.startswith("#"):
                continue
            if s.lower() == "[row]":
                if cur:
                    rows.append(cur)
                cur = []
            elif "=" in s and s.split("=", 1)[0].strip().lower() in cfg:
                k, v = (x.strip() for x in s.split("=", 1))
                k = k.lower()
                v = v.split("#", 1)[0].strip()      # allow trailing comments
                try:
                    cfg[k] = v if k in ("font", "align") else int(v)
                except ValueError:
                    sys.exit(f"{path}:{ln}: '{k}' needs a whole number, got '{v}'")
            elif "|" in line:
                text, color = line.rsplit("|", 1)
                cur.append((text.strip(), color.strip()))
            else:
                sys.exit(f"{path}:{ln}: expected 'text | colour', "
                         f"'key = value' or '[row]'")
    if cur:
        rows.append(cur)
    if cfg["align"] not in ("center", "left", "right"):
        sys.exit("align must be center, left or right")
    return cfg, rows


def resolve_color(spec, pal):
    s = spec.strip().lower()
    if s.isdigit():
        if not 0 <= int(s) <= 15:
            sys.exit(f"palette index out of range: {spec}")
        return int(s)
    if s in NAMED:
        rgb = NAMED[s]
    elif s.startswith("#") and len(s) == 7:
        rgb = tuple(int(s[i:i + 2], 16) for i in (1, 3, 5))
    else:
        sys.exit(f"unknown colour '{spec}'")
    return min(range(16),
               key=lambda i: sum((a - b) ** 2 for a, b in zip(pal_rgb(pal[i]), rgb)))


def load_font(cfg):
    try:
        if cfg["font"].lower() == "default":
            return ImageFont.load_default(size=cfg["font_size"])
        return ImageFont.truetype(cfg["font"], cfg["font_size"])
    except (TypeError, OSError) as e:
        sys.exit(f"Could not load font ({e}). Pillow >= 10.1 is needed for the "
                 f"built-in font; or set  font = /path/to/font.ttf")


def render(text, font, size):
    """Return (mask, top) - 1-bit mask cropped to the ink, top = rows above baseline."""
    base = size * 2
    # getlength() under-measures in 1-bit mode, so leave plenty of slack
    im = Image.new("L", (int(font.getlength(text) * 1.5) + size * 4 + 16, size * 3), 0)
    d = ImageDraw.Draw(im)
    d.fontmode = "1"                                   # no anti-aliasing
    d.text((8, base), text, font=font, fill=255, anchor="ls")
    box = im.getbbox()
    if not box:
        return None, 0
    return im.crop(box), base - box[1]


# ----------------------------------------------------------------- main ----
def main():
    ap = argparse.ArgumentParser(description=__doc__.split("\n\n")[0])
    ap.add_argument("bg", help="original START.BG")
    ap.add_argument("textfile", help="formatted text file (see bg_text.txt)")
    ap.add_argument("-o", "--output", default="START_new.BG")
    ap.add_argument("--preview", help="also save a PNG preview (native size)")
    ap.add_argument("--map-size", help="tilemap size WxH if auto-detect fails")
    a = ap.parse_args()

    ms = tuple(int(x) for x in a.map_size.lower().split("x")) if a.map_size else None
    pal, tm, tiles, W, H = parse_bg(open(a.bg, "rb").read(), ms)
    cfg, rows = parse_textfile(a.textfile)
    PW, PH = W * 8, H * 8

    # original tilemap -> index image (honours H/V flip bits)
    idx = [[0] * PW for _ in range(PH)]
    for ty in range(H):
        for tx in range(W):
            e = tm[ty * W + tx]
            t = tiles[e & 0x7FF]
            for y in range(8):
                for x in range(8):
                    sx = 7 - x if e & 0x0800 else x
                    sy = 7 - y if e & 0x1000 else y
                    idx[ty * 8 + y][tx * 8 + x] = t[sy * 8 + sx]
    orig = [row[:] for row in idx]

    # draw text
    font = load_font(cfg)
    for r, row in enumerate(rows):
        items = []
        for text, color in row:
            mask, top = render(text, font, cfg["font_size"])
            if mask:
                items.append((mask, top, resolve_color(color, pal)))
        if not items:
            continue
        total = sum(m.width for m, _, _ in items) + cfg["gap"] * (len(items) - 1)
        x = {"center": (PW - total) // 2, "left": cfg["margin"],
             "right": PW - cfg["margin"] - total}[cfg["align"]]
        base_y = cfg["baseline_y"] - (len(rows) - 1 - r) * cfg["line_spacing"]
        for mask, top, ci in items:
            for yy in range(mask.height):
                for xx in range(mask.width):
                    px, py = x + xx, base_y - top + yy
                    if mask.getpixel((xx, yy)):
                        if 0 <= px < PW and 0 <= py < PH:
                            idx[py][px] = ci
                        else:
                            print("warning: text pixel off-screen, clipped",
                                  file=sys.stderr)
            x += mask.width + cfg["gap"]

    # rebuild tilemap: only touched cells change; new tiles are appended
    lookup = {t: i for i, t in enumerate(tiles)}
    new_tiles, new_tm, added = list(tiles), tm[:], 0
    for ty in range(H):
        for tx in range(W):
            cell = tuple(idx[ty * 8 + y][tx * 8 + x] for y in range(8) for x in range(8))
            was = tuple(orig[ty * 8 + y][tx * 8 + x] for y in range(8) for x in range(8))
            if cell == was:
                continue
            if cell not in lookup:
                lookup[cell] = len(new_tiles)
                new_tiles.append(cell)
                added += 1
            if lookup[cell] > 0x7FF:
                sys.exit("too many tiles (limit 2048)")
            e = tm[ty * W + tx]
            new_tm[ty * W + tx] = (e & 0xE000) | lookup[cell]   # keep pal/priority, clear flips

    bg, raw = build_bg(pal, new_tm, new_tiles)
    open(a.output, "wb").write(bg)
    print(f"wrote {a.output}: {len(bg)} bytes ({len(raw)} raw), "
          f"{added} tile(s) added, {len(new_tiles)} tiles total")

    if a.preview:
        img = Image.new("RGB", (PW, PH))
        img.putdata([pal_rgb(pal[v]) for row in idx for v in row])
        img.save(a.preview)
        print("preview:", a.preview)


if __name__ == "__main__":
    main()
