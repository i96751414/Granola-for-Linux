#!/usr/bin/env python3
"""Replace Granola's tray icons with the app icon, scaled to each one's size.

usage: tray-icon.py SOURCE.png TARGET.png [TARGET.png ...]

On every platform but Windows, Granola's tray loads icons/iconTemplate.png
(plus its @2x/@3x variants). Those are macOS "template" images: a pure black
glyph that macOS recolours to suit the menu bar. Linux panels show them as
they are, so the icon is invisible on a dark panel. A white glyph would vanish
on a light panel instead, so use the coloured app icon, which reads on both.
Only Windows ever swaps the tray image at runtime, so replacing the files is
enough.

Each target keeps its own pixel size: Electron publishes the image as is, and
the 1024 px source would otherwise go to the panel as 4 MB of raw pixels.
Standard library only, so this handles the format Granola ships (8-bit RGB or
RGBA, not interlaced) and refuses anything else.
"""
import struct
import sys
import zlib

SIGNATURE = b"\x89PNG\r\n\x1a\n"


def read_png(path):
    data = open(path, "rb").read()
    if not data.startswith(SIGNATURE):
        sys.exit(f"{path}: not a PNG")
    pos, idat, header = 8, [], None
    while pos < len(data):
        length, kind = struct.unpack(">I4s", data[pos:pos + 8])
        body = data[pos + 8:pos + 8 + length]
        if kind == b"IHDR":
            header = struct.unpack(">IIBBBBB", body)
        elif kind == b"IDAT":
            idat.append(body)
        pos += 12 + length
    width, height, depth, colour, _, _, interlace = header
    if depth != 8 or colour not in (2, 6) or interlace:
        sys.exit(f"{path}: unsupported PNG (depth {depth}, colour type {colour}, interlace {interlace})")
    bpp = 4 if colour == 6 else 3
    raw = zlib.decompress(b"".join(idat))
    stride = width * bpp
    prev = bytearray(stride)
    pixels = bytearray()
    for y in range(height):
        start = y * (stride + 1)
        kind = raw[start]
        line = bytearray(raw[start + 1:start + 1 + stride])
        if kind == 1:
            for x in range(bpp, stride):
                line[x] = (line[x] + line[x - bpp]) & 0xFF
        elif kind == 2:
            for x in range(stride):
                line[x] = (line[x] + prev[x]) & 0xFF
        elif kind == 3:
            for x in range(stride):
                left = line[x - bpp] if x >= bpp else 0
                line[x] = (line[x] + ((left + prev[x]) >> 1)) & 0xFF
        elif kind == 4:
            for x in range(stride):
                a = line[x - bpp] if x >= bpp else 0
                b = prev[x]
                c = prev[x - bpp] if x >= bpp else 0
                p = a + b - c
                pa, pb, pc = abs(p - a), abs(p - b), abs(p - c)
                line[x] = (line[x] + (a if pa <= pb and pa <= pc else b if pb <= pc else c)) & 0xFF
        elif kind != 0:
            sys.exit(f"{path}: bad PNG filter type {kind}")
        prev = line
        if bpp == 4:
            pixels += line
        else:
            for x in range(0, stride, 3):
                pixels += line[x:x + 3] + b"\xff"
    return width, height, pixels


def scale(width, height, pixels, out_w, out_h):
    """Area-average downscale on premultiplied alpha, so edges get no dark fringe."""
    out = bytearray()
    for oy in range(out_h):
        y0, y1 = oy * height // out_h, max(oy * height // out_h + 1, (oy + 1) * height // out_h)
        for ox in range(out_w):
            x0, x1 = ox * width // out_w, max(ox * width // out_w + 1, (ox + 1) * width // out_w)
            r = g = b = a = 0
            for y in range(y0, y1):
                row = y * width * 4
                for x in range(x0, x1):
                    i = row + x * 4
                    alpha = pixels[i + 3]
                    r += pixels[i] * alpha
                    g += pixels[i + 1] * alpha
                    b += pixels[i + 2] * alpha
                    a += alpha
            n = (y1 - y0) * (x1 - x0)
            if a:
                out += bytes((round(r / a), round(g / a), round(b / a), round(a / n)))
            else:
                out += b"\0\0\0\0"
    return out


def write_png(path, width, height, pixels):
    def chunk(kind, body):
        return struct.pack(">I", len(body)) + kind + body + struct.pack(">I", zlib.crc32(kind + body))

    rows = b"".join(b"\0" + bytes(pixels[y * width * 4:(y + 1) * width * 4]) for y in range(height))
    with open(path, "wb") as f:
        f.write(SIGNATURE)
        f.write(chunk(b"IHDR", struct.pack(">IIBBBBB", width, height, 8, 6, 0, 0, 0)))
        f.write(chunk(b"IDAT", zlib.compress(rows, 9)))
        f.write(chunk(b"IEND", b""))


def main():
    if len(sys.argv) < 3:
        sys.exit(__doc__.strip().splitlines()[2])
    width, height, pixels = read_png(sys.argv[1])
    for target in sys.argv[2:]:
        out_w, out_h, _ = read_png(target)
        write_png(target, out_w, out_h, scale(width, height, pixels, out_w, out_h))
        print(f"    tray icon: {target.rsplit('/', 1)[-1]} ({out_w}x{out_h})")


main()
