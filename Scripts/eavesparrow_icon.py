#!/usr/bin/env python3
"""B 案优化：宣纸朱雀 + 音符（喙前 ♫ 连梁八分音符）"""
import math, os
from PIL import Image, ImageDraw, ImageFilter

S, SS = 1024, 2
W = S * SS
MARGIN, RAD = 84, 188
OUT = "/tmp/iconcand4"
os.makedirs(OUT, exist_ok=True)
SPARROW_SRC = os.path.join(os.path.dirname(os.path.abspath(__file__)), "icon_assets", "sparrow_mask.png")

PAPER = (246, 241, 231)
INK = (30, 33, 44)
VERM = (224, 82, 44)


def sc(pts):
    return [(x * SS, y * SS) for x, y in pts]


def cr_spline(pts, closed=True, n=22):
    out, N = [], len(pts)
    rng = range(N) if closed else range(N - 1)
    for i in rng:
        p0 = pts[(i - 1) % N] if closed else pts[max(i - 1, 0)]
        p1 = pts[i]
        p2 = pts[(i + 1) % N] if closed else pts[min(i + 1, N - 1)]
        p3 = pts[(i + 2) % N] if closed else pts[min(i + 2, N - 1)]
        for k in range(n):
            t = k / n
            t2, t3 = t * t, t * t * t
            x = 0.5 * ((2 * p1[0]) + (-p0[0] + p2[0]) * t + (2 * p0[0] - 5 * p1[0] + 4 * p2[0] - p3[0]) * t2 + (-p0[0] + 3 * p1[0] - 3 * p2[0] + p3[0]) * t3)
            y = 0.5 * ((2 * p1[1]) + (-p0[1] + p2[1]) * t + (2 * p0[1] - 5 * p1[1] + 4 * p2[1] - p3[1]) * t2 + (-p0[1] + 3 * p1[1] - 3 * p2[1] + p3[1]) * t3)
            out.append((x, y))
    return out


def container(bg):
    canvas = Image.new("RGBA", (W, W), (0, 0, 0, 0))
    sh = Image.new("RGBA", (W, W), (0, 0, 0, 0))
    ImageDraw.Draw(sh).rounded_rectangle(
        [MARGIN * SS, (MARGIN + 14) * SS, (S - MARGIN) * SS, (S - MARGIN + 14) * SS],
        radius=RAD * SS, fill=(0, 0, 0, 72))
    canvas = Image.alpha_composite(canvas, sh.filter(ImageFilter.GaussianBlur(16 * SS)))
    bgimg = bg.convert("RGBA").resize((W, W), Image.LANCZOS)
    mask = Image.new("L", (W, W), 0)
    ImageDraw.Draw(mask).rounded_rectangle(
        [MARGIN * SS, MARGIN * SS, (S - MARGIN) * SS, (S - MARGIN) * SS],
        radius=RAD * SS, fill=255)
    canvas.paste(bgimg, (0, 0), mask)
    rim = Image.new("RGBA", (W, W), (0, 0, 0, 0))
    ImageDraw.Draw(rim).rounded_rectangle(
        [MARGIN * SS + 3, MARGIN * SS + 3, (S - MARGIN) * SS - 3, (S - MARGIN) * SS - 3],
        radius=(RAD - 3) * SS, outline=(255, 255, 255, 44), width=3 * SS)
    return Image.alpha_composite(canvas, rim)


def bez(p0, c1, p2, n=60):
    pts = []
    for i in range(n + 1):
        t = i / n
        x = (1 - t) ** 2 * p0[0] + 2 * (1 - t) * t * c1[0] + t ** 2 * p2[0]
        y = (1 - t) ** 2 * p0[1] + 2 * (1 - t) * t * c1[1] + t ** 2 * p2[1]
        pts.append((x, y))
    return pts


def make_note_pair(u, color, angle=-10):
    """Beamed eighth-note pair (♫). u = base unit in logical px. Returns RGBA image."""
    pad = 220  # logical padding inside temp canvas
    size = int((2.6 * u + 2 * pad) * SS)
    im = Image.new("RGBA", (size, size), (0, 0, 0, 0))
    d = ImageDraw.Draw(im)

    def C(x, y):
        # local coords around origin → temp canvas coords supersampled
        return ((pad + 1.3 * u + x) * SS, (pad + 1.3 * u + y) * SS)

    col = color + (255,) if len(color) == 3 else color
    stem_w = 0.105 * u
    # heads (tilted ellipses)
    for (hx, hy) in ((0.0, 0.0), (1.02 * u, -0.26 * u)):
        rx, ry, rot = 0.32 * u, 0.23 * u, math.radians(-24)
        pts = []
        for k in range(48):
            th = 2 * math.pi * k / 48
            ex, ey = rx * math.cos(th), ry * math.sin(th)
            x = hx + ex * math.cos(rot) - ey * math.sin(rot)
            y = hy + ex * math.sin(rot) + ey * math.cos(rot)
            pts.append(C(x, y))
        d.polygon(pts, fill=col)
    # stems
    for (hx, hy) in ((0.0, 0.0), (1.02 * u, -0.26 * u)):
        sx = hx + 0.255 * u
        d.polygon([C(sx - stem_w / 2, hy - 0.04 * u), C(sx - stem_w / 2, hy - 1.62 * u),
                   C(sx + stem_w / 2, hy - 1.62 * u), C(sx + stem_w / 2, hy - 0.04 * u)], fill=col)
    # beam (thick slanted bar connecting stem tops)
    y1 = 0.0 - 1.62 * u
    y2 = -0.26 * u - 1.62 * u
    xl = -0.02 * u
    xr = 1.02 * u + 0.255 * u + 0.10 * u
    bt = 0.16 * u
    d.polygon([C(0.0 + 0.20 * u, y1 - bt), C(xr, y2 - bt + 0.03 * u),
               C(xr, y2 + 0.02 * u), C(0.0 + 0.20 * u, y1 + 0.02 * u)], fill=col)
    b = im.rotate(angle, resample=Image.BICUBIC, expand=False)
    return b


