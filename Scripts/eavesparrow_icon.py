#!/usr/bin/env python3
"""B 案：白色小音符散落（喙前 4 枚 ♪ ♫ ♩ ♪），可选墨描边/投影"""
import math, os
from PIL import Image, ImageDraw, ImageFilter

S, SS = 1024, 2
W = S * SS
MARGIN, RAD = 84, 188
OUT = "/tmp/iconcand5"
os.makedirs(OUT, exist_ok=True)
SPARROW_SRC = os.path.join(os.path.dirname(os.path.abspath(__file__)), "icon_assets", "sparrow_mask.png")

PAPER = (246, 241, 231)
INK = (30, 33, 44)
VERM = (224, 82, 44)
WHITE = (255, 253, 247)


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


def draw_note(d, kind, u, angle, color):
    """Draw note centered near origin, rotated by angle deg, at u base unit into layer d (supersampled coords offset later)."""
    def P(pts):
        return [(x * SS, y * SS) for x, y in rot_pts(pts, angle)]
    head_rx, head_ry = 0.36 * u, 0.255 * u
    stem_w = 0.125 * u
    stem_len = 1.78 * u
    if kind == 'quarter':
        d.polygon(P(ellipse_pts(0, 0, head_rx, head_ry, -22)), fill=color)
        sx = 0.27 * u
        d.polygon(P([(sx - stem_w / 2, 0.02 * u), (sx - stem_w / 2, -stem_len),
                     (sx + stem_w / 2, -stem_len), (sx + stem_w / 2, 0.02 * u)]), fill=color)
    elif kind == 'eighth':
        d.polygon(P(ellipse_pts(0, 0, head_rx, head_ry, -22)), fill=color)
        sx = 0.27 * u
        d.polygon(P([(sx - stem_w / 2, 0.02 * u), (sx - stem_w / 2, -stem_len),
                     (sx + stem_w / 2, -stem_len), (sx + stem_w / 2, 0.02 * u)]), fill=color)
        # flag: curved thick wedge from stem top sweeping right-down
        flag = [(sx, -stem_len), (sx + 0.42 * u, -stem_len + 0.34 * u), (sx + 0.74 * u, -stem_len + 0.72 * u),
                (sx + 0.88 * u, -stem_len + 1.12 * u), (sx + 0.80 * u, -stem_len + 0.76 * u),
                (sx + 0.52 * u, -stem_len + 0.56 * u), (sx + 0.06 * u, -stem_len + 0.30 * u),
                (sx, -stem_len + 0.20 * u)]
        d.polygon(P(cr_spline(flag, True, 14)), fill=color)
    elif kind == 'pair':
        heads = [(0.0, 0.0), (1.02 * u, -0.26 * u)]
        for (hx, hy) in heads:
            d.polygon(P([(hx + x, hy + y) for x, y in ellipse_pts(0, 0, head_rx, head_ry, -22)]), fill=color)
            sx = hx + 0.27 * u
            d.polygon(P([(sx - stem_w / 2, hy + 0.02 * u), (sx - stem_w / 2, hy - stem_len),
                         (sx + stem_w / 2, hy - stem_len), (sx + stem_w / 2, hy + 0.02 * u)]), fill=color)
        y1 = -stem_len
        y2 = -0.26 * u - stem_len
        xr = 1.02 * u + 0.27 * u + 0.12 * u
        bt = 0.19 * u
        d.polygon(P([(0.21 * u, y1 - bt), (xr, y2 - bt + 0.03 * u), (xr, y2 + 0.03 * u), (0.21 * u, y1 + 0.03 * u)]), fill=color)


