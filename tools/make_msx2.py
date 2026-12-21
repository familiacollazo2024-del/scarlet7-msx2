"""Build the MSX2 smooth-scroll version of Scarlet 7.

usage: python tools/make_msx2.py  [ROM] [OUT]
Assembles msx2/engine.asm (RAM #C000) and msx2/install.asm (bank 2),
patches the original 32 KB ROM using the addresses in msx2/bios_calls.txt and
writes a 64 KB ASCII16 ROM: banks 0-1 = game, bank 2 = engine, bank 3 = FF.
On an MSX1 the engine routes every call back to the BIOS.
"""
import os, re, subprocess, sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
ROM = sys.argv[1] if len(sys.argv) > 1 else os.path.join(ROOT, "Scarlet 7.rom")
OUT = sys.argv[2] if len(sys.argv) > 2 else os.path.join(ROOT, "work", "scarlet7_msx2.rom")
# pasmo is a separate project under its own licence and is not vendored here:
# set PASMO, or put it on the PATH, or drop it in ./pasmo-0.5.5/.
import shutil
PASMO = (os.environ.get("PASMO")
         or shutil.which("pasmo")
         or next((p for p in (os.path.join(ROOT, "pasmo-0.5.5", n)
                              for n in ("pasmo.exe", "pasmo")) if os.path.exists(p)), None))
if not PASMO:
    sys.exit("pasmo not found: install it (https://pasmo.speccy.org/), put it on\n"
             "the PATH or in ./pasmo-0.5.5/, or point PASMO at the binary.")
# the Windows build of pasmo needs libstdc++ from mingw64 beside it
_MINGW = r"C:\msys64\mingw64\bin"
ENV = dict(os.environ, PATH=(_MINGW + ";" if os.path.isdir(_MINGW) else "") + os.environ["PATH"])

def asm(src, out):
    r = subprocess.run([PASMO, "--bin", os.path.basename(src), os.path.basename(out),
                        os.path.basename(out) + ".sym"], cwd=os.path.dirname(src),
                       env=ENV, capture_output=True, text=True, encoding="latin-1")
    errs = [l for l in (r.stdout + r.stderr).splitlines() if "WARNING" not in l and l.strip()]
    if r.returncode or errs:
        sys.exit("pasmo %s failed:\n%s" % (src, "\n".join(errs)))

def syms(path):
    d = {}
    for l in open(path):
        m = re.match(r"(\S+)\s+EQU\s+0([0-9A-F]+)H", l)
        if m:
            d[m.group(1)] = int(m.group(2), 16)
    return d

msx2 = os.path.join(ROOT, "msx2")
asm(os.path.join(msx2, "engine.asm"), os.path.join(msx2, "engine.bin"))
asm(os.path.join(msx2, "install.asm"), os.path.join(msx2, "install.bin"))
S = syms(os.path.join(msx2, "engine.bin.sym"))
eng_end = S["ENGINE_END"]
if eng_end > 0xCE00:
    sys.exit("engine code overlaps the IM2 vector table (#CE00): ends at %04X" % eng_end)

rom = bytearray(open(ROM, "rb").read())
assert len(rom) == 0x8000
BASE = 0x4000

def patch(addr, old, new):
    i = addr - BASE
    if bytes(rom[i:i + len(old)]) != bytes(old):
        sys.exit("unexpected bytes at %04X: %s" % (addr, rom[i:i + len(old)].hex()))
    rom[i:i + len(new)] = bytes(new)

JT = {"WRTVRM": ("J_WRTVRM", 0x4D), "RDVRM": ("J_RDVRM", 0x4A), "LDIRVM": ("J_LDIRVM", 0x5C),
      "LDIRMV": ("J_LDIRMV", 0x59), "FILVRM": ("J_FILVRM", 0x56), "WRTVDP": ("J_WRTVDP", 0x47)}
n = 0
# where the game calls the BIOS. The list is kept as plain addresses so that
# this repository needs no disassembly of the original ROM; regenerate it from
# your own with tools/bios_calls.py.
for l in open(os.path.join(msx2, "bios_calls.txt"), encoding="utf-8"):
    l = l.split("#")[0].split()
    if len(l) == 2 and l[1] in JT:
        j, bios = JT[l[1]]
        patch(int(l[0], 16) + 1, [bios, 0], [S[j] & 255, S[j] >> 8])
        n += 1
# 96F8 is only reached through computed code the tracer does not follow
if bytes(rom[0x96FA - BASE:0x96FA - BASE + 3]) == bytes([0xCD, 0x4D, 0x00]):
    patch(0x96FB, [0x4D, 0], [S["J_WRTVRM"] & 255, S["J_WRTVRM"] >> 8])
    n += 1
print("BIOS VRAM calls redirected:", n)

for a in (0x4EF9, 0x9760, 0x977B):                     # paced scroll steps
    patch(a, [0xCD, 0xC6, 0x4A], [0xCD, S["J_SCROLL"] & 255, S["J_SCROLL"] >> 8])
patch(0x5D93, [0x21, 0x64, 0x00], [0x21, 0x01, 0x00])  # per-slot padding delay: W_SCROLL paces the loop
patch(0x47C2, [0x2B, 0x7C, 0xB5], [0xC3, S["J_DELAY"] & 255, S["J_DELAY"] >> 8])  # DELAY_HL
patch(0x4B89, [0x11, 0x02, 0xE0], [0xC3, S["J_SHROW"] & 255, S["J_SHROW"] >> 8])  # row shift
patch(0x54A5, [0xDB, 0x99, 0xCB, 0x77], [0xCD, S["J_FLICK"] & 255, S["J_FLICK"] >> 8, 0x00])
patch(0x7F65, [0x21, 0x9A, 0xFD], [0x21, S["CHAIN"] & 255, S["CHAIN"] >> 8])
# boot: INIT -> stub in the header's free bytes
patch(0x4002, [0x20, 0x40], [0x04, 0x40])
stub = [0xCD, 0x26, 0x40,          # call FIND_OWN_SLOT (enables page 2)
        0x3E, 0x02, 0x32, 0x00, 0x70,  # page 2 = bank 2 (engine installer)
        0xCD, 0x00, 0x80,          # call #8000
        0x3E, 0x01, 0x32, 0x00, 0x70,  # page 2 = bank 1 (game)
        0xC3, 0xA0, 0x40]          # jp COLD_START
patch(0x4004, [0] * len(stub), stub)

inst = open(os.path.join(msx2, "install.bin"), "rb").read()
bank2 = inst + b"\xFF" * (0x4000 - len(inst))
# Emulators guess the mapper from "ld (nnnn),a" opcodes; #77FF is an ASCII16-only
# bank address, so a run of them in the unused bank 3 makes the ROM autodetect as
# ASCII16 (otherwise openMSX picks Konami SCC and the boot hangs).
sig = bytes([0x32, 0xFF, 0x77]) * 32
bank3 = sig + b"\xFF" * (0x4000 - len(sig))
out = bytes(rom) + bank2 + bank3
os.makedirs(os.path.dirname(OUT), exist_ok=True)
open(OUT, "wb").write(out)
print("engine %04X-%04X (%d bytes), installer %d bytes -> %s" %
      (0xC000, eng_end, eng_end - 0xC000, len(inst), OUT))
