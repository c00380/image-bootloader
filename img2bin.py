"""Convert a picture into image.bin, the data file boot.asm shows.

usage: python img2bin.py picture [image.bin] [--mode WxHxB] [--fill] [--nodither]

Needs Pillow (pip install pillow).

  --mode WxHxB  800x600x16 (default), 640x480x16, 640x480x8, 800x600x8,
                1024x768x8, 1280x1024x8, 1024x768x16, 1280x1024x16. 16 = 65536 colours, 8 = 256 colours.
  --fill        crop the picture to fill the screen (default: keep the whole
                picture and add black bars)
  --nodither    no error diffusion
"""
import argparse
import struct

from PIL import Image, ImageFilter, ImageOps

SHARPEN = 40              # unsharp-mask strength (percent) after shrinking
MODES = {                 # (w, h, bpp): VBE mode number
    (640, 480, 8): 0x101, (800, 600, 8): 0x103, (1024, 768, 8): 0x105,
    (1280, 1024, 8): 0x107, (640, 480, 16): 0x111, (800, 600, 16): 0x114,
    (1024, 768, 16): 0x117, (1280, 1024, 16): 0x11A,
}


def fit(img, w, h, fill):
    img = ImageOps.exif_transpose(img).convert("RGB")
    sw, sh = img.size
    s = max(w / sw, h / sh) if fill else min(w / sw, h / sh)
    nw, nh = max(1, round(sw * s)), max(1, round(sh * s))
    img = img.resize((nw, nh), Image.LANCZOS)
    if s < 1:
        img = img.filter(ImageFilter.UnsharpMask(radius=1.2, percent=SHARPEN,
                                                 threshold=2))
    canvas = Image.new("RGB", (w, h), (0, 0, 0))
    canvas.paste(img, ((w - nw) // 2, (h - nh) // 2))
    return canvas


def to565(img, dither):
    """RGB image -> 5:6:5 little-endian bytes, Floyd-Steinberg diffused."""
    w, h = img.size
    px = img.tobytes()
    out = bytearray(w * h * 2)
    # error rows (3 channels) for the current and next row, with 1 pixel margin
    er = [0.0] * ((w + 2) * 3)
    en = [0.0] * ((w + 2) * 3)
    o = 0
    for y in range(h):
        base = y * w * 3
        for x in range(w):
            i = base + x * 3
            e = (x + 1) * 3
            res = []
            for c, bits in ((0, 5), (1, 6), (2, 5)):
                v = px[i + c] + (er[e + c] if dither else 0)
                m = (1 << bits) - 1
                q = int(v * m / 255.0 + 0.5)
                q = 0 if q < 0 else (m if q > m else q)
                if dither:
                    err = v - q * 255.0 / m
                    er[e + 3 + c] += err * 0.4375
                    en[e - 3 + c] += err * 0.1875
                    en[e + c] += err * 0.3125
                    en[e + 3 + c] += err * 0.0625
                res.append(q)
            val = (res[0] << 11) | (res[1] << 5) | res[2]
            out[o] = val & 255
            out[o + 1] = val >> 8
            o += 2
        er, en = en, [0.0] * ((w + 2) * 3)
    return bytes(out)


def parse_mode(text):
    try:
        mode = tuple(int(t) for t in text.lower().split("x"))
    except ValueError:
        mode = None
    if mode not in MODES:
        raise argparse.ArgumentTypeError(
            "choose one of: " + ", ".join("%dx%dx%d" % m for m in sorted(MODES)))
    return mode


def main():
    ap = argparse.ArgumentParser(description="Convert a picture into image.bin.")
    ap.add_argument("picture")
    ap.add_argument("output", nargs="?", default="image.bin")
    ap.add_argument("--mode", type=parse_mode, default=(800, 600, 16),
                    metavar="WxHxB")
    ap.add_argument("--fill", action="store_true")
    ap.add_argument("--nodither", action="store_true")
    args = ap.parse_args()

    w, h, bpp = args.mode
    dither = not args.nodither

    img = fit(Image.open(args.picture), w, h, args.fill)
    pal = bytes(768)
    if bpp == 8:
        q = img.quantize(256, method=Image.Quantize.MEDIANCUT,
                         dither=Image.Dither.FLOYDSTEINBERG if dither
                         else Image.Dither.NONE)
        data = q.tobytes()
        p = q.getpalette() or []
        pal = bytes(p[:768]) + bytes(max(0, 768 - len(p)))
    else:
        data = to565(img, dither)
    nsec = (len(data) + 511) // 512
    data += bytes(nsec * 512 - len(data))

    hdr = bytearray(struct.pack("<4sHHHBBI", b"IMG1", MODES[args.mode], w, h,
                                bpp, 0, nsec))
    hdr += bytes(256 - len(hdr))
    hdr += pal
    hdr += bytes(1536 - len(hdr))
    out = bytes(hdr) + data

    with open(args.output, "wb") as f:
        f.write(out)
    print("wrote %s: %dx%d, %d bit, VBE mode 0x%X"
          % (args.output, w, h, bpp, MODES[args.mode]))


if __name__ == "__main__":
    main()
