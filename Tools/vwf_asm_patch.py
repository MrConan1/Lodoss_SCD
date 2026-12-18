"""Patch MSTART.BIN and SSTART.BIN and build the code/table part of 1216.FNT.

    python vwf_asm_patch.py <Original_Files> <font.bin> <STARTUP.X.csv> <out_dir> [listing_dir]

Writes <out_dir>/MSTART.BIN, SSTART.BIN and 1216_nodict.FNT (font + sub-CPU printer code;
the dictionary is added by fnt_dictionary.py).  The 68000 sources are in Tools/asm/:
  sub_vwf.s     sub-CPU variable-width printer (lives in 1216.FNT at sub address $15900)
  main_vwf.s    main-CPU side of the printer, file select strings, battle code fixes
  status_8x8.s  8x8 status screen text (pool names, item abbreviations)
The English text inside MSTART/SSTART is fixed here (see Docs/MSTART_SSTART_English_Text.txt).
1216.FNT is built from scratch: glyphs of the dialogue font (0x000-0x8FF) followed by the
assembled sub-CPU code and tables; the original 1216.FNT is not needed.
"""
import sys, os, json
HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
from asm68k import Asm

if len(sys.argv) not in (5, 6):
    sys.exit(__doc__)
ORIG, FONT_PATH, STARTUP_CSV, OUT = sys.argv[1:5]
LIST = sys.argv[5] if len(sys.argv) == 6 else None
ASM = os.path.join(HERE, 'asm')
FONT = open(FONT_PATH, 'rb').read()   # 96 glyphs $20-$7F, 12x16 1bpp, left-justified
MST = bytearray(open(os.path.join(ORIG, 'MSTART.BIN'), 'rb').read())
SST = bytearray(open(os.path.join(ORIG, 'SSTART.BIN'), 'rb').read())
MBASE = 0xFF0000 - 0x1AA4            # MSTART file offset = address - MBASE
SPACE_W = 3                          # space: 3 px + 1 px gap = 4 px between words

# ---------------------------------------------------------------- glyph widths
def glyph_rows(data, g):
    bits = int.from_bytes(data[g * 24:g * 24 + 24], 'big')
    return [(bits >> (192 - 12 * (y + 1))) & 0xFFF for y in range(16)]

glyphs = FONT                        # ($7F is an arrow; the text never uses it)
assert len(FONT) == 96 * 24
widths = []
for g in range(96):
    o = 0
    for r in glyph_rows(glyphs, g):
        o |= r
    w = max((x + 1 for x in range(12) if o & (1 << (11 - x))), default=0)
    widths.append(w if w else SPACE_W)

# ---------------------------------------------------------------- sub CPU part (font file)
sub = Asm()
schunks = sub.assemble(open(os.path.join(ASM, 'sub_vwf.s'), encoding='utf-8').read())
assert list(schunks) == [0x15900], schunks.keys()
sbin = bytearray(schunks[0x15900])
WOFF = sub.sym['WIDTHS'] - 0x15900
sbin[WOFF:WOFF + 96] = bytes(widths)
assert sub.sym['CodeEnd'] <= 0x17000, hex(sub.sym['CodeEnd'])
assert sub.sym['DICT'] == 0x15970 and sub.sym['WIDTHS'] == 0x15910
FNT = glyphs + bytes(sbin)
assert len(glyphs) == 0x900

# ---------------------------------------------------------------- sub program patch
cmd6 = sub.sym['Cmd6']
assert SST[0x82:0x84] == b'\x60\x00'          # bra.w at $10082 (command 6)
SST[0x84:0x86] = ((cmd6 - 0x10084) & 0xFFFF).to_bytes(2, 'big')

# ---------------------------------------------------------------- main CPU part
main = Asm()
mchunks = main.assemble(open(os.path.join(ASM, 'main_vwf.s'), encoding='utf-8').read())
S = main.sym
limits = [('RegionA_End', 0xFF4ABE), ('RegionB_End', 0xFF4EB6), ('NameConv_End', 0xFF4B0A), ('Battle_End', 0xFF25E4)]
for name, lim in limits:
    assert S[name] <= lim, '%s at %X > %X' % (name, S[name], lim)
assert S['T_Copy'] == 0xFF26D0
for a, data in mchunks.items():
    MST[a - MBASE:a - MBASE + len(data)] = data
# T_Append must have landed at $FF26D8
assert MST[0xFF26D8 - MBASE:0xFF26DA - MBASE] == b'\x4a\x11', MST[0xFF26D8 - MBASE:0xFF26DA - MBASE].hex()

