#!/usr/bin/env python3
"""C 案「深蓝白雀」加明显内发光（3 档对比）"""
import os
from PIL import Image, ImageDraw, ImageFilter

S, SS = 1024, 2
W = S * SS
MARGIN, RAD = 84, 188
OUT = "/tmp/iconcand7"
os.makedirs(OUT, exist_ok=True)
SPARROW_SRC = os.path.join(os.path.dirname(os.path.abspath(__file__)), "icon_assets", "sparrow_mask.png")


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


def vgrad(stops):
    img = Image.new("RGB", (1, S))
    for y in range(S):
        t = y / (S - 1)
        for i in range(len(stops) - 1):
            a, ca = stops[i]
            b, cb = stops[i + 1]
            if a <= t <= b:
                u = (t - a) / max(1e-6, b - a)
                img.putpixel((0, y), tuple(int(ca[j] + (cb[j] - ca[j]) * u) for j in range(3)))
                break
    return img.resize((S, S))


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


def build_content(draw_fn):
    layer = Image.new("RGBA", (W, W), (0, 0, 0, 0))
    draw_fn(layer)
    mask = Image.new("L", (W, W), 0)
    ImageDraw.Draw(mask).rounded_rectangle(
        [MARGIN * SS, MARGIN * SS, (S - MARGIN) * SS, (S - MARGIN) * SS],
        radius=RAD * SS, fill=255)
    layer.putalpha(Image.composite(layer.split()[3], Image.new("L", (W, W), 0), mask))
    return layer


def sparrow_mask(height_logical):
    src = Image.open(SPARROW_SRC).convert("RGBA")
    sw, sh = src.size
    hpx = int(height_logical * SS)
    wpx = round(hpx * sw / sh)
    return src.split()[3].resize((wpx, hpx), Image.LANCZOS)


def place_sparrow(layer, feet_xy, height, color, eye=None, beak_color=None):
    m = sparrow_mask(height)
    mw, mh = m.size
    fx, fy = 0.685 * mw, 0.758 * mh
    x0 = int(round(feet_xy[0] * SS - fx))
    y0 = int(round(feet_xy[1] * SS - fy))
    tile = Image.new("RGBA", (mw, mh), color)
    tile.putalpha(m)
    layer.alpha_composite(tile, dest=(x0, y0))
    if beak_color is not None:
        cut = Image.new("L", (mw, mh), 0)
        cd = ImageDraw.Draw(cut)
        cd.polygon([(0.905 * mw, 0.045 * mh), (1.0 * mw, 0.10 * mh), (1.0 * mw, 0.155 * mh), (0.90 * mw, 0.13 * mh)], fill=255)
        from PIL import ImageChops
        bmask = ImageChops.multiply(m, cut)
        btile = Image.new("RGBA", (mw, mh), beak_color)
        btile.putalpha(bmask)
        layer.alpha_composite(btile, dest=(x0, y0))
    if eye is not None:
        ex = x0 + int(0.745 * mw)
        ey = y0 + int(0.108 * mh)
        er = int(0.019 * mh)
        ImageDraw.Draw(layer).ellipse([ex - er, ey - er, ex + er, ey + er], fill=eye)


def bez(p0, c1, p2, n=60):
    pts = []
    for i in range(n + 1):
        t = i / n
        x = (1 - t) ** 2 * p0[0] + 2 * (1 - t) * t * c1[0] + t ** 2 * p2[0]
        y = (1 - t) ** 2 * p0[1] + 2 * (1 - t) * t * c1[1] + t ** 2 * p2[1]
        pts.append((x, y))
    return pts


def build_C(glow_level=1.0):
    bg = vgrad([(0.0, (28, 46, 84)), (0.55, (16, 27, 52)), (1.0, (8, 13, 26))])
    canvas = container(bg)
    ivory = (244, 240, 230, 255)
    amber = (246, 178, 84, 255)

    def draw(layer):
        # inner glow: layered soft radial light behind the bird
        g = glow_level
        halo = Image.new("RGBA", (W, W), (0, 0, 0, 0))
        hd = ImageDraw.Draw(halo)
        # outer broad blue glow
        hd.ellipse([(512 - 320) * SS, (420 - 320) * SS, (512 + 320) * SS, (420 + 320) * SS],
                   fill=(64, 108, 188, int(min(255, 150 * g))))
        halo = halo.filter(ImageFilter.GaussianBlur(78 * SS))
        layer.alpha_composite(halo)
        # brighter core glow
        core = Image.new("RGBA", (W, W), (0, 0, 0, 0))
        ImageDraw.Draw(core).ellipse([(520 - 190) * SS, (400 - 190) * SS, (520 + 190) * SS, (400 + 190) * SS],
                                     fill=(118, 168, 240, int(min(255, 112 * g))))
        layer.alpha_composite(core.filter(ImageFilter.GaussianBlur(62 * SS)))

        d = ImageDraw.Draw(layer)
        pts = bez((150, 665), (512, 750), (874, 625))

        def eave_y(x):
            return min(pts, key=lambda p: abs(p[0] - x))[1]
        d.line(sc(pts), fill=ivory, width=22 * SS, joint="curve")
        for (ex, ey) in (pts[0], pts[-1]):
            r = 11
            d.ellipse([(ex - r) * SS, (ey - r) * SS, (ex + r) * SS, (ey + r) * SS], fill=ivory)
        tip = cr_spline([(874, 625), (896, 603), (920, 573)], False, 14)
        d.line(sc(tip), fill=ivory, width=20 * SS, joint="curve")
        d.ellipse([(920 - 10) * SS, (573 - 10) * SS, (920 + 10) * SS, (573 + 10) * SS], fill=ivory)
        bx = 480
        perch = eave_y(bx) - 3
        place_sparrow(layer, (bx, perch), 500, ivory, eye=(16, 27, 52, 255), beak_color=amber)

    canvas = Image.alpha_composite(canvas, build_content(draw))
    return canvas.resize((S, S), Image.LANCZOS)


out = build_C(1.5)
out.save(f"{OUT}/C_final.png")
print("saved C_final")
