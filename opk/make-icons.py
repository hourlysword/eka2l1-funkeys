#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-or-later
"""The emulator's pictures, shrunk from opk/eka2l1-icon.png (a duck tank: pixel art 40x35 drawn 12.8 times bigger,
512x448, on a transparent background):
  32  the icon GMenu2X shows, eka2l1.png in the OPK (32 pixels wide is an exact 16x16 average of the picture)
  60  the picture RetroFE shows in Native games: a PNG beside the OPK, named like it
Each pixel is the area average of the part of the picture it covers, weighted by alpha (smooth edges, no colour from
the transparent background); the result is centred on a transparent square. Standard library only.

usage: opk/make-icons.py SIZE OUT.png [SOURCE.png]   (SOURCE: default eka2l1-icon.png beside this script)
"""
import os
import struct
import sys
import zlib


def read_png(path):
    """An 8-bit RGB or RGBA PNG, not interlaced: width, height and rows of (r, g, b, a)."""
    data = open(path, 'rb').read()
    if data[:8] != b'\x89PNG\r\n\x1a\n':
        sys.exit(f'{path}: not a PNG')
    pos, idat, w = 8, b'', None
    while pos < len(data):
        n, = struct.unpack('>I', data[pos:pos + 4])
        kind, body = data[pos + 4:pos + 8], data[pos + 8:pos + 8 + n]
        pos += 12 + n
        if kind == b'IHDR':
            w, h, depth, ctype, _, _, interlace = struct.unpack('>IIBBBBB', body)
        elif kind == b'IDAT':
            idat += body
    if w is None or depth != 8 or ctype not in (2, 6) or interlace:
        sys.exit(f'{path}: only 8-bit RGB or RGBA pictures, not interlaced')
    ch = 4 if ctype == 6 else 3
    raw = zlib.decompress(idat)
    stride = w * ch
    rows, prev, i = [], bytearray(stride), 0
    for _ in range(h):
        kind = raw[i]
        line = bytearray(raw[i + 1:i + 1 + stride])
        i += 1 + stride
        for x in range(stride):
            a = line[x - ch] if x >= ch else 0
            b = prev[x]
            c = prev[x - ch] if x >= ch else 0
            if kind == 1:
                line[x] = (line[x] + a) & 255
            elif kind == 2:
                line[x] = (line[x] + b) & 255
            elif kind == 3:
                line[x] = (line[x] + (a + b) // 2) & 255
            elif kind == 4:
                p = a + b - c
                pa, pb, pc = abs(p - a), abs(p - b), abs(p - c)
                line[x] = (line[x] + (a if pa <= pb and pa <= pc else b if pb <= pc else c)) & 255
        rows.append([tuple(line[x * ch:x * ch + ch]) + ((255,) if ch == 3 else ()) for x in range(w)])
        prev = line
    return w, h, rows


def shrink(px, w, h, W, H):
    """The w x h picture on W x H pixels: each the alpha-weighted average of the area it covers."""
    sx, sy = w / W, h / H
    out = []
    for Y in range(H):
        y0, y1 = Y * sy, (Y + 1) * sy
        row = []
        for X in range(W):
            x0, x1 = X * sx, (X + 1) * sx
            r = g = b = a = area = 0.0
            for y in range(int(y0), min(h, int(y1) + 1)):
                wy = min(y + 1, y1) - max(y, y0)
                if wy <= 0:
                    continue
                for x in range(int(x0), min(w, int(x1) + 1)):
                    wx = min(x + 1, x1) - max(x, x0)
                    if wx <= 0:
                        continue
                    pr, pg, pb, pa = px[y][x]
                    k = wx * wy * pa
                    r, g, b, a, area = r + pr * k, g + pg * k, b + pb * k, a + k, area + wx * wy
            row.append((round(r / a), round(g / a), round(b / a), round(a / area)) if a else (0, 0, 0, 0))
        out.append(row)
    return out


def write_png(path, px):
    h, w = len(px), len(px[0])
    raw = b''.join(b'\x00' + bytes(v for p in row for v in p) for row in px)

    def chunk(kind, data):
        return struct.pack('>I', len(data)) + kind + data + struct.pack('>I', zlib.crc32(kind + data) & 0xffffffff)

    with open(path, 'wb') as f:
        f.write(b'\x89PNG\r\n\x1a\n' + chunk(b'IHDR', struct.pack('>IIBBBBB', w, h, 8, 6, 0, 0, 0)) +
                chunk(b'IDAT', zlib.compress(raw, 9)) + chunk(b'IEND', b''))


def main():
    if len(sys.argv) not in (3, 4) or not sys.argv[1].isdigit():
        sys.exit(__doc__.strip().splitlines()[-1])
    size, out = int(sys.argv[1]), sys.argv[2]
    source = sys.argv[3] if len(sys.argv) == 4 else os.path.join(os.path.dirname(os.path.abspath(__file__)),
                                                                   'eka2l1-icon.png')
    w, h, px = read_png(source)
    scale = min(size / w, size / h)
    W, H = max(1, round(w * scale)), max(1, round(h * scale))
    art = shrink(px, w, h, W, H)
    square = [[(0, 0, 0, 0)] * size for _ in range(size)]
    oy, ox = (size - H) // 2, (size - W) // 2
    for y in range(H):
        square[oy + y][ox:ox + W] = art[y]
    write_png(out, square)


if __name__ == '__main__':
    main()
