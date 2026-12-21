# -*- coding: utf-8 -*-
"""
Da varios tipos de inimigo ao port MSX2 de Scarlet 7, por patch binario.

O QUE O JOGO FAZ HOJE
    O spawner S5BCB (0x5BCB) sorteia uma das 8 formacoes e cria objetos do
    tipo 2. O tratador desse tipo, L5CCC (0x5CCC), usa tres padroes fixos:

        estado 0/1  #0 (0x9880)          nasce e voa
        estado 2    #0 <-> #7 (0x9960)   alterna pelo bit 0 de ix+3 -- o pulso
        estado 3    #1 (0x98A0)          abre e atira; dura 46 quadros

    Esses tres padroes nao sao usados por mais ninguem: as unicas quatro
    referencias a 0x9880/0x9960/0x98A0 na ROM inteira sao os quatro sitios
    que este patch reescreve.

O QUE O PATCH FAZ
    A struct de objeto tem 10 bytes e este tipo so escreve ix+0..6 e ix+9,
    entao **ix+7 esta livre**. O patch guarda ali um indice de tipo, escolhido
    pela formacao, e troca os tres `ld hl,D98xx` por uma consulta a uma tabela
    de ponteiros. Mesmo comportamento, N criaturas.

ONDE CABE
    Os bancos do jogo (0x4000-0xBFFF) tem 449 bytes livres em tres buracos.
    Nao da para usar os bancos 2 e 3 da ROM de 64 KB: o mapeador ASCII16 nao
    os deixa visiveis enquanto o jogo roda.

        0xB6D9  264 bytes  codigo + FTYPE + PTAB + 4 padroes
        0x9FA0   96 bytes  3 padroes
        0xA789   87 bytes  2 padroes

    Tipo 0 nao gasta nada: seus ponteiros apontam para os padroes originais
    do banco, que `designs.py` continua desenhando. Sobram 9 padroes = 3
    criaturas novas, teto deste patch.

Uso:
    python gfx/patch.py                        -> "Scarlet 7 (MSX2) - tipos.rom"
    python gfx/patch.py --inplace              -> grava na ROM (faz .bak antes)
    python gfx/patch.py entrada.rom saida.rom  -> encadeia depois de make_msx2.py

Depois de reconstruir a ROM com tools/make_msx2.py este patch precisa ser
aplicado de novo: make_msx2.py reescreve os bancos do jogo a partir da ROM
MSX1 original e leva junto os buracos livres que o patch usa.
"""
import os, sys, shutil

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(HERE)
ROM  = os.path.join(ROOT, "Scarlet 7 (MSX2).rom")
BASE = 0x4000                       # bancos 0-1 em 0x4000-0xBFFF = arquivo 0x0000-0x7FFF
BANK = 0x9880 - BASE                # banco de sprites no arquivo

sys.path.insert(0, HERE)
import designs

TYPELAT = 0xE42C                    # byte de RAM livre: variaveis do jogo acabam em 0xE42B
SLOT0   = (0x9880, 0x9960, 0x98A0)  # os tres padroes do tipo 0, no banco

# ---------------------------------------------------------------- arte -----
def grid(s):
    rows = s.strip("\n").split("\n")
    if len(rows) != 16 or any(len(r) != 16 for r in rows):
        raise SystemExit("padrao precisa ser 16x16")
    return [[1 if ch == "#" else 0 for ch in r] for r in rows]

def tobytes(g):
    """16x16 -> 32 bytes: 16 da metade esquerda, depois 16 da direita."""
    out = bytearray()
    for half in (0, 8):
        for r in range(16):
            v = 0
            for c in range(8):
                v = (v << 1) | g[r][half + c]
            out.append(v)
    return bytes(out)

# -------------------------------------------------------------- codigo -----
H1, H1N = 0xB6D9, 264
H2, H2N = 0x9FA0, 96
H3, H3N = 0xA789, 87

