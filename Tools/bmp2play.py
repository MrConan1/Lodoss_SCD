#!/usr/bin/env python3
"""bmp2play.py - put five 256x224 credit-screen bitmaps into PLAY.TSK (Record of Lodoss War, Sega CD).

Usage:
    python3 bmp2play.py IN_PLAY.TSK OUT_PLAY.TSK screen1.bmp screen2.bmp screen3.bmp screen4.bmp screen5.bmp

IN_PLAY.TSK can be the original Japanese file or an already-patched one. Screen order is the order
they appear in the opening: Original Work, Cast 1, Cast 2, Theme Songs, Copyright.

Bitmaps: 256x224. Indexed (palette) images use their palette indices directly as game colour indices
(0-15; text is 15 = white, 0 = black/transparent). Non-indexed images are converted: any pixel with
brightness >= 128 becomes 15, everything else 0.

What it does:
  1. decompresses PLAY.TSK (LZSS) to the 68000 program, loaded at 0x23B000;
  2. turns each bitmap into a 32x28 tile map + unique 4bpp 8x8 tiles (tile 0 = blank, at most 256 tiles,
     because the game always copies 256 tiles to VRAM 0x3020);
  3. compresses each screen with the game's LZSS and packs them back to back from 0x29EE to the end of
     the program, updating the five `lea.l <addr>,a0` pointers at 0x279A/0x27A6/0x27B0/0x27BA/0x27C4;
  4. recompresses the program, pads it to the original 13,331 bytes and writes OUT_PLAY.TSK;
  5. verifies the result: decompresses OUT_PLAY.TSK again, follows each pointer exactly as the game does,
     decodes every screen and checks it matches its bitmap pixel for pixel, and checks no program byte
     outside the pointers and the credit data changed.
"""
import sys
from collections import defaultdict
import numpy as np
from PIL import Image

BASE = 0x23B000                                  # load address of the decompressed program
REGION = 0x29EE                                  # start of credit-screen data in the program
LEA_OPERANDS = [0x279A, 0x27A6, 0x27B0, 0x27BA, 0x27C4]
FILE_SIZE = 13331                                # original PLAY.TSK size; output is padded to this
MW, MH = 32, 28                                  # map size in tiles (256x224)
MAX_TILES = 256


# ---------------------------------------------------------------- LZSS (game format)
# 4-byte big-endian stream length, then flag bytes (bit = 1 literal, LSB first) and 2-byte matches:
# byte0 = window pos low 8 bits, byte1 = pos high 4 bits << 4 | (length - 3). Window 4 KB, filled with 0,
# write position starts at 0xFEE.
def lz_decode(d):
    end = 4 + int.from_bytes(d[:4], 'big')
    out = bytearray(); win = bytearray(4096); r = 0xFEE; i = 4; flags = 0
    while i < end:
        flags >>= 1
        if not flags & 0x100:
            flags = d[i] | 0xFF00; i += 1
            if i >= end: break
        if flags & 1:
            c = d[i]; i += 1; out.append(c); win[r] = c; r = (r + 1) & 4095
        else:
            if i + 1 >= end: break
            a, b = d[i], d[i + 1]; i += 2
            p = a | ((b & 0xF0) << 4)
            for k in range((b & 0xF) + 3):
                c = win[(p + k) & 4095]; out.append(c); win[r] = c; r = (r + 1) & 4095
    return bytes(out)


def lz_encode(data):
    P = 4096
    s = bytes(P) + bytes(data); n = len(s)
    heads = defaultdict(list)
    heads[b'\0\0\0'] = list(range(P - 2048, P - 2))      # the zero-filled window
    def find(i):
        if i + 3 > n: return 0, 0
        best_l = best_j = 0; lo = i - 4095; cnt = 0
        for j in reversed(heads.get(s[i:i+3], ())):
            if j < lo: break
            l = 3
            while l < 18 and i + l < n and s[j + l] == s[i + l]: l += 1
            if l > best_l:
                best_l, best_j = l, j
                if l == 18: break
            cnt += 1
            if cnt > 256: break
        return best_l, best_j
    def add(i):
        if i + 3 <= n: heads[s[i:i+3]].append(i)
    items = []; i = P
    while i < n:
        l, j = find(i)
        if l >= 3 and find(i + 1)[0] > l + 1:            # lazy matching
            l = 0
        if l >= 3:
            items.append((j - P, l))
            for k in range(l): add(i + k)
            i += l
        else:
            items.append(s[i]); add(i); i += 1
    out = bytearray()
    for g in range(0, len(items), 8):
        flags = 0; body = bytearray()
        for b, it in enumerate(items[g:g+8]):
            if isinstance(it, int):
                flags |= 1 << b; body.append(it)
            else:
                p = (0xFEE + it[0]) & 0xFFF
                body += bytes((p & 0xFF, ((p >> 4) & 0xF0) | (it[1] - 3)))
        out.append(flags); out += body
    return len(out).to_bytes(4, 'big') + bytes(out)


# ---------------------------------------------------------------- screens
def load_bitmap(path):
    im = Image.open(path)
    if im.size != (MW * 8, MH * 8):
        sys.exit(f'{path}: must be {MW*8}x{MH*8}, is {im.size[0]}x{im.size[1]}')
    if im.mode == 'P':
        a = np.asarray(im, np.uint8)
        if a.max() > 15:
            sys.exit(f'{path}: uses palette index {a.max()}; only 0-15 are allowed')
    else:
        a = np.where(np.asarray(im.convert('L')) >= 128, 15, 0).astype(np.uint8)
        print(f'  note: {path} is not indexed; converted to white (15) on black (0)')
    return a


