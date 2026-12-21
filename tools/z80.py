"""Minimal complete Z80 decoder (documented + common undocumented opcodes).

decode(mem, addr) -> Insn with: length, text (with {L} placeholders),
target (jump/call address or None), kind ('jp','jr','call','ret','rst','djnz',
'stop' for unconditional flow end), refs (16-bit immediate operands).
Output syntax is pasmo-compatible.
"""

R = ["b", "c", "d", "e", "h", "l", "(hl)", "a"]
RP = ["bc", "de", "hl", "sp"]
RP2 = ["bc", "de", "hl", "af"]
CC = ["nz", "z", "nc", "c", "po", "pe", "p", "m"]
ALU = ["add a,", "adc a,", "sub ", "sbc a,", "and ", "xor ", "or ", "cp "]
ROT = ["rlc", "rrc", "rl", "rr", "sla", "sra", "sll", "srl"]
IM = ["0", "0", "1", "2", "0", "0", "1", "2"]
BLI = {
    (4, 0): "ldi", (4, 1): "cpi", (4, 2): "ini", (4, 3): "outi",
    (5, 0): "ldd", (5, 1): "cpd", (5, 2): "ind", (5, 3): "outd",
    (6, 0): "ldir", (6, 1): "cpir", (6, 2): "inir", (6, 3): "otir",
    (7, 0): "lddr", (7, 1): "cpdr", (7, 2): "indr", (7, 3): "otdr",
}


class Insn:
    def __init__(self, addr, length, text, kind=None, target=None, cond=False, word=None):
        self.addr = addr
        self.length = length
        self.text = text          # may contain {W} for 16-bit word operand
        self.kind = kind          # 'jp','jr','call','ret','rst','djnz','jpind','halt'
        self.target = target
        self.cond = cond
        self.word = word          # 16-bit immediate/address operand (for labelling)

    @property
    def ends_flow(self):
        if self.kind in ("jp", "jr") and not self.cond:
            return True
        if self.kind == "ret" and not self.cond:
            return True
        if self.kind == "jpind":
            return True
        return False


def s8(v):
    return v - 256 if v > 127 else v


def hx8(v):
    return "#%02X" % v


def decode(mem, a, base=0):
    def b(i):
        return mem[a - base + i]

    def w(i):
        return b(i) | (b(i + 1) << 8)

    op = b(0)
    # ---------------- prefixes ----------------
    if op == 0xCB:
        o = b(1)
        x, y, z = o >> 6, (o >> 3) & 7, o & 7
        if x == 0:
            t = "%s %s" % (ROT[y], R[z])
        elif x == 1:
            t = "bit %d,%s" % (y, R[z])
        elif x == 2:
            t = "res %d,%s" % (y, R[z])
        else:
            t = "set %d,%s" % (y, R[z])
        return Insn(a, 2, t)
    if op == 0xED:
        return _ed(a, b, w)
    if op in (0xDD, 0xFD):
        return _idx(a, b, w, "ix" if op == 0xDD else "iy")
    return _main(a, b, w, op)


def _main(a, b, w, op, n0=0):
    x, y, z = op >> 6, (op >> 3) & 7, op & 7
    p, q = y >> 1, y & 1
    if x == 0:
        if z == 0:
            if y == 0:
                return Insn(a, 1, "nop")
            if y == 1:
                return Insn(a, 1, "ex af,af'")
            d = s8(b(1))
            t = (a + 2 + d) & 0xFFFF
            if y == 2:
                return Insn(a, 2, "djnz {T}", "djnz", t, cond=True)
            if y == 3:
                return Insn(a, 2, "jr {T}", "jr", t)
            return Insn(a, 2, "jr %s,{T}" % CC[y - 4], "jr", t, cond=True)
        if z == 1:
            if q == 0:
                return Insn(a, 3, "ld %s,{W}" % RP[p], word=w(1))
            return Insn(a, 1, "add hl,%s" % RP[p])
        if z == 2:
            tbl = {
                0: ("ld (bc),a", 1), 1: ("ld a,(bc)", 1), 2: ("ld (de),a", 1), 3: ("ld a,(de)", 1),
                4: ("ld ({W}),hl", 3), 5: ("ld hl,({W})", 3), 6: ("ld ({W}),a", 3), 7: ("ld a,({W})", 3),
            }
            t, l = tbl[(p << 1) | q]
            return Insn(a, l, t, word=w(1) if l == 3 else None)
        if z == 3:
            return Insn(a, 1, ("inc %s" if q == 0 else "dec %s") % RP[p])
        if z == 4:
            return Insn(a, 1, "inc %s" % R[y])
        if z == 5:
            return Insn(a, 1, "dec %s" % R[y])
        if z == 6:
            return Insn(a, 2, "ld %s,%s" % (R[y], hx8(b(1))))
        return Insn(a, 1, ["rlca", "rrca", "rla", "rra", "daa", "cpl", "scf", "ccf"][y])
    if x == 1:
        if op == 0x76:
            return Insn(a, 1, "halt")
        return Insn(a, 1, "ld %s,%s" % (R[y], R[z]))
    if x == 2:
        return Insn(a, 1, ALU[y] + R[z])
    # x == 3
    if z == 0:
        return Insn(a, 1, "ret %s" % CC[y], "ret", cond=True)
    if z == 1:
        if q == 0:
            return Insn(a, 1, "pop %s" % RP2[p])
        return [Insn(a, 1, "ret", "ret"), Insn(a, 1, "exx"),
                Insn(a, 1, "jp (hl)", "jpind"), Insn(a, 1, "ld sp,hl")][p]
    if z == 2:
        return Insn(a, 3, "jp %s,{T}" % CC[y], "jp", w(1), cond=True)
    if z == 3:
        if y == 0:
            return Insn(a, 3, "jp {T}", "jp", w(1))
        if y == 2:
            return Insn(a, 2, "out (%s),a" % hx8(b(1)))
        if y == 3:
            return Insn(a, 2, "in a,(%s)" % hx8(b(1)))
        return Insn(a, 1, ["", "", "", "", "ex (sp),hl", "ex de,hl", "di", "ei"][y])
    if z == 4:
        return Insn(a, 3, "call %s,{T}" % CC[y], "call", w(1), cond=True)
    if z == 5:
        if q == 0:
            return Insn(a, 1, "push %s" % RP2[p])
        if p == 0:
            return Insn(a, 3, "call {T}", "call", w(1))
        raise ValueError
    if z == 6:
        return Insn(a, 2, ALU[y] + hx8(b(1)))
    return Insn(a, 1, "rst %s" % hx8(y * 8), "rst", y * 8)