# ---------------------------------------------------------------- spell names
SPELLS = ['WEAPON', 'ENERGY BOLT', 'SHIELD', 'ENCHANT WEAPON', 'SLEEP CLOUD', 'SPIDER WEB', 'FIREBALL',
          'BLIZZARD', 'TURN UNDEAD', 'HEALING', 'CURE', 'CURE WOUNDS', 'REGENERATE', 'REFRESH', 'FROST',
          'SUMMON ELEMENTAL', 'ICE STORM', 'SALAMANDER ATTACK', 'SALAMANDER ENCH', 'SYLPH ATTACK',
          'UNDINE HEALING', 'GNOME SHIELD', 'GNOME ATTACK', 'SYLPH REFRESH', 'UNDINE ATTACK',
          'POTION', 'POTION', 'POTION']
TABLE = 0xFF5B3C
def rd32(a):
    return int.from_bytes(MST[a - MBASE:a - MBASE + 4], 'big')
old = [rd32(TABLE + 4 * i) for i in range(28)]
# every long in MSTART that points at one of the old strings
refs = {v: [] for v in old}
for o in range(0x1AA4, len(MST) - 3, 2):
    v = int.from_bytes(MST[o:o + 4], 'big')
    if v in refs:
        refs[v].append(o + MBASE)
# free space: unused tails of the patched regions, the old katakana list, the old spell strings
holes = [(S['RegionA_End'], 0xFF4ABE), (S['RegionB_End'], 0xFF4EB6), (S['NameConv_End'], 0xFF4B0A),
         (0xFF4B32, 0xFF4BA6), (S['Battle_End'], 0xFF25E4)]
def strend(a):
    while MST[a - MBASE]:
        a += 1
    return a + 1
clusters = {}
for v in sorted(set(old)):
    e = strend(v)
    for k in list(clusters):
        if clusters[k] == v:          # contiguous with an earlier string
            clusters[k] = e
            break
    else:
        clusters[v] = e
holes += sorted(clusters.items())
holes = [[a, b] for a, b in holes if b > a]
uniq = sorted(set(SPELLS), key=lambda s: (-len(s), s))   # deterministic order
placed = {}
for s in uniq:
    need = len(s) + 1
    for h in holes:
        if h[1] - h[0] >= need:
            placed[s] = h[0]
            h[0] += need
            break
    else:
        raise SystemExit('no room for spell name ' + s)
old_strings = {}
for v in old:                          # blank the old strings first (they are free space now)
    e = strend(v)
    old_strings[v] = bytes(MST[v - MBASE:e - MBASE])
for v in old:
    e = v + len(old_strings[v])
    MST[v - MBASE:e - MBASE] = bytes(e - v)
for s, a in placed.items():
    MST[a - MBASE:a - MBASE + len(s) + 1] = s.encode() + b'\0'
ptr_patches = []
for i, v in enumerate(old):
    for r in refs[v]:
        MST[r - MBASE:r - MBASE + 4] = placed[SPELLS[i]].to_bytes(4, 'big')
        ptr_patches.append((hex(r), SPELLS[i], hex(placed[SPELLS[i]])))


# ---------------------------------------------------------------- 8x8 text path (status screen etc.)
st = Asm()
stchunks = st.assemble(open(os.path.join(ASM, 'status_8x8.s'), encoding='utf-8').read())
ST = st.sym
assert ST['Status_End'] <= 0xFF4D26, hex(ST['Status_End'])
for a, data in stchunks.items():
    MST[a - MBASE:a - MBASE + len(data)] = data
def patch(addr, old, new):
    o = addr - MBASE
    assert MST[o:o + len(old)] == old, '%X: %s' % (addr, MST[o:o + len(old)].hex())
    assert len(old) == len(new)
    MST[o:o + len(new)] = new
def bsr_to(at, target):
    patch(at, b'\x61\x00' + MST[at - MBASE + 2:at - MBASE + 4], b'\x61\x00' + ((target - at - 2) & 0xFFFF).to_bytes(2, 'big'))
# the old calls all went to PoolName_ToBytes at $FF3A14
for at in (0xFF4F2E, 0xFF520E, 0xFF5216, 0xFF5242):
    assert (at + 2 + int.from_bytes(MST[at - MBASE + 2:at - MBASE + 4], 'big', signed=True)) & 0xFFFFFF == 0xFF3A14
