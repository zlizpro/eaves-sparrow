#!/usr/bin/env python3
"""檐雀图标 v5 — T2「极光雀」精修：渐变环 + 极光丝带 + 星点 + 喙边声波 + 鸟身柔光"""
import math, random
from PIL import Image, ImageDraw, ImageFilter

S = 1024; SS = 2; W = S * SS
OUT = "/Users/zliz/.hermes/cache/scratch"
MARGIN = 84; RAD = 188

def sc(pts): return [(x * SS, y * SS) for x, y in pts]
def poly(d, pts, fill): d.polygon(sc(pts), fill=fill)
def ell(d, cx, cy, rx, ry, fill):
    d.ellipse([(cx - rx) * SS, (cy - ry) * SS, (cx + rx) * SS, (cy + ry) * SS], fill=fill)
def line(d, pts, fill, width): d.line(sc(pts), fill=fill, width=int(width * SS), joint="curve")

def cr_spline(pts, closed=True, n=20):
    out = []; N = len(pts)
    rng = range(N) if closed else range(N - 1)
    for i in rng:
        p0 = pts[(i - 1) % N] if closed else pts[max(i - 1, 0)]
        p1 = pts[i]
        p2 = pts[(i + 1) % N] if closed else pts[min(i + 1, N - 1)]
        p3 = pts[(i + 2) % N] if closed else pts[min(i + 2, N - 1)]
        for k in range(n):
            t = k / n; t2, t3 = t * t, t * t * t
            x = 0.5 * ((2 * p1[0]) + (-p0[0] + p2[0]) * t + (2 * p0[0] - 5 * p1[0] + 4 * p2[0] - p3[0]) * t2 + (-p0[0] + 3 * p1[0] - 3 * p2[0] + p3[0]) * t3)
            y = 0.5 * ((2 * p1[1]) + (-p0[1] + p2[1]) * t + (2 * p0[1] - 5 * p1[1] + 4 * p2[1] - p3[1]) * t2 + (-p0[1] + 3 * p1[1] - 3 * p2[1] + p3[1]) * t3)
            out.append((x, y))
    return out

def bezier(p0, p1, p2, p3, n=40):
    out = []
    for i in range(n + 1):
        t = i / n; mt = 1 - t
        out.append((mt**3 * p0[0] + 3 * mt**2 * t * p1[0] + 3 * mt * t**2 * p2[0] + t**3 * p3[0],
                    mt**3 * p0[1] + 3 * mt**2 * t * p1[1] + 3 * mt * t**2 * p2[1] + t**3 * p3[1]))
    return out

def vgrad(c_top, c_bot):
    img = Image.new("RGB", (1, S))
    for y in range(S):
        t = y / (S - 1)
        img.putpixel((0, y), tuple(int(a + (b - a) * t) for a, b in zip(c_top, c_bot)))
    return img.resize((S, S))

def container(bg, rim=(255, 255, 255, 42), shadow=True):
    canvas = Image.new("RGBA", (W, W), (0, 0, 0, 0))
    if shadow:
        sh = Image.new("RGBA", (W, W), (0, 0, 0, 0))
        ImageDraw.Draw(sh).rounded_rectangle([MARGIN * SS, (MARGIN + 14) * SS, (S - MARGIN) * SS, (S - MARGIN + 14) * SS],
                                             radius=RAD * SS, fill=(0, 0, 0, 85))
        canvas = Image.alpha_composite(canvas, sh.filter(ImageFilter.GaussianBlur(16 * SS)))
    bgimg = bg.convert("RGBA").resize((W, W), Image.LANCZOS) if isinstance(bg, Image.Image) else Image.new("RGBA", (W, W), bg)
    mask = Image.new("L", (W, W), 0)
    ImageDraw.Draw(mask).rounded_rectangle([MARGIN * SS, MARGIN * SS, (S - MARGIN) * SS, (S - MARGIN) * SS], radius=RAD * SS, fill=255)
    canvas.paste(bgimg, (0, 0), mask)
    rimlayer = Image.new("RGBA", (W, W), (0, 0, 0, 0))
    ImageDraw.Draw(rimlayer).rounded_rectangle([MARGIN * SS + 3, MARGIN * SS + 3, (S - MARGIN) * SS - 3, (S - MARGIN) * SS - 3],
                                                radius=(RAD - 3) * SS, outline=rim, width=3 * SS)
    canvas = Image.alpha_composite(canvas, rimlayer)
    return canvas

def finish(canvas, name):
    out = canvas.resize((S, S), Image.LANCZOS)
    out.save(f"{OUT}/{name}.png")
    sm = out.resize((220, 220), Image.LANCZOS)
    qc = Image.new("RGB", (220, 220), (255, 255, 255)); qc.paste(sm, (0, 0), sm)
    qc.save(f"{OUT}/small_{name}.jpg", quality=50)
    print("saved", name)

