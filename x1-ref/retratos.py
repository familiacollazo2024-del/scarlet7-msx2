#!/usr/bin/env python
# -*- coding: utf-8 -*-
"""
retratos.py -- monta a folha de referencia com os painéis de retrato.

Uso:  python retratos.py out/files/seg5.bin out/art/retratos.png

Uso:  python retratos.py <bin> <png> [--de 4c00] [--ate 7700] [--passo 18]

Os retratos do Scarlet 7 estao todos no seg5, entre 0x7700 e 0x8A00,
guardados como paineis de 144 px de largura (18 bytes por linha),
empilhados e separados por uma linha de tinta cheia OU por uma faixa de
linhas vazias -- varios paineis tem so uma das duas, e exigir as duas
nao acha quase nada. O programa corta nesses separadores, recorta cada
painel e os dispoe lado a lado numa folha unica.

--de (em hexa) escolhe de onde pegar. A varredura recua ate la, mas
sempre caindo na mesma FASE de linha (funcao snap): comecar fora da
fase parte o primeiro painel ao meio.

   --de 4c00 --ate 7700   as naves, os mechas e os cockpits
   --de 7700              os retratos (o padrao)

Como todo o resto aqui: um plano, 1 bit por pixel. Veja o README.
"""
import sys, os, zlib, struct

STRIDE  = 18          # 144 px -- mude com --passo
ANCHOR  = 0x6400           # a fase das linhas: os paineis estao alinhados
                           # a este endereco, e mover o inicio da varredura
                           # para um ponto fora da fase parte o primeiro
                           # painel ao meio
A1      = 0x8A00           # fim da varredura (= --ate)
KEEP    = 0x7700           # daqui para a frente sao os retratos
UNTIL   = 0x8A00           # ... e ate aqui
SLACK   = 0x400            # quanto varrer alem do filtro, para fechar o ultimo painel
KEEP_AT = KEEP             # os filtros em vigor nesta execucao
UNTIL_AT = UNTIL
RULE    = 0.60        # um fio horizontal que cruza esta fracao da largura
EMPTY   = 0.02        # tinta abaixo disto conta como linha vazia
EMPTYRUN = 4          # so uma faixa deste tamanho conta como separador
MINH    = 36          # painel mais baixo que isto e lixo
MAXH    = 160
ACROSS  = 3
GUT     = 6           # goteira entre paineis, em pixels