bsr_to(0xFF4F2E, ST['PoolCap9'])          # character name
bsr_to(0xFF520E, ST['PoolCap22'])         # equipment line
bsr_to(0xFF5216, ST['PoolCap22'])         # empty equipment line (pool string 9)
bsr_to(0xFF5242, ST['PoolCap13'])         # item list column (12 cells, PoolItem)
# the status-screen abbreviation table (status_8x8.s, PoolItem) names pool strings by number;
# warn if the translation renamed one of them (the status screen would show the old abbreviation)
import csv, io
_pool = [r['new_text'] for r in csv.DictReader(io.StringIO(open(STARTUP_CSV, 'rb').read().decode('utf-8-sig', errors='replace'), newline=''))
         if r['type'] == 'pool']
for _n, _full in ((67, 'Leather Armor'), (97, 'Resist Ring+1'), (98, 'Resist Ring+2'), (100, 'Speed Boots+1'), (101, 'Speed Boots+2')):
    if len(_pool) < _n or _pool[_n - 1] != _full:
        print('warning: pool string %d is now %r, but the status screen abbreviation in Tools/asm/status_8x8.s '
              'was made for %r' % (_n, _pool[_n - 1] if len(_pool) >= _n else None, _full))
patch(0xFF4F24, bytes.fromhex('3f3c0006'), bytes.fromhex('3f3c0009'))   # name field: blank 9 cells, not 6
for at in (0xFF513A, 0xFF514A, 0xFF515A, 0xFF516A, 0xFF517A, 0xFF518A): # equipment lines: blank 22, not 13
    patch(at, bytes.fromhex('3f3c000d'), bytes.fromhex('3f3c0016'))
# status template ($FF526A-$FF54A9): English labels, every field stays at its address
def tpl(addr, old, new):
    old = old.encode('cp932') if isinstance(old, str) else old
    new = new.encode('ascii')
    patch(addr, old, new)
tpl(0xFF5270, 'ﾃﾞｨｰﾄﾞ LEVEL', '          LV')       # name field 9 cells ($FF5270-$FF5278), "LV" before the level digits
tpl(0xFF5300, '-- ｿｳﾋﾞ --', '-- GEAR --')
tpl(0xFF530B, ' ﾌﾞｷ:', ' WPN:')
tpl(0xFF5328, ' ﾀﾃ :', ' SHD:')
tpl(0xFF5345, ' ﾖﾛｲ:', ' ARM:')
tpl(0xFF5362, ' ｱｼ :', ' FT :')
tpl(0xFF537F, ' ｳﾃﾞ:', ' HND:')
tpl(0xFF539C, ' ｿﾉﾀ:', ' ACC:')
tpl(0xFF53B9, '-- ｱｲﾃﾑ --', '-- ITEM --')
tpl(0xFF5438, '-- ｷﾞﾉｳ ﾚﾍﾞﾙ --', '-- SKILL LVL --')
tpl(0xFF5448, ' ﾀﾃ   :', ' SHLD :')
tpl(0xFF5451, ' ｹﾝ   :', ' SWORD:')
tpl(0xFF545A, ' ﾘｮｳﾃ:', ' 2HND:')
tpl(0xFF5463, ' ﾄﾋﾞ  :', ' BOW  :')
tpl(0xFF546C, ' ｵﾉﾎｺ :', ' AXE  :')
tpl(0xFF5476, '-- ﾏﾎｳ ﾚﾍﾞﾙ --', '-- MAGIC LV --')
tpl(0xFF5485, ' ｺﾀﾞｲｺﾞ :', ' SORCERY:')
tpl(0xFF5490, '   ｼﾝｾｲﾏﾎｳ:', '    DIVINE:')
tpl(0xFF549E, ' ｾｲﾚｲﾏﾎｳ:', ' SPIRIT :')
# nothing half-width katakana may remain in the template
assert not any(0xA1 <= b <= 0xDF for b in MST[0xFF526A - MBASE:0xFF54AA - MBASE])

# ---------------------------------------------------------------- remaining Japanese text in MSTART
def put_str(addr, old_sjis, new, slot):
    """replace a 00-terminated string in place; slot = bytes available incl. the terminator(s)"""
    o = addr - MBASE
    old = old_sjis.encode('cp932')
    assert MST[o:o + len(old)] == old, '%X: %s' % (addr, MST[o:o + len(old)].hex())
    assert all(b == 0 for b in MST[o + len(old):o + slot]), hex(addr)
    nb = new.encode('ascii')
    assert len(nb) + 1 <= slot, new
    MST[o:o + slot] = nb + bytes(slot - len(nb))
