"""Choose a new 152-entry text dictionary from the laid-out English text.

    python x_dictionary_build.py <Build/tmp/X_layout> <out dictionary.txt>

Normally not needed: Translation/dictionary.txt works for any text, it only decides how well
the text is compressed.  After large rewrites a new dictionary can save disc space.  Run it
through build_lodoss_patches.bat --new-dictionary (it lays the text out, writes
Translation/dictionary.txt with this tool, and builds with it).  The .X files and 1216.FNT
are always built from the same dictionary, so a new one changes all of them.

Method (as in the earlier xtext.c):
  text of every dialogue/engine row is cut at control bytes into runs of printable
  characters; each different run is counted once per occurrence (so the common script, which
  is in every .X file, weighs 121 times).
  1. byte-pair encoding: repeatedly take the most frequent adjacent pair of plain characters
     and merge it, until 152 pairs are chosen;
  2. refinement against the exact optimal encoding: add the unused pair (among the 64 most
     frequent) that saves most; when the table is full, swap it for the chosen pair whose
     removal costs least, while the total gets smaller (at most 200 rounds);
  3. the pairs are ordered by use and get the codes 05-09 0B-1E 80 82-FF in that order.
"""
import sys, os, glob, csv, io

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from x_text_insert import text_to_bytes, is_dict_code, XError

DICT_MAX = 152
CODES = [b for b in range(256) if is_dict_code(b)]


def pidx(a, b):
    return (a - 0x20) * 95 + (b - 0x20)


def pairable(c):
    return 0x20 <= c <= 0x7E


def collect(rows_iter):
    segs = {}
    total = 0
    for ts, newt in rows_iter:
        dlg = ts == 'dialogue'
        if not newt or (not dlg and ts != 'engine'):
            continue
        b = text_to_bytes(newt, dlg, 'text')
        if b is None:
            continue
        total += len(b)
        i = 0; n = len(b)
        while i < n:
            while i < n and not pairable(b[i]):
                i += 1
            j = i
            while j < n and pairable(b[j]):
                j += 1
            if j - i >= 2:
                s = bytes(b[i:j])
                segs[s] = segs.get(s, 0) + 1
            i = j
    return list(segs.items()), total


def seg_cost(s, on):
    n = len(s)
    c1 = c2 = 0                      # cost[i+1], cost[i+2]
    for i in range(n - 1, -1, -1):
        c = c1 + 1
        if i + 1 < n and on[pidx(s[i], s[i + 1])] and c2 + 1 < c:
            c = c2 + 1
        c2, c1 = c1, c
    return c1