def build(note_mode="ink"):
    paper = Image.new("RGB", (S, S), PAPER)
    canvas = container(paper)
    ink = INK + (255,)
    verm = VERM + (255,)

    layer = Image.new("RGBA", (W, W), (0, 0, 0, 0))
    d = ImageDraw.Draw(layer)
    sx, sy, sr = 566, 430, 196
    d.ellipse([(sx - sr) * SS, (sy - sr) * SS, (sx + sr) * SS, (sy + sr) * SS], fill=(238, 228, 208, 255))

    p0, c1, p2 = (128, 648), (512, 758), (886, 608)
    pts = bez(p0, c1, p2)

    def eave_y(x):
        return min(pts, key=lambda p: abs(p[0] - x))[1]

    d.line(sc(pts), fill=ink, width=28 * SS, joint="curve")
    for (ex, ey) in (pts[0], pts[-1]):
        r = 14
        d.ellipse([(ex - r) * SS, (ey - r) * SS, (ex + r) * SS, (ey + r) * SS], fill=ink)
    tip = cr_spline([(886, 608), (908, 582), (948, 550)], False, 14)
    d.line(sc(tip), fill=ink, width=20 * SS, joint="curve")
    d.ellipse([(948 - 10) * SS, (550 - 10) * SS, (948 + 10) * SS, (550 + 10) * SS], fill=ink)

    bx = 420
    bird_h = 466
    perch = eave_y(bx) - 4
    src = Image.open(SPARROW_SRC).convert("RGBA")
    sw, sh = src.size
    hpx = int(bird_h * SS)
    wpx = round(hpx * sw / sh)
    m = src.split()[3].resize((wpx, hpx), Image.LANCZOS)
    fx, fy = 0.685 * wpx, 0.758 * hpx
    x0 = int(round(bx * SS - fx))
    y0 = int(round(perch * SS - fy))
    tile = Image.new("RGBA", (wpx, hpx), verm)
    tile.putalpha(m)
    layer.alpha_composite(tile, dest=(x0, y0))
    ex = x0 + int(0.745 * wpx)
    ey = y0 + int(0.108 * hpx)
    er = int(0.019 * hpx)
    ImageDraw.Draw(layer).ellipse([ex - er, ey - er, ex + er, ey + er], fill=PAPER + (255,))

    # note pair placed to the right/top of beak
    beak_x = (x0 + wpx) / SS
    beak_y = (y0 + 0.115 * hpx) / SS
    note_col = INK if note_mode == "ink" else VERM
    u = 84
    note = make_note_pair(u, note_col, angle=-12)
    nw, nh = note.size
    # logical center placement
    ncx, ncy = beak_x + 110, beak_y - 62
    dest = (int(round(ncx * SS - nw / 2)), int(round(ncy * SS - nh / 2)))
    layer.alpha_composite(note, dest=dest)

    # optional small secondary single note (quarter/eighth) near beak
    if note_mode == "ink2":
        pass

    mask = Image.new("L", (W, W), 0)
    ImageDraw.Draw(mask).rounded_rectangle(
        [MARGIN * SS, MARGIN * SS, (S - MARGIN) * SS, (S - MARGIN) * SS],
        radius=RAD * SS, fill=255)
    layer.putalpha(Image.composite(layer.split()[3], Image.new("L", (W, W), 0), mask))
    return Image.alpha_composite(canvas, layer).resize((S, S), Image.LANCZOS)


for mode in ("ink", "verm"):
    out = build(mode)
    out.save(f"{OUT}/B_notes_{mode}.png")
    sm = out.resize((200, 200), Image.LANCZOS)
    for label, col in (("light", (236, 236, 240)), ("dark", (28, 28, 32))):
        bg = Image.new("RGB", (280, 280), col)
        bg.paste(sm, (40, 40), sm)
        bg.save(f"{OUT}/prev_{mode}_{label}.jpg", quality=72)
    print("saved", mode)

# sizes check for ink
im = Image.open(f"{OUT}/B_notes_ink.png").convert("RGBA")
sheet = Image.new("RGB", (4 * 220, 220), (242, 242, 246))
for i, sz in enumerate((32, 64, 128, 200)):
    s = im.resize((sz, sz), Image.LANCZOS)
    sheet.paste(s, (i * 220 + (220 - sz) // 2, (220 - sz) // 2), s)
sheet.save(f"{OUT}/sizes_ink.png")
print("done")