def _ed(a, b, w):
    o = b(1)
    x, y, z = o >> 6, (o >> 3) & 7, o & 7
    p, q = y >> 1, y & 1
    if x == 1:
        if z == 0:
            return Insn(a, 2, "in %s,(c)" % R[y] if y != 6 else "in f,(c)")
        if z == 1:
            return Insn(a, 2, "out (c),%s" % R[y] if y != 6 else "out (c),0")
        if z == 2:
            return Insn(a, 2, ("sbc hl,%s" if q == 0 else "adc hl,%s") % RP[p])
        if z == 3:
            if q == 0:
                return Insn(a, 4, "ld ({W}),%s" % RP[p], word=w(2))
            return Insn(a, 4, "ld %s,({W})" % RP[p], word=w(2))
        if z == 4:
            return Insn(a, 2, "neg")
        if z == 5:
            return Insn(a, 2, "reti" if y == 1 else "retn", "ret")
        if z == 6:
            return Insn(a, 2, "im %s" % IM[y])
        return Insn(a, 2, ["ld i,a", "ld r,a", "ld a,i", "ld a,r", "rrd", "rld", "nop", "nop"][y])
    if x == 2 and (y, z) in BLI:
        return Insn(a, 2, BLI[(y, z)])
    raise ValueError


def _idx(a, b, w, ix):
    o = b(1)
    if o == 0xCB:
        d = s8(b(2))
        oo = b(3)
        x, y, z = oo >> 6, (oo >> 3) & 7, oo & 7
        m = "(%s%+d)" % (ix, d)
        if z != 6:
            raise ValueError  # undocumented, treat as data
        if x == 0:
            t = "%s %s" % (ROT[y], m)
        elif x == 1:
            t = "bit %d,%s" % (y, m)
        elif x == 2:
            t = "res %d,%s" % (y, m)
        else:
            t = "set %d,%s" % (y, m)
        return Insn(a, 4, t)
    # opcodes that use HL/(HL)
    if o in (0xDD, 0xFD, 0xED):
        raise ValueError
    mem_ops = set([0x34, 0x35, 0x36, 0x86, 0x8E, 0x96, 0x9E, 0xA6, 0xAE, 0xB6, 0xBE]
                  + [0x46 + 8 * i for i in range(8) if i != 6] + [0x70 + i for i in range(8) if i != 6])
    def sub(t):
        return t.replace("hl", ix)
    if o in mem_ops:
        d = s8(b(2))
        m = "(%s%+d)" % (ix, d)
        if o == 0x36:
            return Insn(a, 4, "ld %s,%s" % (m, hx8(b(3))))
        ins = _main(a, lambda i: [o, 0, 0][i] if i < 3 else 0, w, o)
        t = ins.text
        # replace (hl) with (ix+d), but keep h/l regs untouched
        t = t.replace("(hl)", m)
        return Insn(a, 3, t)
    hl_ops = {0x09, 0x19, 0x21, 0x22, 0x23, 0x29, 0x2A, 0x2B, 0x39, 0xE1, 0xE3, 0xE5, 0xE9, 0xF9}
    if o in hl_ops:
        ins = _main(a + 1, lambda i: b(1 + i), lambda i: w(1 + i), o)
        t = ins.text
        if o == 0x29:
            t = "add %s,%s" % (ix, ix)
        else:
            t = t.replace("hl", ix)
        if o == 0xE9:
            t = "jp (%s)" % ix
        return Insn(a, ins.length + 1, t, ins.kind, ins.target, ins.cond, ins.word)
    raise ValueError  # undocumented ixh/ixl etc: treat as data (rare in 1986 code)
