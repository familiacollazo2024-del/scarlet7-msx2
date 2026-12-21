"""Tiny PNG reader (8-bit RGB/RGBA, non-interlaced) for openMSX screenshots."""
import struct, zlib

def read(path):
    d = open(path, "rb").read()
    assert d[:8] == b"\x89PNG\r\n\x1a\n"
    i = 8; idat = b""
    while i < len(d):
        n, = struct.unpack(">I", d[i:i+4]); t = d[i+4:i+8]; c = d[i+8:i+8+n]; i += 12 + n
        if t == b"IHDR":
            w, h, bd, ct = struct.unpack(">IIBB", c[:10])
        elif t == b"IDAT":
            idat += c
    bpp = {2: 3, 6: 4}[ct]
    raw = zlib.decompress(idat); stride = w * bpp
    rows = []; prev = bytearray(stride); p = 0
    for y in range(h):
        f = raw[p]; line = bytearray(raw[p+1:p+1+stride]); p += 1 + stride
        for x in range(stride):
            a = line[x-bpp] if x >= bpp else 0; b = prev[x]; c = prev[x-bpp] if x >= bpp else 0
            if f == 1: line[x] = (line[x] + a) & 255
            elif f == 2: line[x] = (line[x] + b) & 255
            elif f == 3: line[x] = (line[x] + (a + b) // 2) & 255
            elif f == 4:
                pa, pb, pc = abs(b - c), abs(a - c), abs(a + b - 2*c)
                pr = a if pa <= pb and pa <= pc else (b if pb <= pc else c)
                line[x] = (line[x] + pr) & 255
        rows.append([tuple(line[x*bpp:x*bpp+3]) for x in range(w)]); prev = line
    return w, h, rows

def edges(path, lines=range(0, 140), thr=40):
    """first/last non-black png x per VDP line (row 48+2L)"""
    w, h, rows = read(path)
    out = []
    for L in lines:
        r = rows[48 + 2*L]
        xs = [x for x, px in enumerate(r) if max(px) > thr]
        out.append((L, xs[0] if xs else None, xs[-1] if xs else None))
    return out

if __name__ == "__main__":
    import sys
    for L, a, b in edges(sys.argv[1]):
        print(L, a, b)
