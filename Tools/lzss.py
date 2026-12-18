"""LZSS compression used by Record of Lodoss War (Sega CD) for .X .SY .BG .SP ... files.

    python lzss.py d <compressed> <out>      decompress
    python lzss.py c <plain> <out>           compress

File format
    bytes 0-3  big-endian size of the compressed stream that follows
    bytes 4-   Okumura-style LZSS: 4096-byte ring buffer pre-filled with 0, write position
               starting at 0xFEE; groups of one flag byte (LSB first, 1 = literal) and up to
               8 items; a reference is two bytes  pos & 0xFF, ((pos >> 4) & 0xF0) | (len - 3),
               len 3..18; no end marker.

The compressor is the same algorithm as the earlier xcomp.c, so its output is byte-for-byte
identical: the longest match at every position (the nearest one when several are equally
long), then an exact minimum-size parse over (position, items in the current flag group).
Stdlib only; the parse is the slow part, so build_all.py runs files in parallel and caches
the results.
"""
import sys

WINDOW = 4096
START = 0xFEE
INF = 1 << 30


def decompress(blob):
    size = int.from_bytes(blob[:4], 'big')
    src = blob[4:4 + size]
    ring = bytearray(WINDOW)
    r = START
    out = bytearray()
    i = 0
    n = len(src)
    while i < n:
        flags = src[i]; i += 1
        for bit in range(8):
            if i >= n:
                break
            if flags & (1 << bit):
                c = src[i]; i += 1
                out.append(c); ring[r] = c; r = (r + 1) & 0xFFF
            else:
                if i + 1 >= n:
                    i = n
                    break
                b1, b2 = src[i], src[i + 1]; i += 2
                pos = b1 | ((b2 & 0xF0) << 4)
                for k in range((b2 & 0x0F) + 3):
                    c = ring[(pos + k) & 0xFFF]
                    out.append(c); ring[r] = c; r = (r + 1) & 0xFFF
    return bytes(out)


def _longest_matches(data):
    """mlen[i], mdist[i]: longest match (3..18) at i and its smallest distance (1..4096)."""
    n = len(data)
    hist = bytes(WINDOW) + bytes(data) + bytes(19)
    mlen = bytearray(n)
    mdist = [0] * n
    # last[L][substring] = most recent start (hist index) of that substring of length L
    last = [None] * 19
    for L in range(3, 19):
        last[L] = {}
    lasts = [last[L] for L in range(3, 19)]

    def insert(j):
        for L, d in zip(range(3, 19), lasts):
            d[hist[j:j + L]] = j

    for j in range(WINDOW):            # the zero-filled ring before the data
        insert(j)
    for i in range(n):
        c = WINDOW + i
        maxl = n - i
        if maxl > 18:
            maxl = 18
        if maxl >= 3:
            lo = c - WINDOW
            j = last[3].get(hist[c:c + 3])
            if j is not None and j >= lo:
                # binary search the longest length that still has an occurrence in the window
                good, gj = 3, j
                a, b = 4, maxl
                while a <= b:
                    mid = (a + b) >> 1
                    jj = last[mid].get(hist[c:c + mid])
                    if jj is not None and jj >= lo:
                        good, gj = mid, jj
                        a = mid + 1
                    else:
                        b = mid - 1
                mlen[i] = good
                mdist[i] = c - gj
        insert(c)
    return mlen, mdist


def compress(data):
    n = len(data)
    mlen, mdist = _longest_matches(data)
    size = (n + 1) * 8
    cost = [INF] * size
    choice = bytearray(size)
    prevm = bytearray(size)
    cost[0] = 0
    for i in range(n):
        ml = mlen[i]
        b = i * 8
        for m in range(8):
            c = cost[b + m]
            if c >= INF:
                continue
            if m == 0:
                c += 1
            m2 = (m + 1) & 7
            idx = b + 8 + m2
            if c + 1 < cost[idx]:
                cost[idx] = c + 1; choice[idx] = 0; prevm[idx] = m
            if ml >= 3:
                c2 = c + 2
                idx = b + 24 + m2
                for l in range(3, ml + 1):
                    if c2 < cost[idx]:
                        cost[idx] = c2; choice[idx] = l; prevm[idx] = m
                    idx += 8
    best = INF; endm = 0
    for m in range(8):
        if cost[n * 8 + m] < best:
            best = cost[n * 8 + m]; endm = m
    items = []
    i, m = n, endm
    while i > 0:
        l = choice[i * 8 + m]
        step = l if l else 1
        pm = prevm[i * 8 + m]
        i -= step
        items.append((i, l))
        m = pm
    items.reverse()
    out = bytearray(4)
    flagpos = 0
    for k, (i, l) in enumerate(items):
        if k % 8 == 0:
            flagpos = len(out); out.append(0)
        if l == 0:
            out[flagpos] |= 1 << (k % 8)
            out.append(data[i])
        else:
            wp = (START + i) & 0xFFF
            pos = (wp - mdist[i]) & 0xFFF
            out.append(pos & 0xFF)
            out.append(((pos >> 4) & 0xF0) | (l - 3))
    out[0:4] = (len(out) - 4).to_bytes(4, 'big')
    return bytes(out)


if __name__ == '__main__':
    if len(sys.argv) != 4 or sys.argv[1] not in ('c', 'd'):
        sys.exit(__doc__)
    blob = open(sys.argv[2], 'rb').read()
    res = compress(blob) if sys.argv[1] == 'c' else decompress(blob)
    open(sys.argv[3], 'wb').write(res)
