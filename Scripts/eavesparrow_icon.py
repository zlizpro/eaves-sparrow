#!/usr/bin/env python3
"""檐雀图标 v7 候选（3 案）— 用真实麻雀剪影 (PhyloPic Passer domesticus, CC0 by Andy Wilson)
A 落日飞檐 / B 宣纸朱雀 / C 深蓝白雀
"""
import os
from PIL import Image, ImageDraw, ImageFilter

S, SS = 1024, 2
W = S * SS
MARGIN, RAD = 84, 188
OUT = "/tmp/iconcand2"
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


_MASK_CACHE = {}


def sparrow_mask(height_logical):
    key = height_logical
    if key in _MASK_CACHE:
        return _MASK_CACHE[key]
    src = Image.open(SPARROW_SRC).convert("RGBA")
    sw, sh = src.size
    hpx = int(height_logical * SS)
    wpx = round(hpx * sw / sh)
    m = src.split()[3].resize((wpx, hpx), Image.LANCZOS)
    _MASK_CACHE[key] = m
    return m


def place_sparrow(layer, feet_xy, height, color, eye=None, beak_color=None):
    """Place sparrow so its feet rest at feet_xy (logical coords)."""
    m = sparrow_mask(height)
    mw, mh = m.size
    # feet in source crop: x ≈ 0.685*W, y ≈ 0.758*H
    fx, fy = 0.685 * mw, 0.758 * mh
    x0 = int(round(feet_xy[0] * SS - fx))
    y0 = int(round(feet_xy[1] * SS - fy))
    # fill layer
    tile = Image.new("RGBA", (mw, mh), color)
    tile.putalpha(m)
    layer.alpha_composite(tile, dest=(x0, y0))
    if beak_color is not None:
        # color beak tip: silhouette ∩ right-side wedge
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


def finish(canvas, name):
    out = canvas.resize((S, S), Image.LANCZOS)
    out.save(f"{OUT}/{name}.png")
    sm = out.resize((200, 200), Image.LANCZOS)
    for label, col in (("light", (236, 236, 240)), ("dark", (28, 28, 32))):
        bg = Image.new("RGB", (280, 280), col)
        bg.paste(sm, (40, 40), sm)
        bg.save(f"{OUT}/prev_{name}_{label}.jpg", quality=72)
    qc = Image.new("RGB", (220, 220), (255, 255, 255))
    q = out.resize((200, 200), Image.LANCZOS)
    qc.paste(q, (10, 10), q)
    qc.save(f"{OUT}/qc_{name}.jpg", quality=58)
    print("saved", name)


# ══════════════ A 落日飞檐 ══════════════
def cand_A():
    sky = vgrad([(0.0, (247, 168, 96)), (0.40, (238, 122, 92)), (0.66, (156, 72, 108)), (1.0, (62, 36, 74))])
    canvas = container(sky)
    ink = (26, 18, 34, 255)

    def draw(layer):
        d = ImageDraw.Draw(layer)
        sx, sy, sr = 596, 402, 186
        d.ellipse([(sx - sr) * SS, (sy - sr) * SS, (sx + sr) * SS, (sy + sr) * SS], fill=(255, 231, 176, 255))
        pts = bez((86, 610), (512, 742), (938, 566))

        def eave_y(x):
            return min(pts, key=lambda p: abs(p[0] - x))[1]
        roof = pts + [(980, 980), (44, 980)]
        d.polygon(sc(roof), fill=ink)
        d.line(sc(pts), fill=ink, width=30 * SS, joint="curve")
        for (ex, ey) in (pts[0], pts[-1]):
            r = 15
            d.ellipse([(ex - r) * SS, (ey - r) * SS, (ex + r) * SS, (ey + r) * SS], fill=ink)
        tip = cr_spline([(938, 566), (960, 540), (996, 508)], False, 14)
        d.line(sc(tip), fill=ink, width=22 * SS, joint="curve")
        d.ellipse([(996 - 11) * SS, (508 - 11) * SS, (996 + 11) * SS, (508 + 11) * SS], fill=ink)
        bx = 408
        perch = eave_y(bx) - 4
        place_sparrow(layer, (bx, perch), 470, ink)

    canvas = Image.alpha_composite(canvas, build_content(draw))
    finish(canvas, "A_sunset_eave")


# ══════════════ B 宣纸朱雀 ══════════════
def cand_B():
    paper = Image.new("RGB", (S, S), (246, 241, 231))
    canvas = container(paper)
    ink = (30, 33, 44, 255)
    vermilion = (226, 84, 46, 255)

    def draw(layer):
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
        bx = 470
        perch = eave_y(bx) - 4
        place_sparrow(layer, (bx, perch), 470, vermilion, eye=(246, 241, 231, 255))

    canvas = Image.alpha_composite(canvas, build_content(draw))
    finish(canvas, "B_paper_ink")


# ══════════════ C 深蓝白雀 ══════════════
def cand_C():
    bg = vgrad([(0.0, (28, 46, 84)), (0.55, (16, 27, 52)), (1.0, (8, 13, 26))])
    canvas = container(bg)
    ivory = (244, 240, 230, 255)
    amber = (246, 178, 84, 255)

    def draw(layer):
        halo = Image.new("RGBA", (W, W), (0, 0, 0, 0))
        ImageDraw.Draw(halo).ellipse([(512 - 290) * SS, (440 - 290) * SS, (512 + 290) * SS, (440 + 290) * SS],
                                     fill=(62, 92, 148, 120))
        layer.alpha_composite(halo.filter(ImageFilter.GaussianBlur(60 * SS)))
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
    finish(canvas, "C_midnight_sparrow")


cand_C()

print("done (C_midnight_sparrow)")