def snap(addr):
    """Desce o endereco ate cair na mesma fase de linha do ANCHOR."""
    if addr >= ANCHOR:
        return ANCHOR + ((addr - ANCHOR) // STRIDE) * STRIDE
    n = (ANCHOR - addr + STRIDE - 1) // STRIDE
    return ANCHOR - n * STRIDE


def ink(row):
    return sum(bin(b).count("1") for b in row)


def longest_run(row):
    """Maior sequencia de pixels acesos na linha, em pixels."""
    best = cur = 0
    for b in row:
        for k in range(7, -1, -1):
            if (b >> k) & 1:
                cur += 1
                if cur > best:
                    best = cur
            else:
                cur = 0
    return best


def find_panels(d, A0):
    """
    Corta nos separadores. Sao de duas formas, e e preciso as duas:

      - um FIO horizontal que cruza o painel. Cuidado: um fio de 1 px
        atravessando 144 px tem so ~12% de tinta, entao medir "fracao de
        tinta na linha" nao o encontra. O que o identifica e a maior
        sequencia contigua de pixels acesos.
      - uma FAIXA de linhas vazias, de EMPTYRUN linhas para cima. O
        minimo importa: nos desenhos de nave, que sao linha fina sobre
        preto, linhas quase vazias aparecem dentro da figura, e aceitar
        uma so parte o desenho ao meio.
    """
    rows = (A1 - A0) // STRIDE
    W = STRIDE * 8
    sep = [False] * rows
    empty = [False] * rows
    for y in range(rows):
        r = d[A0 + y*STRIDE: A0 + y*STRIDE + STRIDE]
        if longest_run(r) >= RULE * W:
            sep[y] = True
        if ink(r) < EMPTY * W:
            empty[y] = True
    y = 0
    while y < rows:
        if empty[y]:
            s0 = y
            while y < rows and empty[y]:
                y += 1
            if y - s0 >= EMPTYRUN:
                for k in range(s0, y):
                    sep[k] = True
        else:
            y += 1
    groups = []
    y = 0
    while y < rows:
        if sep[y]:
            s0 = y
            while y < rows and sep[y]:
                y += 1
            groups.append((s0, y))
        else:
            y += 1
    panels = []
    for i in range(len(groups) - 1):
        a_, b_ = groups[i][1], groups[i + 1][0]
        off = A0 + a_ * STRIDE
        if MINH <= b_ - a_ <= MAXH and KEEP_AT <= off < UNTIL_AT:
            panels.append((a_, b_))
    return panels


def write_png(path, w, h, buf, scale=2):
    raw = bytearray()
    for y in range(h):
        for _ in range(scale):
            raw.append(0)
            for x in range(w):
                v = buf[y * w + x]
                for _ in range(scale):
                    raw.append(v)

    def chunk(tag, data):
        c = tag + data
        return (struct.pack(">I", len(data)) + c +
                struct.pack(">I", zlib.crc32(c) & 0xFFFFFFFF))

    out = b"\x89PNG\r\n\x1a\n"
    out += chunk(b"IHDR", struct.pack(">IIBBBBB", w*scale, h*scale, 8, 0, 0, 0, 0))
    out += chunk(b"IDAT", zlib.compress(bytes(raw), 9))
    out += chunk(b"IEND", b"")
    open(path, "wb").write(out)
    return w * scale, h * scale


def main(binfile, pngfile, keep):
    global A1
    d = open(binfile, "rb").read()
    # varre ALEM do filtro: o ultimo painel da faixa so e reconhecido se
    # o separador que o fecha tambem for lido. Parar a varredura no
    # proprio --ate perde um painel em cada folha.
    A1 = min(UNTIL_AT + SLACK, len(d))
    A0 = snap(keep)
    panels = find_panels(d, A0)
    if not panels:
        raise SystemExit("nenhum painel encontrado")
    pw = STRIDE * 8
    # altura por FILEIRA, nao global: com uma altura so, um painel alto
    # obriga todos os outros a deixar um vazio enorme embaixo
    rows_of = [panels[i:i + ACROSS] for i in range(0, len(panels), ACROSS)]
    heights = [max(b - a for a, b in r) for r in rows_of]
    W = ACROSS * pw + (ACROSS + 1) * GUT
    H = sum(heights) + (len(heights) + 1) * GUT
    buf = bytearray([128]) * (W * H)        # fundo cinza, para a moldura aparecer
    ytop = []
    acc = GUT
    for hh in heights:
        ytop.append(acc); acc += hh + GUT
    for i, (a, b) in enumerate(panels):
        cx = GUT + (i % ACROSS) * (pw + GUT)
        cy = ytop[i // ACROSS]
        for y in range(b - a):
            src = A0 + (a + y) * STRIDE
            for xb in range(STRIDE):
                byte = d[src + xb] if src + xb < len(d) else 0
                for k in range(8):
                    v = 255 if (byte >> (7 - k)) & 1 else 0
                    buf[(cy + y) * W + cx + xb * 8 + k] = v
    w, h = write_png(pngfile, W, H, buf)
    print("%d paineis -> %s (%dx%d)" % (len(panels), pngfile, w, h))
    # o indice acompanha o nome do PNG: duas folhas na mesma pasta nao
    # podem escrever no mesmo arquivo (naves.png apagava o indice dos
    # retratos, e a listagem saia trocada)
    idx = os.path.splitext(pngfile)[0] + ".txt"
    with open(idx, "w", newline="") as f:
        f.write("painel  offset   linhas  altura\n")
        for i, (a, b) in enumerate(panels):
            f.write("%4d    %05x   %4d    %3d\n"
                    % (i, A0 + a * STRIDE, a, b - a))
    print("indice -> %s" % idx)


if __name__ == "__main__":
    av = sys.argv[1:]
    if len(av) < 2:
        raise SystemExit(__doc__)
    keep = KEEP
    until = UNTIL
    if "--de" in av:
        keep = int(av[av.index("--de") + 1], 16)
    if "--ate" in av:
        until = int(av[av.index("--ate") + 1], 16)
    if "--passo" in av:
        STRIDE = int(av[av.index("--passo") + 1])
    KEEP_AT, UNTIL_AT = keep, until
    main(av[0], av[1], keep)
