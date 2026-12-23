#!/usr/bin/env python3
"""B 案 v8：宣纸 + 墨色圆月 + 朱红麻雀（张嘴）+ 白色小音符沿音波弧线扩散（无描边）"""
import math, os
from PIL import Image, ImageDraw, ImageFilter

S, SS = 1024, 2
W = S * SS
MARGIN, RAD = 84, 188
OUT = "/tmp/iconcand6"
os.makedirs(OUT, exist_ok=True)
SPARROW_SRC = os.path.join(os.path.dirname(os.path.abspath(__file__)), "icon_assets", "sparrow_mask.png")

PAPER = (246, 241, 231)
INK = (28, 31, 42)
VERM = (226, 84, 46)
WHITE = (255, 252, 243)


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


def rot_pts(pts, angle):
    a = math.radians(angle)
    ca, sa = math.cos(a), math.sin(a)
    return [(x * ca - y * sa, x * sa + y * ca) for x, y in pts]


def ellipse_pts(cx, cy, rx, ry, rot, n=40):
    out = []
    r = math.radians(rot)
    cr, sr = math.cos(r), math.sin(r)
    for k in range(n):
        th = 2 * math.pi * k / n
        ex, ey = rx * math.cos(th), ry * math.sin(th)
        out.append((cx + ex * cr - ey * sr, cy + ex * sr + ey * cr))
    return out


def make_note_img(kind, u, angle, color):
    pad = 0.9 * u
    size = int((2.3 * u + 2 * pad) * SS)
    im = Image.new("RGBA", (size, size), (0, 0, 0, 0))
    d = ImageDraw.Draw(im)
    cx = cy = size / 2.0
    col = color + (255,) if len(color) == 3 else color

    def G(pts):
        return [(cx + x * SS, cy + y * SS) for x, y in rot_pts(pts, angle)]

    head_rx, head_ry = 0.38 * u, 0.27 * u
    stem_w = 0.14 * u
    stem_len = 1.82 * u
    if kind == 'quarter':
        d.polygon(G(ellipse_pts(0, 0, head_rx, head_ry, -22)), fill=col)
        sx = 0.28 * u
        d.polygon(G([(sx - stem_w / 2, 0.02 * u), (sx - stem_w / 2, -stem_len),
                     (sx + stem_w / 2, -stem_len), (sx + stem_w / 2, 0.02 * u)]), fill=col)
    elif kind == 'eighth':
        d.polygon(G(ellipse_pts(0, 0, head_rx, head_ry, -22)), fill=col)
        sx = 0.28 * u
        d.polygon(G([(sx - stem_w / 2, 0.02 * u), (sx - stem_w / 2, -stem_len),
                     (sx + stem_w / 2, -stem_len), (sx + stem_w / 2, 0.02 * u)]), fill=col)
        flag = [(sx, -stem_len), (sx + 0.44 * u, -stem_len + 0.32 * u), (sx + 0.72 * u, -stem_len + 0.68 * u),
                (sx + 0.84 * u, -stem_len + 1.02 * u), (sx + 0.74 * u, -stem_len + 0.78 * u),
                (sx + 0.50 * u, -stem_len + 0.58 * u), (sx + 0.08 * u, -stem_len + 0.30 * u),
                (sx, -stem_len + 0.20 * u)]
        d.polygon(G(cr_spline(flag, True, 14)), fill=col)
    elif kind == 'pair':
        for (hx, hy) in ((0.0, 0.0), (1.02 * u, -0.26 * u)):
            d.polygon(G([(hx + x, hy + y) for x, y in ellipse_pts(0, 0, head_rx, head_ry, -22)]), fill=col)
            sx = hx + 0.28 * u
            d.polygon(G([(sx - stem_w / 2, hy + 0.02 * u), (sx - stem_w / 2, hy - stem_len),
                         (sx + stem_w / 2, hy - stem_len), (sx + stem_w / 2, hy + 0.02 * u)]), fill=col)
        y1 = -stem_len
        y2 = -0.26 * u - stem_len
        xr = 1.02 * u + 0.28 * u + 0.12 * u
        bt = 0.20 * u
        d.polygon(G([(0.22 * u, y1 - bt), (xr, y2 - bt + 0.03 * u), (xr, y2 + 0.03 * u), (0.22 * u, y1 + 0.03 * u)]), fill=col)
    return im