SAVETYPE = H1
PATF     = SAVETYPE + 18
SPAWNPAT = PATF     + 26
PULSE    = SPAWNPAT + 10
PATC     = PULSE    + 12
MAKE2    = PATC     + 5
FTYPE    = MAKE2    + 11            # 8 bytes: formacao -> tipo
PTAB     = FTYPE    + 8             # 3 palavras por tipo
NT       = len(designs.TIPOS)
FRAMES1  = PTAB + 6 * NT            # padroes que cabem no buraco grande

def w(a):   return [a & 255, a >> 8]

def code():
    c = []
    # SAVETYPE: entra com A = formacao 0..7; sai como o original (BC = A*2).
    # HL esta morto aqui: so e carregado em 0x5BDA.
    c += [0xF5]                      # push af
    c += [0x6F, 0x26, 0x00]          # ld l,a / ld h,0
    c += [0x01] + w(FTYPE)           # ld bc,FTYPE
    c += [0x09, 0x7E]                # add hl,bc / ld a,(hl)
    c += [0x32] + w(TYPELAT)         # ld (TYPELAT),a
    c += [0xF1, 0x87, 0x06, 0x00, 0x4F, 0xC9]
    assert len(c) == 18, len(c)

    p = []                           # PATF: A = quadro 0..2, ix+7 = tipo
    p += [0x47]                      # ld b,a
    p += [0xDD, 0x7E, 0x07]          # ld a,(ix+7)
    p += [0xFE, NT, 0x38, 0x01, 0xAF]  # cp NT / jr c,+1 / xor a   (tipo invalido -> 0)
    p += [0x4F, 0x87, 0x81, 0x80, 0x87]  # c=t / a=2t / +t=3t / +b / *2
    p += [0x6F, 0x26, 0x00]          # ld l,a / ld h,0
    p += [0x01] + w(PTAB) + [0x09]   # ld bc,PTAB / add hl,bc
    p += [0x4E, 0x23, 0x66, 0x69]    # ld c,(hl) / inc hl / ld h,(hl) / ld l,c
    p += [0xC9]
    assert len(p) == 26, len(p)
    c += p

    s = [0x3A] + w(TYPELAT) + [0xDD, 0x77, 0x07, 0xAF, 0xC3] + w(PATF)
    assert len(s) == 10, len(s)
    c += s

    u = [0x3E, 0x00, 0xDD, 0xCB, 0x03, 0x46, 0x28, 0x01, 0x3C, 0xC3] + w(PATF)
    assert len(u) == 12, len(u)
    c += u

    c += [0x3E, 0x02, 0xC3] + w(PATF)                                   # PATC
    c += [0xDD, 0x36, 0x00, 0x02, 0x3A] + w(TYPELAT) + [0xDD, 0x77, 0x07, 0xC9]
    assert len(c) == 82, len(c)
    return c

# Nenhum registrador fora de A/BC/HL e tocado: DE carrega o destino em VRAM
# nos tres sitios e precisa sobreviver.

SITES = [
    (0x5BD6, [0x87, 0x06, 0x00, 0x4F],
             lambda: [0xCD] + w(SAVETYPE) + [0x00]),
    (0x5C22, [0x21, 0x80, 0x98],
             lambda: [0xCD] + w(SPAWNPAT)),
    (0x5D20, [0x21, 0x80, 0x98, 0xDD, 0x7E, 0x03, 0xCB, 0x47, 0x28, 0x03,
              0x21, 0x60, 0x99],
             lambda: [0xCD] + w(PULSE) + [0x00] * 10),
    (0x5D4A, [0x21, 0xA0, 0x98],
             lambda: [0xCD] + w(PATC)),
    (0x5156, [0xDD, 0x36, 0x00, 0x02, 0xC9],
             lambda: [0xCD] + w(MAKE2) + [0xC9, 0x00]),
]

