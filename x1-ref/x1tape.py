#!/usr/bin/env python
# -*- coding: utf-8 -*-
"""
x1tape.py -- decodifica uma fita do Sharp X1 (.tap) nos arquivos gravados.

Uso:  python x1tape.py <fita.tap> <pasta-de-saida>

O .tap nao e imagem de disco: e o sinal de audio da fita, um bit por
amostra. O formato tem 256 bytes de cabecalho comecando em "TAPE", e
depois o fluxo de amostras, MSB primeiro.

Modulacao (CMT da Sharp, medida nesta fita):
  - um ciclo por bit, de duracao variavel
  - ciclo CURTO  (meio-ciclo de 1 amostra) = bit 0
  - ciclo LONGO  (meio-ciclo de 2 amostras) = bit 1
  - leader: tom longo continuo (bits 1)

Enquadramento: 9 bits por byte -- 8 bits de dados MSB primeiro, mais um
bit de stop em 1. Sem bit de start.

Sincronismo: depois do leader vem uma corrida de ~40 bits zero e outra
de ~40 bits um; o primeiro byte comeca logo apos. (Enquadrar o proprio
sincronismo e o que produz o falso "1F FF FF FF FF" no inicio.)

No primeiro bloco vem o cabecalho do X1: atributo, 17 bytes de nome.
"""
import sys, os

MAGIC = b"TAPE"
GAP   = 100          # amostras de silencio que separam gravacoes


def load_samples(path):
    d = open(path, "rb").read()
    if d[:4] != MAGIC:
        raise SystemExit("nao parece um .tap do X1: faltou a marca TAPE")
    body = d[0x100:]
    bits = bytearray()
    for b in body:
        for k in range(7, -1, -1):
            bits.append((b >> k) & 1)
    return bits


def half_cycles(bits):
    """Larguras dos meio-ciclos, em amostras."""
    out = []
    cur = bits[0]; n = 1
    for b in bits[1:]:
        if b == cur:
            n += 1
        else:
            out.append(n); cur = b; n = 1
    out.append(n)
    return out


def split_recordings(widths):
    """Separa as gravacoes pelos silencios."""
    segs = []; cur = []
    for n in widths:
        if n >= GAP:
            if cur:
                segs.append(cur); cur = []
        else:
            cur.append(n)
    if cur:
        segs.append(cur)
    return segs


def demodulate(widths):
    """Meio-ciclos -> bits. Curto = 0, longo = 1."""
    bs = bytearray(); i = 0; orphans = 0
    while i + 1 < len(widths):
        if widths[i] == widths[i + 1]:
            bs.append(0 if widths[i] == 1 else 1)
            i += 2
        else:
            orphans += 1
            i += 1
    return bs, orphans


def frame(bits, start):
    """9 bits por byte: 8 de dados MSB primeiro + stop em 1."""
    out = bytearray(); i = start; slips = 0
    while i + 9 <= len(bits):
        if bits[i + 8] != 1:
            i += 1; slips += 1
            continue
        v = 0
        for x in bits[i:i + 8]:
            v = (v << 1) | x
        out.append(v)
        i += 9
    return out, slips


SYNC_ZEROS = 20       # a corrida de zeros do sincronismo tem 40; 20 basta
SYNC_ONES  = 42       # a de uns tem EXATAMENTE 42, e o primeiro byte vem logo


def find_sync(bits):
    """
    Depois do leader vem o sincronismo: ~40 bits zero e 42 bits um.
    O primeiro byte comeca no bit seguinte aos 42.

    O detalhe que importa: se o primeiro byte comecar com bits 1 (por
    exemplo 0xC3), esses bits se fundem visualmente com a corrida de uns.
    Por isso contamos 42 a partir do fim dos zeros, em vez de procurar
    onde a corrida de uns termina -- essa busca comeria os bits do dado.
    """
    i = 0; n = len(bits)
    while i < n:
        while i < n and bits[i] != 0:
            i += 1
        z = i
        while i < n and bits[i] == 0:
            i += 1
        if i - z < SYNC_ZEROS:
            continue
        if i + SYNC_ONES > n:
            return None
        if all(bits[k] == 1 for k in range(i, i + SYNC_ONES)):
            return i + SYNC_ONES
    return None


def best_phase(bits):
    """
    Fase do primeiro byte. Primeiro tenta o sincronismo, que e exato.
    Alguns blocos foram gravados sem ele (a gravacao comeca no meio do
    fluxo); ai cai na busca pela fase com menos escorregoes de stop bit.
    """
    ph = find_sync(bits)
    if ph is not None and ph + 9 <= len(bits):
        return ph
    probe = min(len(bits), 9000)
    best = None
    for p in range(0, min(3000, len(bits) - 9)):
        o, sl = frame(bits[:probe], p)
        if o and (best is None or sl < best[0]):
            best = (sl, p)
            if sl == 0:
                break
    return best[1] if best else 0


def x1_name(blk):
    """Nome do arquivo, se este bloco for um cabecalho do X1."""
    if not blk or blk[0] != 0x01:            # atributo: binario
        return None
    raw = blk[1:18]
    if not raw or not all(0x20 <= c <= 0x7E for c in raw):
        return None
    return raw.decode("ascii").rstrip()


def main(tap, outdir):
    os.makedirs(outdir, exist_ok=True)
    bits = load_samples(tap)
    segs = split_recordings(half_cycles(bits))
    print("fita: %s" % tap)
    print("gravacoes encontradas: %d\n" % len(segs))
    n = 0
    for si, sw in enumerate(segs):
        bs, orph = demodulate(sw)
        if len(bs) < 64:
            continue
        ph = best_phase(bs)
        data, slips = frame(bs, ph)
        if len(data) < 32:
            continue
        name = x1_name(data)
        fn = os.path.join(outdir, "seg%d.bin" % si)
        open(fn, "wb").write(data)
        n += 1
        print("seg%-2d  %6d bytes  %4d escorregoes  %3d meio-ciclos orfaos  %s"
              % (si, len(data), slips, orph, ("nome: " + name) if name else ""))
    print("\n%d arquivos escritos em %s" % (n, outdir))


if __name__ == "__main__":
    if len(sys.argv) != 3:
        raise SystemExit(__doc__)
    main(sys.argv[1], sys.argv[2])