def build(open_beak=True):
    paper = Image.new("RGB", (S, S), PAPER)
    canvas = container(paper)
    ink = INK + (255,)
    verm = VERM + (255,)
    white = WHITE + (255,)

    layer = Image.new("RGBA", (W, W), (0, 0, 0, 0))
    d = ImageDraw.Draw(layer)

    # ink moon disc (crisp, high contrast for white notes and red bird)
    mcx, mcy, mr = 592, 420, 238
    d.ellipse([(mcx - mr) * SS, (mcy - mr) * SS, (mcx + mr) * SS, (mcy + mr) * SS], fill=ink)

    # eave curve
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

    # sparrow silhouette
    bx = 408
    bird_h = 470
    perch = eave_y(bx) - 4
    src = Image.open(SPARROW_SRC).convert("RGBA")
    sw, sh = src.size
    hpx = int(bird_h * SS)
    wpx = round(hpx * sw / sh)
    m = src.split()[3].resize((wpx, hpx), Image.LANCZOS)

    if open_beak:
        md = ImageDraw.Draw(m)
        # remove the original closed beak tip
        md.polygon([(0.885 * wpx, 0.130 * hpx), (1.07 * wpx, 0.045 * hpx), (1.07 * wpx, 0.245 * hpx)], fill=0)

    fx, fy = 0.685 * wpx, 0.758 * hpx
    x0 = int(round(bx * SS - fx))
    y0 = int(round(perch * SS - fy))
    tile = Image.new("RGBA", (wpx, hpx), verm)
    tile.putalpha(m)
    layer.alpha_composite(tile, dest=(x0, y0))

    # eye dot
    ex = x0 + int(0.745 * wpx)
    ey = y0 + int(0.108 * hpx)
    er = int(0.020 * hpx)
    ImageDraw.Draw(layer).ellipse([ex - er, ey - er, ex + er, ey + er], fill=PAPER + (255,))

    if open_beak:
        # draw open mandibles (upper pointing slightly up, lower down) in vermilion
        def G(xf, yf):
            return (x0 + xf * wpx, y0 + yf * hpx)
        upper = cr_spline([G(0.868, 0.082), G(0.905, 0.065), G(1.028, 0.070), G(1.042, 0.081),
                           G(0.945, 0.116), G(0.898, 0.132), G(0.870, 0.120)], True, 14)
        lower = cr_spline([G(0.872, 0.140), G(0.900, 0.132), G(0.970, 0.142), G(1.026, 0.188),
                           G(1.034, 0.205), G(0.955, 0.192), G(0.888, 0.176), G(0.866, 0.160)], True, 14)
        d.polygon(upper, fill=verm)
        d.polygon(lower, fill=verm)

    # mouth / wave origin
    mouth_x = (x0 + 0.935 * wpx) / SS
    mouth_y = (y0 + 0.133 * hpx) / SS

    # small white notes along 3 concentric wavefronts radiating right from the open beak
    # (kind, u, radial_angle_deg, ring_radius, tilt)
    rings = [
        (76, [('eighth', 19, -30, -10.0), ('quarter', 17, 0, 0.0), ('eighth', 19, 30, 10.0)]),
        (130, [('quarter', 21, -36, -12.0), ('pair', 20, 0, 0.0), ('eighth', 21, 36, 12.0)]),
        (184, [('eighth', 22, -42, -14.0), ('quarter', 21, 0, 0.0), ('eighth', 22, 42, 14.0)]),
    ]
    for rr, items in rings:
        for kind, u, ang_deg, tilt in items:
            a = math.radians(ang_deg)
            nx = mouth_x + rr * math.cos(a)
            ny = mouth_y + rr * math.sin(a)
            # ensure note stays within the ink disc
            dist = math.hypot(nx - mcx, ny - mcy)
            note = make_note_img(kind, u, tilt, WHITE)
            nw, nh = note.size
            # white notes have no outline; ensure their extent fits disc (shrink radius if needed)
            max_ext = nw / SS * 0.62
            if dist + max_ext > mr - 6:
                # pull back toward mouth slightly
                shrink = (mr - 6 - max_ext - 8) / max(dist, 1)
                nx = mcx + (nx - mcx) * shrink
                ny = mcy + (ny - mcy) * shrink
            dest = (int(round(nx * SS - nw / 2)), int(round(ny * SS - nh / 2)))
            layer.alpha_composite(note, dest=dest)

    mask = Image.new("L", (W, W), 0)
    ImageDraw.Draw(mask).rounded_rectangle(
        [MARGIN * SS, MARGIN * SS, (S - MARGIN) * SS, (S - MARGIN) * SS],
        radius=RAD * SS, fill=255)
    layer.putalpha(Image.composite(layer.split()[3], Image.new("L", (W, W), 0), mask))
    return Image.alpha_composite(canvas, layer).resize((S, S), Image.LANCZOS)


for flag, name in ((True, "B_moon_v8"), (False, "B_moon_v8_nobeak")):
    out = build(flag)
    out.save(f"{OUT}/{name}.png")
    sm = out.resize((200, 200), Image.LANCZOS)
    for label, col in (("light", (236, 236, 240)), ("dark", (28, 28, 32))):
        bg = Image.new("RGB", (280, 280), col)
        bg.paste(sm, (40, 40), sm)
        bg.save(f"{OUT}/prev_{name}_{label}.jpg", quality=75)
    print("saved", name)

sheet = Image.new("RGB", (4 * 220, 220), (242, 242, 246))
im = Image.open(f"{OUT}/B_moon_v8.png").convert("RGBA")
for i, sz in enumerate((32, 64, 128, 200)):
    s = im.resize((sz, sz), Image.LANCZOS)
    sheet.paste(s, (i * 220 + (220 - sz) // 2, (220 - sz) // 2), s)
sheet.save(f"{OUT}/sizes.png")
print("done")
