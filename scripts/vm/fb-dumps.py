#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-or-later
"""Turn the screen dumps of a test VM run (FKVMFB blocks in its log) into PNG files.

usage: scripts/vm/fb-dumps.py <run log> <output directory>
       scripts/vm/fb-dumps.py --raw <screen dump>...   (a FunKey's /dev/fb0: 240x240 RGB565, 480 bytes a line)

Prints one line per dump: its file and the mean brightness, which tells a black screen from a picture without
viewing it.

From my other FunKey S projects, without their test ROM's checks.
"""
import base64
import gzip
import os
import struct
import sys
import zlib


def png(path, width, height, rows):
    def chunk(kind, data):
        return struct.pack(">I", len(data)) + kind + data + struct.pack(">I", zlib.crc32(kind + data))

    raw = b"".join(b"\0" + row for row in rows)
    with open(path, "wb") as f:
        f.write(b"\x89PNG\r\n\x1a\n")
        f.write(chunk(b"IHDR", struct.pack(">IIBBBBB", width, height, 8, 2, 0, 0, 0)))
        f.write(chunk(b"IDAT", zlib.compress(raw, 9)))
        f.write(chunk(b"IEND", b""))


def rgb_rows(data, width, height, bpp, stride):
    for y in range(height):
        line = data[y * stride : y * stride + width * bpp // 8]
        if bpp == 32:  # XRGB8888, little-endian: B, G, R, X
            yield bytes(c for x in range(width) for c in (line[4 * x + 2], line[4 * x + 1], line[4 * x]))
        elif bpp == 16:  # RGB565, little-endian
            out = bytearray()
            for (v,) in struct.iter_unpack("<H", line):
                r, g, b = v >> 11, (v >> 5) & 0x3F, v & 0x1F
                out += bytes(((r << 3) | (r >> 2), (g << 2) | (g >> 4), (b << 3) | (b >> 2)))
            yield bytes(out)
        else:
            raise SystemExit(f"unsupported depth: {bpp} bits per pixel")


def report_png(path, width, height, bpp, stride, data):
    rows = list(rgb_rows(data, width, height, bpp, stride))
    png(path, width, height, rows)
    total = sum(sum(row) for row in rows)
    print(f"{path}: {width}x{height}, {bpp} bits per pixel, brightness {total / (width * height * 3):.1f}")


def main():
    if len(sys.argv) >= 3 and sys.argv[1] == "--raw":
        for raw in sys.argv[2:]:
            with open(raw, "rb") as f:
                report_png(os.path.splitext(raw)[0] + ".png", 240, 240, 16, 480, f.read())
        return
    if len(sys.argv) != 3:
        raise SystemExit(__doc__)
    log, out = sys.argv[1:]
    os.makedirs(out, exist_ok=True)
    block = None
    for line in open(log, encoding="utf-8", errors="replace"):
        line = line.strip()
        if line.startswith("FKVMFB begin "):
            name, size, bpp, stride = line.split()[2:6]
            width, height = (int(v) for v in size.split(","))
            block = (name, width, height, int(bpp), int(stride), [])
        elif line == "FKVMFB end" and block:
            name, width, height, bpp, stride, text = block
            data = gzip.decompress(base64.b64decode("".join(text)))
            report_png(os.path.join(out, name + ".png"), width, height, bpp, stride, data)
            block = None
        elif block:
            block[5].append(line)


if __name__ == "__main__":
    main()
