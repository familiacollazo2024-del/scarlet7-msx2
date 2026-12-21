"""Rebuild msx2/bios_calls.txt from a disassembly made by tools/disasm.py.

    python tools/bios_calls.py src/scarlet7.asm > msx2/bios_calls.txt

The list is what make_msx2.py needs in order to redirect the game's BIOS VRAM
calls to the engine; the disassembly itself is a derivative work of the
original ROM and stays out of this repository.
"""
import re, sys

ROUTINES = ("WRTVRM", "RDVRM", "LDIRVM", "LDIRMV", "FILVRM", "WRTVDP")
CALL = re.compile(r"\t(?:call|jp)\s+(?:(?:nz|z|nc|c|po|pe|p|m),)?(\w+)\s+; ([0-9A-F]{4})  ")

found = sorted((int(m.group(2), 16), m.group(1))
               for m in map(CALL.match, open(sys.argv[1], encoding="utf-8")) if m
               for _ in (1,) if m.group(1) in ROUTINES)

sys.stdout.write(__doc__.split("\n\n")[0] + "\n#\n")
sys.stdout.write("# addr  routine\n")
for a, r in found:
    sys.stdout.write("%04X  %s\n" % (a, r))