# ---------------------------------------------------------------------------
def main():
    global ROM
    inplace = "--inplace" in sys.argv
    livre_arg = [a for a in sys.argv[1:] if not a.startswith("-")]
    saida = None
    if livre_arg:
        ROM = livre_arg[0]
        if len(livre_arg) > 1:
            saida = livre_arg[1]
    if not os.path.exists(ROM):
        raise SystemExit("nao achei a ROM: %s" % ROM)
    rom = bytearray(open(ROM, "rb").read())
    if len(rom) != 65536:
        raise SystemExit("ROM com tamanho inesperado: %d" % len(rom))

    def put(addr, data):
        i = addr - BASE
        rom[i:i + len(data)] = bytes(data)

    def check_free(addr, n):
        i = addr - BASE
        if any(b != 0 for b in rom[i:i + n]):
            raise SystemExit("0x%04X nao esta livre -- a ROM ja foi alterada?" % addr)

    if NT < 1 or NT > 4:
        raise SystemExit("TIPOS precisa ter de 1 a 4 entradas (cabem 9 padroes novos)")

    # 1. endereco de cada quadro
    livres = ([FRAMES1 + 32 * i for i in range((H1 + H1N - FRAMES1) // 32)] +
              [H2 + 32 * i for i in range(H2N // 32)] +
              [H3 + 32 * i for i in range(H3N // 32)])
    ptab, usados = [], 0
    for t, nome in enumerate(designs.TIPOS):
        if t == 0:
            ptab += list(SLOT0)
        else:
            if usados + 3 > len(livres):
                raise SystemExit("sem espaco para o tipo %d (%s)" % (t, nome))
            ptab += livres[usados:usados + 3]
            usados += 3

    # 2. conferir que tudo que vamos escrever esta mesmo vazio
    for a, n in ((H1, H1N), (H2, H2N), (H3, H3N)):
        check_free(a, n)

    # 3. conferir e aplicar os cinco sitios
    for addr, old, new in SITES:
        i = addr - BASE
        if bytes(rom[i:i + len(old)]) != bytes(old):
            raise SystemExit("bytes inesperados em 0x%04X: %s (esperava %s)"
                             % (addr, rom[i:i + len(old)].hex(), bytes(old).hex()))
    for addr, old, new in SITES:
        put(addr, new())
        print("sitio 0x%04X  %-26s -> %s" % (addr, bytes(old).hex(), bytes(new()).hex()))

    # 4. codigo, tabela de formacoes, tabela de ponteiros
    put(SAVETYPE, code())
    f = list(designs.FORMACAO)
    if len(f) != 8 or any(not 0 <= x < NT for x in f):
        raise SystemExit("FORMACAO precisa ter 8 valores entre 0 e %d" % (NT - 1))
    put(FTYPE, f)
    t = []
    for a in ptab:
        t += [a & 255, a >> 8]
    put(PTAB, t)

    # 5. a arte
    for t_i, nome in enumerate(designs.TIPOS):
        arte = designs.SETS[nome]
        for q in range(3):
            b = tobytes(grid(arte[q]))
            a = ptab[3 * t_i + q]
            put(a, b)
        print("tipo %d  %-8s quadros em %s"
              % (t_i, nome, " ".join("0x%04X" % x for x in ptab[3 * t_i:3 * t_i + 3])))

    print("codigo 0x%04X-0x%04X  FTYPE 0x%04X  PTAB 0x%04X  tipos %d"
          % (SAVETYPE, SAVETYPE + 81, FTYPE, PTAB, NT))

    if inplace:
        bak = ROM + ".bak"
        if not os.path.exists(bak):
            shutil.copy2(ROM, bak); print("backup: %s" % bak)
        out = ROM
    elif saida:
        out = saida
    else:
        out = os.path.join(ROOT, "Scarlet 7 (MSX2) - tipos.rom")
    open(out, "wb").write(bytes(rom))
    print("gravado: %s" % out)


if __name__ == "__main__":
    main()
