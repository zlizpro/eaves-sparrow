#!/usr/bin/env python3
"""B 案优化：宣纸朱雀 + 音波（从喙尖发出的三道声波弧）"""
from PIL import Image, ImageDraw, ImageFilter
import math, os

S, SS = 1024, 2
W = S * SS
MARGIN, RAD = 84, 188
OUT = "/tmp/iconcand3"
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


def arc_with_caps(d, cx, cy, r, a0, a1, color, width):
    """PIL arc (degrees, y-down) + round end caps, drawn supersampled coords."""
    bbox = [(cx - r) * SS, (cy - r) * SS, (cx + r) * SS, (cy + r) * SS]
    d.arc(bbox, a0, a1, fill=color, width=int(width * SS))
    cr = width * SS / 2.0
    for ang in (a0, a1):
        th = math.radians(ang)
        ex, ey = (cx + r * math.cos(th)) * SS, (cy + r * math.sin(th)) * SS
        d.ellipse([ex - cr, ey - cr, ex + cr, ey + cr], fill=color)


def build_B(with_waves=True):
    paper = Image.new("RGB", (S, S), PAPER)
    canvas = container(paper)
    ink = INK + (255,)
    verm = VERM + (255,)

    # --- background sun disc ---
    layer = Image.new("RGBA", (W, W), (0, 0, 0, 0))
    d = ImageDraw.Draw(layer)
    sx, sy, sr = 566, 430, 196
    d.ellipse([(sx - sr) * SS, (sy - sr) * SS, (sx + sr) * SS, (sy + sr) * SS], fill=(238, 228, 208, 255))

    # --- ink eave curve ---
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

    # --- sparrow (real silhouette mask) ---
    bx = 436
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
    # eye dot (paper colour)
    ex = x0 + int(0.745 * wpx)
    ey = y0 + int(0.108 * hpx)
    er = int(0.019 * hpx)
    ImageDraw.Draw(layer).ellipse([ex - er, ey - er, ex + er, ey + er], fill=PAPER + (255,))

    # --- sound waves from beak tip ---
    if with_waves:
        wd = ImageDraw.Draw(layer)
        beak_x = (x0 + wpx) / SS
        beak_y = (y0 + 0.115 * hpx) / SS
        # 3 arcs opening right, centered slightly behind beak tip
        cx = beak_x - 2
        cy = beak_y + 2
        for i, (r, w, alpha, ang) in enumerate([
            (64, 20, 255, 44),
            (104, 17, 245, 42),
            (144, 15, 225, 40),
        ]):
            wd.arc([(cx - r) * SS, (cy - r) * SS, (cx + r) * SS, (cy + r) * SS],
                   -ang, ang, fill=VERM + (alpha,), width=int(w * SS))
            cr = w * SS / 2.0
            for a in (-ang, ang):
                th = math.radians(a)
                px, py = (cx + r * math.cos(th)) * SS, (cy + r * math.sin(th)) * SS
                wd.ellipse([px - cr, py - cr, px + cr, py + cr], fill=VERM + (alpha,))

    # clip to squircle
    mask = Image.new("L", (W, W), 0)
    ImageDraw.Draw(mask).rounded_rectangle(
        [MARGIN * SS, MARGIN * SS, (S - MARGIN) * SS, (S - MARGIN) * SS],
        radius=RAD * SS, fill=255)
    layer.putalpha(Image.composite(layer.split()[3], Image.new("L", (W, W), 0), mask))
    out = Image.alpha_composite(canvas, layer).resize((S, S), Image.LANCZOS)
    return out


for flag, name in ((True, "B_waves"), (False, "B_nowaves")):
    out = build_B(flag)
    out.save(f"{OUT}/{name}.png")
    sm = out.resize((200, 200), Image.LANCZOS)
    for label, col in (("light", (236, 236, 240)), ("dark", (28, 28, 32))):
        bg = Image.new("RGB", (280, 280), col)
        bg.paste(sm, (40, 40), sm)
        bg.save(f"{OUT}/prev_{name}_{label}.jpg", quality=72)
    print("saved", name)

# small sizes check
sheet = Image.new("RGB", (4 * 220, 220), (242, 242, 246))
im = Image.open(f"{OUT}/B_waves.png").convert("RGBA")
for i, sz in enumerate((32, 64, 128, 200)):
    s = im.resize((sz, sz), Image.LANCZOS)
    sheet.paste(s, (i * 220 + 10, (220 - sz) // 2), s)
sheet.save(f"{OUT}/sizes.png")
print("done")