# battle command menus (tables $FF6CF4 / $FF6D0C / $FF6D44), 6-byte slots
for a, j, e in ((0xFF6D20, '攻撃', 'Fight'), (0xFF6D26, '移動', 'Move'), (0xFF6D2C, '魔法', 'Magic'),
                (0xFF6D32, '道具', 'Item'), (0xFF6D38, '退却', 'Flee'), (0xFF6D3E, '待機', 'Wait'),
                (0xFF6D4C, '攻撃', 'Fight'), (0xFF6D52, '待機', 'Wait')):
    put_str(a, j, e, 6)
for a in (0xFF0272, 0xFF02C6, 0xFF06A2):          # their windows: moveq #3,d2 -> moveq #5,d2 (40 px)
    patch(a, b'\x74\x03', b'\x74\x05')
# the 2-entry menu ($FF06A2) is erased at $FF06D8 with its own width: widen that clear too (moveq #3,d2 at $FF06D4)
patch(0xFF06D4, b'\x74\x03', b'\x74\x05')
# potion menu (table $FF5AF4, window 12 tiles), 16-byte slots
# the counts: format bytes 02/03/04 (= %D %E %F, arguments $90D6/$90DA/$90DE), not the ASCII '%D' of the original
put_str(0xFF5B00, 'ＬＰ回復　　%D', 'LP Potion   \x02', 16)
put_str(0xFF5B10, '移動力回復　%E', 'Move Potion \x03', 16)
put_str(0xFF5B20, '目覚まし　　%F', 'Wake Potion \x04', 16)
# magic-school / potion chain ($FF5AB4-$FF5AF3, no reference found), 12-byte slots
put_str(0xFF5AC0, '古代語　　', 'Sorcery', 12)
put_str(0xFF5AD4, '神聖魔法　', 'Divine', 12)
put_str(0xFF5AE8, '精霊魔法　', 'Spirit', 12)
put_str(0xFF5B30, 'ポーション', 'Potion', 12)
# file select slot labels (table $FF16A0): bytes 4-25 receive the save description at run time
for k, a in enumerate((0xFF16AC, 0xFF16CE, 0xFF16F0), 1):
    put_str(a, '１２３'[k - 1] + '：' + '　' * 14, '%d:  ' % k + ' ' * 28, 34)
# empty save slot marker "未使用" -> "Unused" (written at format time, tested at start-up)
for at_l, at_w in ((0xFF18B0, 0xFF18BA), (0xFF18C8, 0xFF18D2), (0xFF18E0, 0xFF18EA)):
    patch(at_l, bytes.fromhex('96a28e67'), b'Unus')
    patch(at_w, bytes.fromhex('9770'), b'ed')
for at in (0xFF1750, 0xFF175C, 0xFF1768):
    patch(at, bytes.fromhex('96a2'), b'Un')

# ---------------------------------------------------------------- outputs
os.makedirs(OUT, exist_ok=True)
OUT = os.path.join(OUT, '')
open(OUT + 'MSTART.BIN', 'wb').write(MST)
open(OUT + 'SSTART.BIN', 'wb').write(SST)
open(OUT + '1216_nodict.FNT', 'wb').write(FNT)
info = {'cmd6': hex(cmd6), 'sub_code_end': hex(sub.sym['CodeEnd']), 'fnt_size': len(FNT),
        'regions': {n: hex(S[n]) for n, _ in limits}, 'widths': widths,
        'spell_placement': {s: hex(a) for s, a in placed.items()}, 'pointer_patches': ptr_patches,
        'holes_left': [(hex(a), b - a) for a, b in holes],
        'sub_syms': {k: hex(v) for k, v in sub.sym.items() if '.' not in k},
        'main_syms': {k: hex(v) for k, v in S.items() if '.' not in k},
        'status_syms': {k: hex(v) for k, v in ST.items() if '.' not in k}}
if LIST:
    os.makedirs(LIST, exist_ok=True)
    json.dump(info, open(os.path.join(LIST, 'asm_build_info.json'), 'w', encoding='utf-8'), indent=1)
    for name, a in (('sub', sub), ('main', main), ('status8x8', st)):
        with open(os.path.join(LIST, name + '_listing.txt'), 'w', encoding='utf-8') as f:
            for pc, data, src in a.listing:
                f.write('%06X  %-24s %s\n' % (pc, data.hex(' ')[:23] + ('..' if len(data) > 8 else ''), src.rstrip()))
print('  MSTART.BIN, SSTART.BIN and the 1216.FNT code part assembled (sub code ends at %s)' % info['sub_code_end'])
