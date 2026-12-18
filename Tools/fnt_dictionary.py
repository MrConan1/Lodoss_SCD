"""Write the text dictionary into 1216.FNT.

    python fnt_dictionary.py <1216_nodict.FNT> <dictionary.txt> <out 1216.FNT>
    python fnt_dictionary.py <1216.FNT> -l                 list the dictionary in a font file

The dialogue printer expands each dictionary code (one byte in the .X text) into two
characters.  The table is 256 x 2 bytes at file offset 0x0970 (sub-CPU $15970): code c prints
the bytes at 0x0970 + 2c and 0x0971 + 2c.  The .X files and 1216.FNT must always be built from
the same dictionary.txt (build_all.py does both).
"""
import sys, os

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from x_text_insert import read_dictionary, is_dict_code, XError

TAG_OFFSET, DICT_OFFSET, DICT_BYTES = 0x0900, 0x0970, 512


def apply(fnt, entries):
    fnt = bytearray(fnt)
    if len(fnt) < DICT_OFFSET + DICT_BYTES or fnt[TAG_OFFSET:TAG_OFFSET + 4] != b'VWF1':
        raise XError('not the patched 1216.FNT (no "VWF1" tag at offset 0x0900)')
    if not entries:
        raise XError('the dictionary holds no entries')
    table = bytearray(DICT_BYTES)
    for c, a, b in entries:
        table[2 * c] = a; table[2 * c + 1] = b
    fnt[DICT_OFFSET:DICT_OFFSET + DICT_BYTES] = table
    return bytes(fnt)


if __name__ == '__main__':
    if len(sys.argv) == 3 and sys.argv[2] == '-l':
        f = open(sys.argv[1], 'rb').read()
        n = 0
        for c in range(256):
            if is_dict_code(c) and f[DICT_OFFSET + 2 * c]:
                a, b = f[DICT_OFFSET + 2 * c], f[DICT_OFFSET + 2 * c + 1]
                print('%02X %02X %02X  "%c%c"' % (c, a, b, a, b)); n += 1
        print('%d entries' % n)
    elif len(sys.argv) == 4:
        out = apply(open(sys.argv[1], 'rb').read(), read_dictionary(sys.argv[2]))
        open(sys.argv[3], 'wb').write(out)
    else:
        sys.exit(__doc__)
