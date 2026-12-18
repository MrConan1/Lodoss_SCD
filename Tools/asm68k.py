"""Small two-pass Motorola 68000 assembler (subset) used to build the Lodoss VWF patch.

Syntax: one instruction per line, ';' starts a comment, 'label:' defines a label
(labels starting with '.' are local to the previous global label).
Directives: org <addr>, dc.b/dc.w/dc.l <expr>[,...] (dc.b also takes "strings"),
ds.b <n>, even, align <n>, equ:  NAME equ <expr>.
EAs: dn an (an) (an)+ -(an) d16(an) d8(an,xn.w|.l) abs.w abs.l d16(pc) d8(pc,xn) #imm
Branches: bra/bsr/bcc with .s or .w (default .w).
"""
import re

class AsmError(Exception):
    pass

SZ = {'b': 0, 'w': 1, 'l': 2}
CC = {'t': 0, 'f': 1, 'hi': 2, 'ls': 3, 'cc': 4, 'hs': 4, 'cs': 5, 'lo': 5, 'ne': 6, 'eq': 7,
      'vc': 8, 'vs': 9, 'pl': 10, 'mi': 11, 'ge': 12, 'lt': 13, 'gt': 14, 'le': 15}


def split_operands(s):
    out, depth, cur, q = [], 0, '', False
    for ch in s:
        if ch == '"':
            q = not q
        if not q:
            if ch == '(':
                depth += 1
            elif ch == ')':
                depth -= 1
            elif ch == ',' and depth == 0:
                out.append(cur.strip())
                cur = ''
                continue
        cur += ch
    if cur.strip():
        out.append(cur.strip())
    return out


