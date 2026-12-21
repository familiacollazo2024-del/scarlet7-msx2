#!/usr/bin/env python
# -*- coding: utf-8 -*-
"""
x1art.py -- acha e despeja a arte dos arquivos decodificados da fita do X1.

Uso:  python x1art.py <pasta-com-os-.bin> <pasta-de-saida>
      python x1art.py <arquivo.bin> <saida.png> --at 7800 --stride 18 [--rows 400]

A segunda forma e para ajustar a mao: a deteccao automatica acerta a
largura na maioria dos blocos, mas alguns derivam de leve, e ai vale
tentar passos vizinhos (17, 18, 19...) ate a imagem parar de escorregar.

A arte do Scarlet 7 no X1 NAO e PCG e NAO e sprite de hardware (o X1 nao
tem nenhum): sao blocos retangulares de bitmap, um bit por pixel por
plano, desenhados por software na VRAM grafica. Por isso aqui tudo sai
em preto e branco: cada PNG e UM plano. No X1 sao tres planos (R, G, B),
guardados em bancos separados, o que da as 8 cores.

O que o programa faz:
  1. separa codigo de dados pela densidade de opcodes do Z80
  2. para cada regiao de dados, descobre a largura da linha por
     autocorrelacao (procura o pico, nao o maior valor bruto)
  3. renderiza a regiao como PNG nessa largura, e tambem no dobro dela

Sem dependencias: o PNG e escrito a mao com zlib da biblioteca padrao.
"""
import sys, os, zlib, struct, glob

WIN       = 1024      # janela de classificacao
Z80_HINT  = (0xCD, 0xC3, 0xC9, 0x3E, 0x21, 0x06, 0x11, 0x01, 0x23, 0x7E)
CODE_CUT  = 0.09      # densidade acima disto = codigo
MINREG    = 2048      # ignora regioes menores que isto


# ----------------------------------------------------------------- PNG
def write_png_1bpp(path, wbytes, rows, get_byte, scale=1):
    w = wbytes * 8
    raw = bytearray()
    for y in range(rows):
        for _ in range(scale):
            raw.append(0)
            for xb in range(wbytes):
                b = get_byte(y, xb)
                for k in range(8):
                    v = 255 if (b >> (7 - k)) & 1 else 0
                    for _ in range(scale):
                        raw.append(v)

    def chunk(tag, data):
        c = tag + data
        return (struct.pack(">I", len(data)) + c +
                struct.pack(">I", zlib.crc32(c) & 0xFFFFFFFF))

    out = b"\x89PNG\r\n\x1a\n"
    out += chunk(b"IHDR", struct.pack(">IIBBBBB",
                                      w * scale, rows * scale, 8, 0, 0, 0, 0))
    out += chunk(b"IDAT", zlib.compress(bytes(raw), 9))
    out += chunk(b"IEND", b"")
    open(path, "wb").write(out)
    return w * scale, rows * scale


# ------------------------------------------------- codigo contra dados
def classify(d):
    """Lista de (inicio, fim) das regioes que parecem dados, nao codigo."""
    flags = []
    for off in range(0, len(d), WIN):
        w = d[off:off + WIN]
        if not w:
            break
        dens = sum(w.count(x) for x in Z80_HINT) / float(len(w))
        allz = (w.count(0) == len(w))
        flags.append(dens < CODE_CUT and not allz)
    regs = []; start = None
    for i, f in enumerate(flags):
        if f and start is None:
            start = i * WIN
        elif not f and start is not None:
            regs.append((start, i * WIN)); start = None
    if start is not None:
        regs.append((start, len(d)))
    return [(a, b) for a, b in regs if b - a >= MINREG]