def sparrow(canvas, cx, cy, s, pal):
    layer = Image.new("RGBA", (W, W), (0, 0, 0, 0)); d = ImageDraw.Draw(layer)
    def P(x, y): return (cx + x * s, cy - y * s)
    sil = [(0.46, 0.26), (0.44, 0.44), (0.30, 0.57), (0.10, 0.54), (-0.10, 0.42), (-0.32, 0.22),
           (-0.70, 0.02), (-0.78, -0.10), (-0.66, -0.16), (-0.36, -0.06), (-0.14, -0.34),
           (0.04, -0.44), (0.24, -0.36), (0.40, -0.14), (0.48, 0.06), (0.50, 0.20)]
    body_pts = cr_spline([P(x, y) for x, y in sil], True, 22)
    poly(d, body_pts, pal["body"])
    bmask = Image.new("L", (W, W), 0); ImageDraw.Draw(bmask).polygon(sc(body_pts), fill=255)
    belly = Image.new("RGBA", (W, W), (0, 0, 0, 0)); bd = ImageDraw.Draw(belly)
    bx, by = P(0.10, -0.24)
    bd.ellipse([(bx - 0.42 * s) * SS, (by - 0.30 * s) * SS, (bx + 0.42 * s) * SS, (by + 0.30 * s) * SS], fill=pal["belly"])
    layer = Image.composite(Image.alpha_composite(layer, belly), layer, bmask); d = ImageDraw.Draw(layer)
    crown = Image.new("RGBA", (W, W), (0, 0, 0, 0)); cd = ImageDraw.Draw(crown)
    cpts = cr_spline([P(x, y) for x, y in [(0.60, 0.62), (0.40, 0.68), (0.10, 0.62), (-0.16, 0.50), (-0.20, 0.36),
                                            (-0.02, 0.40), (0.20, 0.46), (0.38, 0.46), (0.48, 0.40)]], True, 18)
    cd.polygon(sc(cpts), fill=pal["crown"])
    layer = Image.composite(Image.alpha_composite(layer, crown), layer, bmask); d = ImageDraw.Draw(layer)
    wpts = cr_spline([P(x, y) for x, y in [(0.06, 0.34), (-0.10, 0.34), (-0.34, 0.14), (-0.44, -0.02),
                                            (-0.34, -0.06), (-0.14, 0.08), (0.02, 0.22)]], True, 18)
    poly(d, wpts, pal["wing"])
    for k in (0.0, 0.35):
        d.line(sc([P(0.02 - k * 0.10, 0.22 - k * 0.14), P(-0.30 - k * 0.02, -0.01 - k * 0.02)]),
               fill=pal.get("wing_line", pal["crown"]), width=int(0.025 * s * SS))
    ex, ey = P(0.275, 0.285); ell(d, ex, ey, 0.095 * s, 0.080 * s, pal["cheek"])
    poly(d, [P(0.44, 0.30), P(0.66, 0.21), P(0.45, 0.10)], pal["beak"])
    ex2, ey2 = P(0.385, 0.41)
    ell(d, ex2, ey2, 0.052 * s, 0.052 * s, pal.get("eye_ring", pal["belly"]))
    ell(d, ex2, ey2, 0.036 * s, 0.036 * s, pal["eye"])
    ell(d, ex2 - 0.014 * s, ey2 - 0.014 * s, 0.013 * s, 0.013 * s, (255, 255, 255, 235))
    for lxp in (0.10, 0.30):
        top = P(lxp, -0.36); bot = P(lxp, -0.62)
        d.line(sc([top, bot]), fill=pal["feet"], width=int(0.028 * s * SS))
        d.line(sc([bot, P(lxp + 0.10, -0.65)]), fill=pal["feet"], width=int(0.028 * s * SS))
    canvas.alpha_composite(layer)
    return canvas

def conic_ring(canvas, cx, cy, r, width, color_a, color_b, alpha=210, segs=72):
    """环形渐变描边（两色沿圆周交替插值）"""
    layer = Image.new("RGBA", (W, W), (0, 0, 0, 0)); d = ImageDraw.Draw(layer)
    bbox = [(cx - r) * SS, (cy - r) * SS, (cx + r) * SS, (cy + r) * SS]
    for i in range(segs):
        t = i / segs
        # 两段：0..0.5 a→b, 0.5..1 b→a
        if t < 0.5:
            u = t / 0.5; c = tuple(int(color_a[j] + (color_b[j] - color_a[j]) * u) for j in range(3))
        else:
            u = (t - 0.5) / 0.5; c = tuple(int(color_b[j] + (color_a[j] - color_b[j]) * u) for j in range(3))
        d.arc(bbox, start=-90 + t * 360, end=-90 + (t + 1 / segs) * 360 + 0.5, fill=c + (alpha,), width=int(width * SS))
    canvas.alpha_composite(layer.filter(ImageFilter.GaussianBlur(10 * SS)))
    canvas.alpha_composite(layer)
    return canvas

