"""Recursive-descent disassembler for the Scarlet 7 (MSX1, 32 KB plain ROM).

usage: python disasm.py ROM OUT.asm [hints.txt]
hints.txt lines:  code ADDR [name]  |  label ADDR name  |  data ADDR END
                  |  comment ADDR text  |  words ADDR END (jump/pointer table)
"""
import sys, re
sys.path.insert(0, __import__("os").path.dirname(__file__))
from z80 import decode

BASE = 0x4000

BIOS = {
    0x0000: "CHKRAM", 0x0008: "SYNCHR", 0x000C: "RDSLT", 0x0010: "CHRGTR", 0x0014: "WRSLT",
    0x0018: "OUTDO", 0x001C: "CALSLT", 0x0020: "DCOMPR", 0x0024: "ENASLT", 0x0028: "GETYPR",
    0x0030: "CALLF", 0x0038: "KEYINT", 0x003B: "INITIO", 0x003E: "INIFNK", 0x0041: "DISSCR",
    0x0044: "ENASCR", 0x0047: "WRTVDP", 0x004A: "RDVRM", 0x004D: "WRTVRM", 0x0050: "SETRD",
    0x0053: "SETWRT", 0x0056: "FILVRM", 0x0059: "LDIRMV", 0x005C: "LDIRVM", 0x005F: "CHGMOD",
    0x0062: "CHGCLR", 0x0066: "NMI", 0x0069: "CLRSPR", 0x006C: "INITXT", 0x006F: "INIT32",
    0x0072: "INIGRP", 0x0075: "INIMLT", 0x0078: "SETTXT", 0x007B: "SETT32", 0x007E: "SETGRP",
    0x0081: "SETMLT", 0x0084: "CALPAT", 0x0087: "CALATR", 0x008A: "GSPSIZ", 0x008D: "GRPPRT",
    0x0090: "GICINI", 0x0093: "WRTPSG", 0x0096: "RDPSG", 0x0099: "STRTMS", 0x009C: "CHSNS",
    0x009F: "CHGET", 0x00A2: "CHPUT", 0x00A5: "LPTOUT", 0x00A8: "LPTSTT", 0x00AB: "CNVCHR",
    0x00AE: "PINLIN", 0x00B1: "INLIN", 0x00B4: "QINLIN", 0x00B7: "BREAKX", 0x00BA: "ISCNTC",
    0x00BD: "CKCNTC", 0x00C0: "BEEP", 0x00C3: "CLS", 0x00C6: "POSIT", 0x00C9: "FNKSB",
    0x00CC: "ERAFNK", 0x00CF: "DSPFNK", 0x00D2: "TOTEXT", 0x00D5: "GTSTCK", 0x00D8: "GTTRIG",
    0x00DB: "GTPAD", 0x00DE: "GTPDL", 0x00E1: "TAPION", 0x00E4: "TAPIN", 0x00E7: "TAPIOF",
    0x00EA: "TAPOON", 0x00ED: "TAPOUT", 0x00F0: "TAPOOF", 0x00F3: "STMOTR", 0x00F6: "LFTQ",
    0x00F9: "PUTQ", 0x0132: "CHGCAP", 0x0135: "CHGSND", 0x0138: "RSLREG", 0x013B: "WSLREG",
    0x013E: "RDVDP", 0x0141: "SNSMAT", 0x0144: "PHYDIO", 0x0147: "FORMAT", 0x014A: "ISFLIO",
    0x0156: "KILBUF", 0x0159: "CALBAS",
}
SYSVAR = {
    0xF3AE: "LINL40", 0xF3AF: "LINL32", 0xF3B0: "LINLEN", 0xF3B1: "CRTCNT", 0xF3DB: "CLIKSW",
    0xF3DF: "RG0SAV", 0xF3E0: "RG1SAV", 0xF3E1: "RG2SAV", 0xF3E2: "RG3SAV", 0xF3E3: "RG4SAV",
    0xF3E4: "RG5SAV", 0xF3E5: "RG6SAV", 0xF3E6: "RG7SAV", 0xF3E7: "STATFL", 0xF3E9: "FORCLR",
    0xF3EA: "BAKCLR", 0xF3EB: "BDRCLR", 0xFCC1: "EXPTBL", 0xFCC5: "SLTTBL", 0xFC9E: "JIFFY",
    0xFD9A: "H.KEYI", 0xFD9F: "H.TIMI", 0xFBE5: "NEWKEY", 0xF3FC: "CS1200", 0xFC48: "BOTTOM",
    0xFC4A: "HIMEM", 0xFCA9: "CSRSW", 0xFCAB: "CAPST", 0xFCAC: "KANAST", 0xF7C5: "ENSTOP",
    0xFBB0: "ENSTOP", 0xF380: "RDPRIM", 0xF385: "WRPRIM", 0xF38C: "CLPRIM", 0xFFE7: "RG8SAV",
    0xF3D3: "TXTNAM",
}
SYSVAR[0xFBB0] = "ENSTOP"
SYSVAR.pop(0xF7C5)