def build(segs, total):
    NP = 95 * 95
    on = bytearray(NP)
    # 1: BPE
    toks = [list(s) for s, _ in segs]
    counts = [c for _, c in segs]
    chosen = 0
    while chosen < DICT_MAX:
        freq = [0] * NP
        for t, c in zip(toks, counts):
            for i in range(len(t) - 1):
                if t[i] < 0x100 and t[i + 1] < 0x100:
                    freq[pidx(t[i], t[i + 1])] += c
        best = -1
        for p in range(NP):
            if not on[p] and freq[p] >= 2 and (best < 0 or freq[p] > freq[best]):
                best = p
        if best < 0:
            break
        on[best] = 1; chosen += 1
        a, b = 0x20 + best // 95, 0x20 + best % 95
        for k, t in enumerate(toks):
            o = []; i = 0
            while i < len(t):
                if i + 1 < len(t) and t[i] == a and t[i + 1] == b:
                    o.append(0x100 + best); i += 2
                else:
                    o.append(t[i]); i += 1
            toks[k] = o
    # 2: refinement; cost per segment is cached, a pair change only touches segments holding it
    holders = {}
    rawfreq = [0] * NP
    for k, (s, c) in enumerate(segs):
        seen = set()
        for i in range(len(s) - 1):
            p = pidx(s[i], s[i + 1])
            rawfreq[p] += c
            seen.add(p)
        for p in seen:
            holders.setdefault(p, []).append(k)
    segc = [seg_cost(s, on) for s, _ in segs]
    cost = sum(sc * c for sc, (_, c) in zip(segc, segs))

    def trial(changes):
        """total cost with the pairs in changes toggled"""
        for p in changes:
            on[p] ^= 1
        touched = set()
        for p in changes:
            touched.update(holders.get(p, ()))
        delta = 0
        for k in touched:
            s, c = segs[k]
            delta += (seg_cost(s, on) - segc[k]) * c
        for p in changes:
            on[p] ^= 1
        return cost + delta

    def commit(changes):
        nonlocal cost
        for p in changes:
            on[p] ^= 1
        touched = set()
        for p in changes:
            touched.update(holders.get(p, ()))
        for k in touched:
            s, c = segs[k]
            nc = seg_cost(s, on)
            cost += (nc - segc[k]) * c
            segc[k] = nc

    for _ in range(200):
        cand = sorted((p for p in range(NP) if not on[p] and rawfreq[p] >= 2), key=lambda p: (-rawfreq[p], p))[:64]
        if not cand:
            break
        best_add, best_cost = -1, cost
        for p in cand:
            c = trial([p])
            if c < best_cost:
                best_cost, best_add = c, p
        if best_add < 0:
            break
        if chosen < DICT_MAX:
            commit([best_add]); chosen += 1
            continue
        before = cost
        commit([best_add])
        worst, worst_cost = -1, 0
        for p in range(NP):
            if not on[p] or p == best_add:
                continue
            c = trial([p])
            if worst < 0 or c < worst_cost:
                worst, worst_cost = p, c
        if worst >= 0 and worst_cost < before:
            commit([worst])
        else:
            commit([best_add])
            break
    # 3: order by use
    uses = [0] * NP
    for s, c in segs:
        n = len(s)
        cost_ = [0] * (n + 2); take = bytearray(n + 1)
        for i in range(n - 1, -1, -1):
            v = cost_[i + 1] + 1; take[i] = 0
            if i + 1 < n and on[pidx(s[i], s[i + 1])] and cost_[i + 2] + 1 < v:
                v = cost_[i + 2] + 1; take[i] = 1
            cost_[i] = v
        i = 0
        while i < n:
            if take[i]:
                uses[pidx(s[i], s[i + 1])] += c; i += 2
            else:
                i += 1
    ents = []
    for p in sorted((p for p in range(NP) if on[p] and uses[p]), key=lambda p: (-uses[p], p)):
        ents.append((CODES[len(ents)], 0x20 + p // 95, 0x20 + p % 95, uses[p]))
    pairable_raw = sum(len(s) * c for s, c in segs)
    after = total - (pairable_raw - sum(seg_cost(s, on) * c for s, c in segs))
    return ents, after


def write(path, ents, total, after, files):
    with open(path, 'w', newline='\n', encoding='latin-1') as f:
        f.write('# xtext dictionary - Record of Lodoss War (Sega CD), variable-width ASCII printer\n')
        f.write('# Built by x_dictionary_build.py from character-pair frequencies (byte-pair encoding, then refined '
                'against the exact optimal encoding).\n')
        f.write('# Built from %d CSV file(s): dialogue/engine text %d bytes, %d bytes with this table (%.1f%% smaller).\n'
                % (files, total, after, 100.0 * (total - after) / total if total else 0))
        f.write('#\n# One entry per line:  CODE  FIRST  SECOND  "text"  uses\n')
        f.write('# CODE is the byte written into the text; FIRST and SECOND are the two ASCII bytes it prints.\n')
        f.write('# Only the three hex numbers are read back; the rest of the line is a comment.\n')
        f.write('# Usable codes: 05-09 0B-1E 80 82-FF (152).  Codes 00-04, 0A, 1F, 20-7F and 81 are reserved.\n')
        f.write('# The table goes into 1216.FNT at file offset 0x0970 + 2*CODE (sub-CPU $15970).\n#\n')
        for c, a, b, u in ents:
            f.write('%02X %02X %02X  "%c%c"  %d\n' % (c, a, b, a, b, u))


def build_from_rows(per_file_rows, out_path):
    """per_file_rows: list of row lists (laid-out CSV rows)"""
    segs, total = collect((r.get('type', ''), r.get('new_text', '')) for rows in per_file_rows for r in rows)
    if not segs:
        raise XError('no dialogue or engine text found')
    ents, after = build(segs, total)
    write(out_path, ents, total, after, len(per_file_rows))
    return len(ents), total, after


if __name__ == '__main__':
    if len(sys.argv) != 3:
        sys.exit(__doc__)
    allrows = []
    for f in sorted(glob.glob(os.path.join(sys.argv[1], '*.csv'))):
        allrows.append(list(csv.DictReader(io.StringIO(open(f, 'rb').read().decode('utf-8-sig'), newline=''))))
    n, total, after = build_from_rows(allrows, sys.argv[2])
    print('%d entries; text %d -> %d bytes' % (n, total, after))