# ════════════ T2 精修「极光雀」════════════
def cand_T2_final():
    canvas = container(vgrad((7, 11, 22), (18, 30, 64)))
    # ── 极光：三条丝带（青/紫/粉，高斯模糊）──
    au = Image.new("RGBA", (W, W), (0, 0, 0, 0)); ad = ImageDraw.Draw(au)
    ribbon1 = bezier((-40, 560), (260, 300), (620, 420), (1064, 140), 60)
    ad.line(sc(ribbon1), fill=(40, 200, 255, 120), width=int(150 * SS), joint="curve")
    ribbon2 = bezier((-40, 760), (320, 520), (640, 700), (1064, 420), 60)
    ad.line(sc(ribbon2), fill=(120, 80, 255, 110), width=int(180 * SS), joint="curve")
    ribbon3 = bezier((-40, 940), (260, 760), (640, 900), (1064, 640), 60)
    ad.line(sc(ribbon3), fill=(255, 90, 190, 60), width=int(140 * SS), joint="curve")
    canvas = Image.alpha_composite(canvas, au.filter(ImageFilter.GaussianBlur(110 * SS)))
    # 左上角补一团青光
    g2 = Image.new("RGBA", (W, W), (0, 0, 0, 0))
    ImageDraw.Draw(g2).ellipse([(140) * SS, (60) * SS, (640) * SS, (560) * SS], fill=(40, 200, 255, 46))
    canvas = Image.alpha_composite(canvas, g2.filter(ImageFilter.GaussianBlur(120 * SS)))
    # ── 星点（细碎，低透明）──
    rnd = random.Random(7)
    st = Image.new("RGBA", (W, W), (0, 0, 0, 0)); sd = ImageDraw.Draw(st)
    for _ in range(70):
        x = rnd.uniform(120, 904); y = rnd.uniform(120, 904)
        r = rnd.choice([1.2, 1.6, 2.0, 2.6])
        a = rnd.randint(30, 110)
        sd.ellipse([(x - r) * SS, (y - r) * SS, (x + r) * SS, (y + r) * SS], fill=(210, 236, 255, a))
    # 避开中心圆盘（星点不压雀）
    stm = Image.new("L", (W, W), 255); smd = ImageDraw.Draw(stm)
    smd.ellipse([(512 - 268) * SS, (512 - 268) * SS, (512 + 268) * SS, (512 + 268) * SS], fill=0)
    canvas.paste(st, (0, 0), Image.composite(st.split()[3], Image.new("L", (W, W), 0), stm))
    # ── 环：外层渐变环 + 内层细环 ──
    canvas = conic_ring(canvas, 512, 512, 252, 14, (70, 225, 255), (150, 110, 255), 215)
    inner = Image.new("RGBA", (W, W), (0, 0, 0, 0)); ind = ImageDraw.Draw(inner)
    ind.ellipse([(512 - 222) * SS, (512 - 222) * SS, (512 + 222) * SS, (512 + 222) * SS],
                outline=(130, 220, 255, 70), width=2 * SS)
    canvas = Image.alpha_composite(canvas, inner)
    # ── 主角：白雀（居中偏左，加柔光 + 底下软影）──
    pal = dict(body=(242, 248, 255, 255), crown=(200, 221, 246, 255), belly=(242, 248, 255, 255),
               cheek=(108, 142, 190, 255), wing=(180, 203, 235, 255), wing_line=(228, 240, 252, 255),
               beak=(255, 208, 96, 255), beak_line=(220, 170, 60, 255), eye=(22, 30, 48, 255),
               eye_ring=(242, 248, 255, 255), feet=(242, 248, 255, 255))
    s = 186
    # 柔光
    gl = Image.new("RGBA", (W, W), (0, 0, 0, 0))
    ImageDraw.Draw(gl).ellipse([(474 - 170) * SS, (500 - 160) * SS, (474 + 170) * SS, (500 + 160) * SS], fill=(150, 225, 255, 70))
    canvas = Image.alpha_composite(canvas, gl.filter(ImageFilter.GaussianBlur(40 * SS)))
    # 底部软影（雀脚下一圈暗影）
    sh = Image.new("RGBA", (W, W), (0, 0, 0, 0))
    ImageDraw.Draw(sh).ellipse([(474 - 130) * SS, (640 - 24) * SS, (474 + 130) * SS, (640 + 24) * SS], fill=(0, 0, 0, 110))
    canvas = Image.alpha_composite(canvas, sh.filter(ImageFilter.GaussianBlur(18 * SS)))
    canvas = sparrow(canvas, 474, 500, s, pal)
    # ── 声波弧：环外右侧（3 道同心弧，朝喙尖方向 -52°~-8°）──
    wav = Image.new("RGBA", (W, W), (0, 0, 0, 0)); wd = ImageDraw.Draw(wav)
    for i, r in enumerate((290, 328, 366)):
        wd.arc([(512 - r) * SS, (512 - r) * SS, (512 + r) * SS, (512 + r) * SS], -52, -8,
               fill=(120, 228, 255, 215 - i * 52), width=(11 - i * 2) * SS)
    canvas = Image.alpha_composite(canvas, wav.filter(ImageFilter.GaussianBlur(8 * SS)))
    canvas = Image.alpha_composite(canvas, wav)
    finish(canvas, "icon_T2_final")

cand_T2_final()