def pack(t):
    return ((t[:, 0::2] << 4) | t[:, 1::2]).astype(np.uint8).tobytes()


def build_screen(img):
    """Map + unique tiles. A tile that is a mirror image of an earlier one reuses it with the
    VDP's h-flip (bit 11) / v-flip (bit 12) flags, as the original screens do."""
    tiles = [bytes(32)]; lut = {bytes(32): 0}
    mp = np.zeros((MH, MW), '>u2')
    for ty in range(MH):
        for tx in range(MW):
            t = img[ty*8:ty*8+8, tx*8:tx*8+8]
            for flags, v in ((0, t), (0x800, t[:, ::-1]), (0x1000, t[::-1]), (0x1800, t[::-1, ::-1])):
                if pack(v) in lut:
                    mp[ty, tx] = lut[pack(v)] | flags
                    break
            else:
                lut[pack(t)] = len(tiles); tiles.append(pack(t))
                mp[ty, tx] = lut[pack(t)]
    if len(tiles) > MAX_TILES:
        raise ValueError(f'{len(tiles)} unique tiles; the game allows {MAX_TILES}')
    return mp.tobytes() + b''.join(tiles), len(tiles)


def decode_screen(data):
    """Render a decompressed screen the way the VDP would (tile index in bits 0-10, bit 11 h-flip, bit 12 v-flip)."""
    m = np.frombuffer(data[:MW*MH*2], '>u2').reshape(MH, MW)
    t = np.frombuffer(data[MW*MH*2:], np.uint8); t = t[:len(t)//32*32].reshape(-1, 8, 4)
    px = np.empty((len(t), 8, 8), np.uint8); px[:, :, 0::2] = t >> 4; px[:, :, 1::2] = t & 15
    img = np.zeros((MH*8, MW*8), np.uint8)
    for y in range(MH):
        for x in range(MW):
            w = int(m[y, x]); tile = px[w & 0x7FF]
            if w & 0x800: tile = tile[:, ::-1]
            if w & 0x1000: tile = tile[::-1]
            img[y*8:y*8+8, x*8:x*8+8] = tile
    return img


def screen_at(prog, k):
    a = int.from_bytes(prog[LEA_OPERANDS[k]:LEA_OPERANDS[k]+4], 'big') - BASE
    n = int.from_bytes(prog[a:a+4], 'big')
    return a, n, lz_decode(prog[a:a+4+n])


# ---------------------------------------------------------------- main
def main(argv):
    if len(argv) != 8:
        sys.exit(__doc__)
    src, dst, bmps = argv[1], argv[2], argv[3:]
    tsk = open(src, 'rb').read()
    prog = lz_decode(tsk)
    if len(prog) != 18894 or not all(0x41F9 == int.from_bytes(prog[o-2:o], 'big') for o in LEA_OPERANDS):
        sys.exit(f'{src} does not look like PLAY.TSK (unexpected size or code)')
    print(f'{src}: {len(tsk)} bytes -> program {len(prog)} bytes')

    new = bytearray(prog)
    new[REGION:] = bytes(len(prog) - REGION)
    pos = REGION; images = []
    for k, path in enumerate(bmps):
        img = load_bitmap(path); images.append(img)
        data, nt = build_screen(img)
        comp = lz_encode(data)
        if pos + len(comp) > len(new):
            sys.exit(f'screens do not fit: {path} would end at 0x{pos+len(comp):x}, space ends at 0x{len(new):x}')
        new[pos:pos+len(comp)] = comp
        new[LEA_OPERANDS[k]:LEA_OPERANDS[k]+4] = (BASE + pos).to_bytes(4, 'big')
        print(f'  screen {k+1}: {path}: {nt} tiles, {len(data)} bytes -> {len(comp)} compressed at 0x{BASE+pos:06X}')
        pos += len(comp); pos += pos & 1                 # word-align: the game reads with move.l
    print(f'  credit data uses 0x{REGION:X}-0x{pos:X}, {len(new)-pos} bytes free')

    out = lz_encode(bytes(new))
    if len(out) > FILE_SIZE:
        sys.exit(f'compressed PLAY.TSK is {len(out)} bytes, more than the original {FILE_SIZE}')
    out += bytes(FILE_SIZE - len(out))
    open(dst, 'wb').write(out)
    print(f'{dst}: {len(out)} bytes written')

    # ---- verify from the written file
    chk = lz_decode(open(dst, 'rb').read())
    assert chk == bytes(new), 'program does not survive the compression round trip'
    for k, img in enumerate(images):
        a, n, data = screen_at(chk, k)
        assert a % 2 == 0, f'screen {k+1} is not word-aligned'
        assert REGION <= a and a + 4 + n <= len(chk), f'screen {k+1} lies outside the credit region'
        assert len(data) - MW*MH*2 <= MAX_TILES * 32, f'screen {k+1} has too many tiles'
        assert (decode_screen(data) == img).all(), f'screen {k+1} does not match {bmps[k]}'
    changed = [i for i in range(REGION) if chk[i] != prog[i]]
    allowed = {o + j for o in LEA_OPERANDS for j in range(4)}
    assert set(changed) <= allowed, f'unexpected code change at {[hex(i) for i in changed if i not in allowed]}'
    print('verified: all 5 screens decode from the new PLAY.TSK exactly as in the bitmaps; '
          f'only the screen pointers changed in the code ({len(changed)} bytes)')


if __name__ == '__main__':
    main(sys.argv)