class Asm:
    def __init__(self):
        self.sym = {}
        self.listing = []

    # ---------------------------------------------------------------- expressions
    def ev(self, e, final):
        e = e.strip()
        if e.startswith('.') and self.glob is not None:
            e = self.glob + e
        e = re.sub(r'(?<![\w.])\.(\w+)', lambda m: self.glob + '.' + m.group(1), e)
        expr = e.replace('$', '0x').replace('%', '0b')

        def rep(m):
            name = m.group(0)
            if re.fullmatch(r'0x[0-9a-fA-F]+|0b[01]+|\d+', name):
                return name
            if name in self.sym:
                return str(self.sym[name])
            if final:
                raise AsmError('undefined symbol ' + name)
            return '0'
        expr = re.sub(r'[A-Za-z_][\w.]*|0x[0-9a-fA-F]+|0b[01]+|\d+', rep, expr)
        if not re.fullmatch(r'[0-9a-fA-Fx()+\-*/<>&|~ ]*', expr):
            raise AsmError('bad expression ' + e)
        return int(eval(expr.replace('/', '//')))

    # ---------------------------------------------------------------- effective addresses
    def parse_ea(self, s, final):
        s = s.strip()
        m = re.fullmatch(r'([da])([0-7])', s, re.I)
        if m:
            return ('d' if m.group(1).lower() == 'd' else 'a', int(m.group(2)))
        if s.lower() == 'sp':
            return ('a', 7)
        m = re.fullmatch(r'\(a([0-7])\)', s, re.I)
        if m:
            return ('ind', int(m.group(1)))
        m = re.fullmatch(r'\(a([0-7])\)\+', s, re.I)
        if m:
            return ('post', int(m.group(1)))
        m = re.fullmatch(r'-\(a([0-7])\)', s, re.I)
        if m:
            return ('pre', int(m.group(1)))
        if s.startswith('#'):
            return ('imm', self.ev(s[1:], final))
        m = re.fullmatch(r'(.*)\(pc,([da])([0-7])(\.[wl])?\)', s, re.I)
        if m:
            return ('pcidx', self.ev(m.group(1) or '0', final), m.group(2).lower(), int(m.group(3)),
                    (m.group(4) or '.w')[1].lower())
        m = re.fullmatch(r'(.*)\(pc\)', s, re.I)
        if m:
            return ('pcdisp', self.ev(m.group(1), final))
        m = re.fullmatch(r'(.*)\(a([0-7]),([da])([0-7])(\.[wl])?\)', s, re.I)
        if m:
            return ('idx', self.ev(m.group(1) or '0', final), int(m.group(2)), m.group(3).lower(),
                    int(m.group(4)), (m.group(5) or '.w')[1].lower())
        m = re.fullmatch(r'(.*)\(a([0-7])\)', s, re.I)
        if m:
            return ('disp', self.ev(m.group(1), final), int(m.group(2)))
        m = re.fullmatch(r'(.*)\.([wl])', s, re.I)
        if m:
            return ('absw' if m.group(2).lower() == 'w' else 'absl', self.ev(m.group(1), final))
        return ('absl', self.ev(s, final))

    def ea_bits(self, ea, size, pc_ext):
        """mode, reg, extension words; pc_ext = address of the first extension word"""
        k = ea[0]
        if k == 'd':
            return 0, ea[1], []
        if k == 'a':
            return 1, ea[1], []
        if k == 'ind':
            return 2, ea[1], []
        if k == 'post':
            return 3, ea[1], []
        if k == 'pre':
            return 4, ea[1], []
        if k == 'disp':
            d = ea[1]
            if not -32768 <= d <= 32767:
                raise AsmError('displacement out of range')
            return 5, ea[2], [d & 0xFFFF]
        if k == 'idx':
            d = ea[1]
            if not -128 <= d <= 127:
                raise AsmError('index displacement out of range')
            ext = (0x8000 if ea[3] == 'a' else 0) | (ea[4] << 12) | (0x800 if ea[5] == 'l' else 0) | (d & 0xFF)
            return 6, ea[2], [ext]
        if k == 'absw':
            return 7, 0, [ea[1] & 0xFFFF]
        if k == 'absl':
            return 7, 1, [(ea[1] >> 16) & 0xFFFF, ea[1] & 0xFFFF]
        if k == 'pcdisp':
            d = ea[1] - pc_ext
            if self.final and not -32768 <= d <= 32767:
                raise AsmError('pc displacement out of range')
            return 7, 2, [d & 0xFFFF]
        if k == 'pcidx':
            d = ea[1] - pc_ext
            if self.final and not -128 <= d <= 127:
                raise AsmError('pc index displacement out of range')
            ext = (0x8000 if ea[2] == 'a' else 0) | (ea[3] << 12) | (0x800 if ea[4] == 'l' else 0) | (d & 0xFF)
            return 7, 3, [ext]
        if k == 'imm':
            v = ea[1]
            if size == 2:
                return 7, 4, [(v >> 16) & 0xFFFF, v & 0xFFFF]
            if size == 1:
                return 7, 4, [v & 0xFFFF]
            return 7, 4, [v & 0xFF]
        raise AsmError('bad ea')

    def regmask(self, s):
        regs = []
        for part in s.split('/'):
            part = part.strip().lower()
            m = re.fullmatch(r'([da])([0-7])-([da])([0-7])', part)
            if m:
                a = (0 if m.group(1) == 'd' else 8) + int(m.group(2))
                b = (0 if m.group(3) == 'd' else 8) + int(m.group(4))
                regs += list(range(a, b + 1))
            else:
                m = re.fullmatch(r'([da])([0-7])', part)
                if not m:
                    raise AsmError('bad register list ' + s)
                regs.append((0 if m.group(1) == 'd' else 8) + int(m.group(2)))
        return regs

    # ---------------------------------------------------------------- one instruction
    def encode(self, op, size, ops, pc):
        f = self.final
        out = []

        def eaw(ea, sz, base_len):
            mode, reg, ext = self.ea_bits(ea, sz, pc + base_len)
            return mode, reg, ext

        sz = SZ.get(size, 1) if size else 1
        if op == 'nop':
            return [0x4E71]
        if op == 'rts':
            return [0x4E75]
        if op == 'rte':
            return [0x4E73]
        if op == 'trap':
            return [0x4E40 | self.parse_ea(ops[0], f)[1]]
        if op in ('bra', 'bsr') or (op[0] == 'b' and op[1:] in CC and op[1:] not in ('t', 'f')):
            code = {'bra': 0, 'bsr': 1}.get(op, CC.get(op[1:]))
            tgt = self.ev(ops[0], f)
            if size == 's':
                d = tgt - (pc + 2)
                if f and (not -128 <= d <= 127 or d == 0):
                    raise AsmError('short branch out of range (%d)' % d)
                return [0x6000 | (code << 8) | (d & 0xFF)]
            d = tgt - (pc + 2)
            if f and not -32768 <= d <= 32767:
                raise AsmError('branch out of range')
            return [0x6000 | (code << 8), d & 0xFFFF]
        if op[0] == 's' and op[1:] in CC and op not in ('sub','swap'):
            ea = self.parse_ea(ops[0], f)
            mode, reg, ext = eaw(ea, 0, 2)
            return [0x50C0 | (CC[op[1:]] << 8) | (mode << 3) | reg] + ext
        if op.startswith('db'):
            cc = {'dbra': 1, 'dbf': 1}.get(op, CC.get(op[2:]))
            r = self.parse_ea(ops[0], f)
            tgt = self.ev(ops[1], f)
            return [0x50C8 | (cc << 8) | r[1], (tgt - (pc + 2)) & 0xFFFF]
        if op in ('jsr', 'jmp', 'lea', 'pea'):
            ea = self.parse_ea(ops[0], f)
            mode, reg, ext = eaw(ea, 2, 2)
            if op == 'lea':
                an = self.parse_ea(ops[1], f)[1]
                return [0x41C0 | (an << 9) | (mode << 3) | reg] + ext
            base = {'jsr': 0x4E80, 'jmp': 0x4EC0, 'pea': 0x4840}[op]
            return [base | (mode << 3) | reg] + ext
        if op == 'moveq':
            v = self.parse_ea(ops[0], f)[1]
            d = self.parse_ea(ops[1], f)[1]
            if f and not -128 <= v <= 255:
                raise AsmError('moveq range')
            return [0x7000 | (d << 9) | (v & 0xFF)]
        if op in ('move', 'movea'):
            src = self.parse_ea(ops[0], f)
            dst = self.parse_ea(ops[1], f)
            ms, rs, es = eaw(src, sz, 2)
            md, rd, ed = eaw(dst, sz, 2 + 2 * len(es))
            top = {0: 1, 1: 3, 2: 2}[sz]
            return [(top << 12) | (rd << 9) | (md << 6) | (ms << 3) | rs] + es + ed
        if op == 'movem':
            a, b = ops
            rl = r'^([da][0-7](-[da][0-7])?)(/([da][0-7](-[da][0-7])?))*$'
            if re.match(rl, a.strip().lower()):
                regs = self.regmask(a)
                ea = self.parse_ea(b, f)
                todir = 0
            else:
                regs = self.regmask(b)
                ea = self.parse_ea(a, f)
                todir = 1
            mode, reg, ext = eaw(ea, sz, 4)
            mask = 0
            for r in regs:
                mask |= (1 << (15 - r)) if (ea[0] == 'pre') else (1 << r)
            return [0x4880 | (todir << 10) | ((1 if sz == 2 else 0) << 6) | (mode << 3) | reg, mask] + ext
        if op in ('clr', 'tst', 'neg', 'not', 'negx'):
            ea = self.parse_ea(ops[0], f)
            mode, reg, ext = eaw(ea, sz, 2)
            base = {'clr': 0x4200, 'tst': 0x4A00, 'neg': 0x4400, 'not': 0x4600, 'negx': 0x4000}[op]
            return [base | (sz << 6) | (mode << 3) | reg] + ext
        if op == 'swap':
            return [0x4840 | self.parse_ea(ops[0], f)[1]]
        if op == 'ext':
            return [(0x4880 if sz == 1 else 0x48C0) | self.parse_ea(ops[0], f)[1]]
        if op == 'exg':
            x, y = self.parse_ea(ops[0], f), self.parse_ea(ops[1], f)
            if x[0] == 'd' and y[0] == 'd':
                return [0xC140 | (x[1] << 9) | y[1]]
            if x[0] == 'a' and y[0] == 'a':
                return [0xC148 | (x[1] << 9) | y[1]]
            if x[0] == 'a':
                x, y = y, x
            return [0xC188 | (x[1] << 9) | y[1]]
        if op in ('addq', 'subq'):
            v = self.parse_ea(ops[0], f)[1]
            ea = self.parse_ea(ops[1], f)
            if f and not 1 <= v <= 8:
                raise AsmError('addq/subq range')
            mode, reg, ext = eaw(ea, sz, 2)
            return [(0x5000 if op == 'addq' else 0x5100) | ((v & 7) << 9) | (sz << 6) | (mode << 3) | reg] + ext
        if op in ('addi', 'subi', 'andi', 'ori', 'eori', 'cmpi'):
            imm = self.parse_ea(ops[0], f)
            ea = self.parse_ea(ops[1], f)
            base = {'ori': 0x0000, 'andi': 0x0200, 'subi': 0x0400, 'addi': 0x0600, 'eori': 0x0A00, 'cmpi': 0x0C00}[op]
            iext = self.ea_bits(imm, sz, 0)[2]
            mode, reg, ext = eaw(ea, sz, 2 + 2 * len(iext))
            return [base | (sz << 6) | (mode << 3) | reg] + iext + ext
        if op in ('adda', 'suba', 'cmpa'):
            src = self.parse_ea(ops[0], f)
            an = self.parse_ea(ops[1], f)[1]
            mode, reg, ext = eaw(src, sz, 2)
            base = {'adda': 0xD0C0, 'suba': 0x90C0, 'cmpa': 0xB0C0}[op]
            return [base | (an << 9) | ((1 if sz == 2 else 0) << 8) | (mode << 3) | reg] + ext
        if op in ('add', 'sub', 'and', 'or', 'cmp', 'eor'):
            src = self.parse_ea(ops[0], f)
            dst = self.parse_ea(ops[1], f)
            if dst[0] == 'a' and op in ('add', 'sub', 'cmp'):
                return self.encode(op + 'a', size, ops, pc)
            if src[0] == 'imm' and op != 'cmp' or src[0] == 'imm' and dst[0] != 'd':
                return self.encode({'add': 'addi', 'sub': 'subi', 'and': 'andi', 'or': 'ori', 'cmp': 'cmpi', 'eor': 'eori'}[op], size, ops, pc)
            base = {'add': 0xD000, 'sub': 0x9000, 'and': 0xC000, 'or': 0x8000, 'cmp': 0xB000, 'eor': 0xB100}[op]
            if op == 'eor':
                mode, reg, ext = eaw(dst, sz, 2)
                return [base | (src[1] << 9) | (sz << 6) | (mode << 3) | reg] + ext
            if dst[0] == 'd':
                mode, reg, ext = eaw(src, sz, 2)
                return [base | (dst[1] << 9) | (sz << 6) | (mode << 3) | reg] + ext
            if src[0] != 'd' or op == 'cmp':
                raise AsmError('bad operands for ' + op)
            mode, reg, ext = eaw(dst, sz, 2)
            return [base | (src[1] << 9) | 0x100 | (sz << 6) | (mode << 3) | reg] + ext
        if op in ('mulu', 'divu', 'muls', 'divs'):
            src = self.parse_ea(ops[0], f)
            dn = self.parse_ea(ops[1], f)[1]
            mode, reg, ext = eaw(src, 1, 2)
            base = {'mulu': 0xC0C0, 'muls': 0xC1C0, 'divu': 0x80C0, 'divs': 0x81C0}[op]
            return [base | (dn << 9) | (mode << 3) | reg] + ext
        if op in ('lsl', 'lsr', 'asl', 'asr', 'rol', 'ror', 'roxl', 'roxr'):
            kind = {'as': 0, 'ls': 1, 'ro': 3, 'rox': 2}[op[:-1]]
            left = op.endswith('l')
            if len(ops) == 1:
                ea = self.parse_ea(ops[0], f)
                mode, reg, ext = eaw(ea, 1, 2)
                return [0xE0C0 | (kind << 9) | (0x100 if left else 0) | (mode << 3) | reg] + ext
            cnt = self.parse_ea(ops[0], f)
            dn = self.parse_ea(ops[1], f)[1]
            if cnt[0] == 'imm':
                c = cnt[1]
                if f and not 1 <= c <= 8:
                    raise AsmError('shift count range')
                return [0xE000 | ((c & 7) << 9) | (0x100 if left else 0) | (sz << 6) | (kind << 3) | dn]
            return [0xE000 | (cnt[1] << 9) | (0x100 if left else 0) | (sz << 6) | 0x20 | (kind << 3) | dn]
        if op in ('btst', 'bchg', 'bclr', 'bset'):
            k = {'btst': 0, 'bchg': 1, 'bclr': 2, 'bset': 3}[op]
            bit = self.parse_ea(ops[0], f)
            ea = self.parse_ea(ops[1], f)
            if bit[0] == 'imm':
                mode, reg, ext = eaw(ea, 0, 4)
                return [0x0800 | (k << 6) | (mode << 3) | reg, bit[1] & 0xFF] + ext
            mode, reg, ext = eaw(ea, 0, 2)
            return [0x0100 | (bit[1] << 9) | (k << 6) | (mode << 3) | reg] + ext
        raise AsmError('unknown instruction ' + op)

    # ---------------------------------------------------------------- driver
    def assemble(self, text, origin=0):
        lines = text.split('\n')
        for final in (False, False, True):
            self.final = final
            self.glob = None
            pc = origin
            chunks = {}
            self.listing = []
            cur_start = pc
            buf = bytearray()
            for ln, raw in enumerate(lines, 1):
                line = raw
                # strip comments outside strings
                out, q = '', False
                for ch in line:
                    if ch == '"':
                        q = not q
                    if ch == ';' and not q:
                        break
                    out += ch
                line = out.rstrip()
                if not line.strip():
                    continue
                try:
                    m = re.match(r'^\s*([A-Za-z_.][\w.]*):(.*)$', line)
                    if m:
                        name = m.group(1)
                        if name.startswith('.'):
                            name = self.glob + name
                        else:
                            self.glob = name
                        if final is False or name not in self.sym:
                            self.sym[name] = pc
                        elif self.sym[name] != pc:
                            raise AsmError('label moved between passes: ' + name)
                        line = m.group(2)
                        if not line.strip():
                            continue
                    m = re.match(r'^\s*(\w+)\s+equ\s+(.*)$', line, re.I)
                    if m:
                        self.sym[m.group(1)] = self.ev(m.group(2), final)
                        continue
                    parts = line.strip().split(None, 1)
                    mn = parts[0].lower()
                    arg = parts[1] if len(parts) > 1 else ''
                    if '.' in mn:
                        op, size = mn.split('.', 1)
                    else:
                        op, size = mn, None
                    if op == 'org':
                        if buf:
                            chunks[cur_start] = bytes(buf)
                        pc = self.ev(arg, final)
                        cur_start = pc
                        buf = bytearray()
                        continue
                    if op in ('even', 'align'):
                        n = 2 if op == 'even' else self.ev(arg, final)
                        while pc % n:
                            buf.append(0)
                            pc += 1
                        continue
                    if op == 'ds':
                        n = self.ev(arg, final)
                        buf += bytes(n)
                        pc += n
                        continue
                    if op == 'dc':
                        data = bytearray()
                        for item in split_operands(arg):
                            if item.startswith('"'):
                                data += item[1:-1].encode('latin-1')
                            else:
                                v = self.ev(item, final)
                                n = {'b': 1, 'w': 2, 'l': 4}[size]
                                data += (v & ((1 << (8 * n)) - 1)).to_bytes(n, 'big')
                        self.listing.append((pc, bytes(data), raw))
                        buf += data
                        pc += len(data)
                        continue
                    ops = split_operands(arg)
                    words = self.encode(op, size, ops, pc)
                    data = b''.join((w & 0xFFFF).to_bytes(2, 'big') for w in words)
                    if pc & 1:
                        raise AsmError('instruction at odd address')
                    self.listing.append((pc, data, raw))
                    buf += data
                    pc += len(data)
                except AsmError as e:
                    raise AsmError('line %d: %s\n    %s' % (ln, e, raw))
            if buf:
                chunks[cur_start] = bytes(buf)
        return chunks