# ------------------------------------------------- largura da linha
def stride_score(d, a, b, s):
    n = 0; diff = 0
    step = max(1, (b - a) // 4000)          # amostra, para nao ficar lento
    for i in range(a, min(b, len(d) - s), step):
        n += 1
        diff += bin(d[i] ^ d[i + s]).count("1")
    return (8.0 - diff / float(n)) if n else 0.0


def detect_stride(d, a, b, lo=4, hi=80):
    sc = {s: stride_score(d, a, b, s) for s in range(lo - 1, hi + 2)}
    best = None
    for s in range(lo, hi + 1):
        # pico local: quanto o passo se destaca dos vizinhos
        peak = sc[s] - 0.5 * (sc[s - 1] + sc[s + 1])
        if best is None or peak > best[0]:
            best = (peak, s)
    return best[1], best[0]


# ----------------------------------------------------------------- main
CHUNK   = 4096        # cada pedaco procura a sua propria largura
MINPEAK = 0.25        # abaixo disto a largura nao convence: nao e imagem
PAGE    = 512         # altura maxima de um PNG, para dar para olhar


def main(indir, outdir):
    os.makedirs(outdir, exist_ok=True)
    index = []
    for fn in sorted(glob.glob(os.path.join(indir, "*.bin"))):
        d = open(fn, "rb").read()
        base = os.path.splitext(os.path.basename(fn))[0]
        regs = classify(d)
        if not regs:
            continue
        print("\n%s (%d bytes): %d regiao(oes) de dados" % (base, len(d), len(regs)))
        for ra, rb in regs:
            for ca in range(ra, rb, CHUNK):
                cb = min(ca + CHUNK, rb)
                if cb - ca < MINREG:
                    continue
                s_, peak = detect_stride(d, ca, cb)
                if peak < MINPEAK:
                    print("   %05x..%05x  passo %2d  pico %.2f  -- descartado"
                          % (ca, cb, s_, peak))
                    continue
                rows = (cb - ca) // s_
                page = 0
                y = 0
                while y < rows:
                    h = min(PAGE, rows - y)
                    if h < 16:
                        break
                    name = "%s_%05x_w%d_p%d.png" % (base, ca, s_ * 8, page)
                    path = os.path.join(outdir, name)

                    def gb(yy, xb, base_off=ca + y * s_, st=s_, d=d):
                        i = base_off + yy * st + xb
                        return d[i] if i < len(d) else 0

                    W, H = write_png_1bpp(path, s_, h, gb, scale=2)
                    index.append((base, ca, cb, s_, peak, s_ * 8, name))
                    print("   %05x..%05x  passo %2d  pico %.2f  ->  %s (%dx%d)"
                          % (ca, cb, s_, peak, name, W, H))
                    y += h
                    page += 1

    with open(os.path.join(outdir, "INDEX.txt"), "w", newline="") as f:
        f.write("arquivo   inicio  fim     passo  pico   largura  png\n")
        for base, a_, b_, st, peak, w, name in index:
            f.write("%-8s  %05x   %05x   %2d     %.2f   %4d px  %s\n"
                    % (base, a_, b_, st, peak, w, name))
    print("\n%d imagens em %s" % (len(index), outdir))


def manual(binfile, pngfile, at, stride, rows):
    d = open(binfile, "rb").read()
    if rows is None:
        rows = (len(d) - at) // stride
    rows = max(1, min(rows, (len(d) - at) // stride))

    def gb(y, xb):
        i = at + y * stride + xb
        return d[i] if i < len(d) else 0

    W, H = write_png_1bpp(pngfile, stride, rows, gb, scale=2)
    print("%s  offset %05x  passo %d bytes (%d px)  ->  %dx%d"
          % (pngfile, at, stride, stride * 8, W, H))


if __name__ == "__main__":
    av = sys.argv[1:]
    if "--at" in av or "--stride" in av:
        def opt(name, default=None):
            return int(av[av.index(name) + 1], 16 if name == "--at" else 10) \
                   if name in av else default
        if len(av) < 2:
            raise SystemExit(__doc__)
        manual(av[0], av[1], opt("--at", 0), opt("--stride", 18), opt("--rows"))
    elif len(av) == 2:
        main(av[0], av[1])
    else:
        raise SystemExit(__doc__)