def load_hints(path):
    h = {"code": [], "label": {}, "data": [], "comment": {}, "words": []}
    if not path:
        return h
    for ln in open(path, encoding="utf-8"):
        ln = ln.split(";", 1)[0].strip() if not ln.startswith("comment") else ln.strip()
        if not ln:
            continue
        parts = ln.split(None, 2)
        k = parts[0]
        a = int(parts[1], 16)
        if k == "code":
            h["code"].append(a)
            if len(parts) > 2:
                h["label"][a] = parts[2].strip()
        elif k == "label":
            h["label"][a] = parts[2].strip()
        elif k == "data":
            h["data"].append((a, int(parts[2], 16)))
        elif k == "words":
            h["words"].append((a, int(parts[2], 16)))
        elif k == "comment":
            h["comment"][a] = parts[2].strip()
    return h


def main():
    rom = open(sys.argv[1], "rb").read()
    out = sys.argv[2]
    h = load_hints(sys.argv[3] if len(sys.argv) > 3 else None)
    END = BASE + len(rom)
    inrom = lambda a: BASE <= a < END

    insns = {}            # addr -> Insn
    owner = [None] * len(rom)  # byte -> insn start addr
    is_data = [False] * len(rom)
    for a, e in h["data"] + h["words"]:
        for i in range(a, e):
            is_data[i - BASE] = True
    labels = {}           # addr -> name
    def refs_hint():
        r = set(calls) | set(jumps) | set(h["label"])
        for x in insns.values():
            if x.word is not None:
                r.add(x.word)
        return r
    calls = set()
    jumps = set()

    work = [BASE + 0x20] + list(h["code"])  # INIT
    hdr_init = rom[2] | rom[3] << 8
    if hdr_init:
        work.append(hdr_init)
    for a, e in h["words"]:
        for i in range(a, e, 2):
            t = rom[i - BASE] | rom[i - BASE + 1] << 8
            if inrom(t):
                work.append(t)
                jumps.add(t)
    conflicts = []
    tables = []
    def trace(work):
      while work:
          a = work.pop()
          while inrom(a) and a not in insns:
              if is_data[a - BASE]:
                  conflicts.append(("into-data", a))
                  break
              try:
                  ins = decode(rom, a, BASE)
              except (ValueError, IndexError):
                  conflicts.append(("bad-op", a))
                  break
              if any(owner[a - BASE + i] is not None for i in range(ins.length)) or a + ins.length > END:
                  conflicts.append(("overlap", a))
                  break
              insns[a] = ins
              for i in range(ins.length):
                  owner[a - BASE + i] = a
              if ins.target is not None and ins.kind != "rst" and inrom(ins.target):
                  work.append(ins.target)
                  (calls if ins.kind == "call" else jumps).add(ins.target)
              if ins.ends_flow:
                  break
              a += ins.length


    trace(work)
    # ---- auto-detect jump tables: ld hl,T ... ld e,(hl)/inc hl/ld d,(hl)/ex de,hl/jp (hl)
    known_tables = set(a for a, e in h["words"])
    changed = True
    while changed:
        changed = False
        for a in sorted(insns):
            ins = insns[a]
            if ins.text != "jp (hl)" or a - 4 not in insns or insns[a - 1].text != "ex de,hl":
                continue
            # walk back up to 10 insns to find ld hl,T and an optional cp N bound
            back = []
            p = a
            for _ in range(14):
                q = max([x for x in insns if x < p and x + insns[x].length == p], default=None)
                if q is None:
                    break
                back.append(insns[q]); p = q
            T = next((b.word for b in back if b.text.startswith("ld hl,{W}")), None)
            if T is None or not inrom(T) or T in known_tables:
                continue
            bound = None
            for b in back:
                m = re.match(r"cp #([0-9A-F]{2})$", b.text)
                if m:
                    bound = int(m.group(1), 16); break
            uses_dec = any(b.text == "dec a" for b in back)
            n = 0; e = T; new = []
            if bound == 255:
                bound = None
            while True:
                if bound is not None and n >= bound - (1 if uses_dec else 0):
                    break
                if bound is None and n >= 64:
                    break
                if owner[e - BASE] is not None or owner[e - BASE + 1] is not None:
                    break
                if n and (e in refs_hint() ):
                    break
                t = rom[e - BASE] | rom[e - BASE + 1] << 8
                if not inrom(t) or t == e:
                    break
                new.append(t); n += 1; e += 2
            if not n:
                continue
            known_tables.add(T)
            h["words"].append((T, e))
            tables.append((a, T, e, bound))
            for i in range(T, e):
                is_data[i - BASE] = True
            for t in new:
                jumps.add(t)
            trace(new)
            changed = True
    for t in tables:
        print("table at %04X -> %04X..%04X bound %s" % (t[0], t[1], t[2], t[3]))
    # labels for word operands pointing at instruction starts / data inside ROM
    def lab(a):
        if a in h["label"]:
            return h["label"][a]
        if a in calls:
            return "S%04X" % a
        if a in insns:
            return "L%04X" % a
        return "D%04X" % a

    refs = set(calls) | set(jumps)
    for ins in insns.values():
        if ins.word is not None and inrom(ins.word):
            refs.add(ins.word)
    for a, e in h["words"]:
        for i in range(a, e, 2):
            t = rom[i - BASE] | rom[i - BASE + 1] << 8
            if inrom(t):
                refs.add(t)
    refs |= set(h["label"])
    # a ref landing in the middle of an instruction can't be a label: emit expression
    def symref(v):
        if inrom(v):
            if owner[v - BASE] is not None and owner[v - BASE] != v:
                o = owner[v - BASE]
                return "%s+%d" % (lab(o), v - o)
            return lab(v)
        if v in BIOS:
            return BIOS[v]
        if v in SYSVAR:
            return SYSVAR[v]
        return "#%04X" % v

    used_sys = set()

    def fmt(ins):
        t = ins.text
        if "{T}" in t:
            v = ins.target
            if ins.kind == "call" and v in BIOS:
                used_sys.add(v)
            s = symref(v)
            t = t.replace("{T}", s)
        if "{W}" in t:
            v = ins.word
            if not inrom(v) and (v in BIOS and "(" not in t.split("{W}")[0][-1:]):
                pass
            s = symref(v) if (inrom(v) or v in SYSVAR or (v in BIOS and False)) else "#%04X" % v
            if v in SYSVAR:
                used_sys.add(v)
            t = t.replace("{W}", s)
        if ins.kind == "rst" and ins.target in BIOS:
            pass
        return t

    lines = []
    body = []
    a = BASE
    def is_label(a):
        return a in refs and (owner[a - BASE] in (None, a))

    while a < END:
        i = a - BASE
        if a in h["comment"]:
            body.append("")
            for c in h["comment"][a].split("\\n"):
                body.append("; " + c)
        if owner[i] == a:
            ins = insns[a]
            if is_label(a):
                if a in calls:
                    body.append("")
                body.append("%s:" % lab(a))
            txt = fmt(ins)
            raw = " ".join("%02X" % rom[i + k] for k in range(ins.length))
            body.append("\t%-28s; %04X  %s" % (txt, a, raw))
            a += ins.length
            continue
        # data run: until next instruction or label
        j = a
        if is_label(a):
            body.append("%s:" % lab(a))
        in_words = any(s <= a < e for s, e in h["words"])
        while True:
            j += 1
            if j >= END or owner[j - BASE] is not None or is_label(j) or j in h["comment"]:
                break
            if (j - a) >= (16 if not in_words else 16):
                break
            if any(s == j or e == j for s, e in h["words"]):
                break
        chunk = rom[i:j - BASE]
        if in_words and len(chunk) % 2 == 0:
            ws = [chunk[k] | chunk[k + 1] << 8 for k in range(0, len(chunk), 2)]
            body.append("\tdw %s" % ",".join(symref(w) if inrom(w) else "#%04X" % w for w in ws) + "\t; %04X" % a)
        else:
            asc = "".join(chr(c) if 32 <= c < 127 else "." for c in chunk)
            body.append("\tdb %s\t; %04X %s" % (",".join("#%02X" % c for c in chunk), a, asc))
        a = j

    hdr = [
        "; Scarlet 7 - The Mightiest Women (Toshiba EMI / Soft Pro, 1986), MSX1",
        "; 32 KB plain ROM at #4000-#BFFF. Disassembled with tools/disasm.py.",
        "; Assemble: pasmo --bin scarlet7.asm scarlet7.bin  (must equal the original ROM)",
        "",
    ]
    text = chr(10).join(body)
    for v in sorted(set(BIOS) | set(SYSVAR)):
        name = BIOS.get(v) or SYSVAR.get(v)
        if re.search(r"(?<![\w.])%s(?![\w.])" % re.escape(name), text):
            hdr.append("%-8s equ #%04X" % (name, v))
    hdr += ["", "\torg #4000", ""]
    open(out, "w", encoding="utf-8", newline="\n").write("\n".join(hdr + body) + "\n")

    ncode = sum(1 for o in owner if o is not None)
    print("code bytes %d / %d, insns %d, conflicts %d" % (ncode, len(rom), len(insns), len(conflicts)))
    for c in conflicts[:40]:
        print("  ", c[0], "%04X" % c[1])


if __name__ == "__main__":
    main()