def make_note_img(kind, u, angle, color, outline=None, outline_w=6):
    pad = 1.2 * u
    size = int((2.2 * u + 2 * pad) * SS)
    im = Image.new("RGBA", (size, size), (0, 0, 0, 0))
    d = ImageDraw.Draw(im)
    # offset to center via translate helper: draw at center offset
    class D:
        def __init__(self, d, cx, cy):
            self.d, self.cx, self.cy = d, cx, cy
        pass
    # shift transformation: wrap P by temporarily using offset canvas translation
    # simplest: draw onto temp then pad around using draw_note with translated coordinates
    # implement by wrapping ImageDraw methods? Instead draw using inline offset:
    cx = cy = size / 2.0
    col = color + (255,) if len(color) == 3 else color

    def P2(pts):
        return [(cx + x * SS, cy + y * SS) for x, y in rot_pts(pts, angle)]

    def draw_with(fill, grow=0.0, dx=0.0, dy=0.0):
        # draw note shapes with optional uniform scale grow (absolute px in logical u units) & offset
        def G(pts):
            return [(cx + dx * SS + x * SS, cy + dy * SS + y * SS) for x, y in rot_pts(pts, angle)]
        head_rx, head_ry = 0.36 * u + grow, 0.255 * u + grow
        stem_w = 0.125 * u + grow * 2
        stem_len = 1.78 * u
        if kind == 'quarter':
            d.polygon(G(ellipse_pts(0, 0, head_rx, head_ry, -22)), fill=fill)
            sx = 0.27 * u
            d.polygon(G([(sx - stem_w / 2, 0.02 * u), (sx - stem_w / 2, -stem_len),
                         (sx + stem_w / 2, -stem_len), (sx + stem_w / 2, 0.02 * u)]), fill=fill)
        elif kind == 'eighth':
            d.polygon(G(ellipse_pts(0, 0, head_rx, head_ry, -22)), fill=fill)
            sx = 0.27 * u
            d.polygon(G([(sx - stem_w / 2, 0.02 * u), (sx - stem_w / 2, -stem_len),
                         (sx + stem_w / 2, -stem_len), (sx + stem_w / 2, 0.02 * u)]), fill=fill)
            flag = [(sx, -stem_len), (sx + 0.42 * u, -stem_len + 0.34 * u), (sx + 0.74 * u, -stem_len + 0.72 * u),
                    (sx + 0.88 * u, -stem_len + 1.12 * u), (sx + 0.80 * u, -stem_len + 0.76 * u),
                    (sx + 0.52 * u, -stem_len + 0.56 * u), (sx + 0.06 * u, -stem_len + 0.30 * u),
                    (sx, -stem_len + 0.20 * u)]
            d.polygon(G(cr_spline(flag, True, 14)), fill=fill)
        elif kind == 'pair':
            heads = [(0.0, 0.0), (1.02 * u, -0.26 * u)]
            for (hx, hy) in heads:
                d.polygon(G([(hx + x, hy + y) for x, y in ellipse_pts(0, 0, head_rx, head_ry, -22)]), fill=fill)
                sx = hx + 0.27 * u
                d.polygon(G([(sx - stem_w / 2, hy + 0.02 * u), (sx - stem_w / 2, hy - stem_len),
                             (sx + stem_w / 2, hy - stem_len), (sx + stem_w / 2, hy + 0.02 * u)]), fill=fill)
            y1 = -stem_len
            y2 = -0.26 * u - stem_len
            xr = 1.02 * u + 0.27 * u + 0.12 * u
            bt = 0.19 * u
            d.polygon(G([(0.21 * u, y1 - bt), (xr, y2 - bt + 0.03 * u), (xr, y2 + 0.03 * u), (0.21 * u, y1 + 0.03 * u)]), fill=fill)

    if outline is not None:
        draw_with(outline + (255,), grow=outline_w)
    draw_with(col)
    return im


def build(mode="outline"):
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

    beak_x = (x0 + wpx) / SS
    beak_y = (y0 + 0.115 * hpx) / SS

    # scattered small white notes: (kind, u, angle, dx, dy)
    notes = [
        ('eighth', 40, -12, 70, -54),
        ('pair', 46, -6, 142, -112),
        ('quarter', 32, 14, 198, -30),
        ('eighth', 34, 18, 232, -146),
    ]
    for kind, u, ang, dx, dy in notes:
        if mode == 'outline':
            nim = make_note_img(kind, u, ang, WHITE, outline=INK, outline_w=4)
        elif mode == 'shadow':
            nim = make_note_img(kind, u, ang, WHITE, outline=None)
        else:
            nim = make_note_img(kind, u, ang, WHITE, outline=None)
        nw, nh = nim.size
        cx, cy = beak_x + dx, beak_y + dy
        dest = (int(round(cx * SS - nw / 2)), int(round(cy * SS - nh / 2)))
        if mode == 'shadow':
            # soft warm shadow under white note
            a = nim.split()[3]
            sh = Image.new("RGBA", nim.size, (80, 60, 40, 0))
            sh.putalpha(a.point(lambda v: int(v * 0.55)))
            sh = sh.filter(ImageFilter.GaussianBlur(7 * SS))
            layer.alpha_composite(sh, dest=(dest[0] + int(3 * SS), dest[1] + int(5 * SS)))
        layer.alpha_composite(nim, dest=dest)

    mask = Image.new("L", (W, W), 0)
    ImageDraw.Draw(mask).rounded_rectangle(
        [MARGIN * SS, MARGIN * SS, (S - MARGIN) * SS, (S - MARGIN) * SS],
        radius=RAD * SS, fill=255)
    layer.putalpha(Image.composite(layer.split()[3], Image.new("L", (W, W), 0), mask))
    return Image.alpha_composite(canvas, layer).resize((S, S), Image.LANCZOS)


for mode in ("outline", "shadow"):
    out = build(mode)
    out.save(f"{OUT}/B_{mode}.png")
    sm = out.resize((200, 200), Image.LANCZOS)
    for label, col in (("light", (236, 236, 240)), ("dark", (28, 28, 32))):
        bg = Image.new("RGB", (280, 280), col)
        bg.paste(sm, (40, 40), sm)
        bg.save(f"{OUT}/prev_{mode}_{label}.jpg", quality=72)
    print("saved", mode)

sheet = Image.new("RGB", (4 * 220, 220), (242, 242, 246))
im = Image.open(f"{OUT}/B_outline.png").convert("RGBA")
for i, sz in enumerate((32, 64, 128, 200)):
    s = im.resize((sz, sz), Image.LANCZOS)
    sheet.paste(s, (i * 220 + (220 - sz) // 2, (220 - sz) // 2), s)
sheet.save(f"{OUT}/sizes.png")
print("done")
