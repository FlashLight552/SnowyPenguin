"""Renders an approximate visual mockup of SnowyPenguin as docs/snowypenguin-preview.png.

This is an illustration only (not a screenshot of the running app). It is generated with Pillow
so it can be regenerated on any platform without a Mac.
"""
from __future__ import annotations

import math
import random
from pathlib import Path

from PIL import Image, ImageChops, ImageDraw, ImageFilter, ImageFont

S = 2
W, H = 1600, 1000
OUT = Path(__file__).with_name("snowypenguin-preview.png")
random.seed(20261215)

FONT_DIR = Path(r"C:\Windows\Fonts")
REGULAR = FONT_DIR / "segoeui.ttf"
BOLD = FONT_DIR / "segoeuib.ttf"
if not BOLD.exists():
    BOLD = REGULAR


def sc(v: float) -> int:
    return int(round(v * S))


def font(size: float, bold: bool = False) -> ImageFont.FreeTypeFont:
    return ImageFont.truetype(str(BOLD if bold else REGULAR), sc(size))


def smooth(t):
    t = min(max(t, 0.0), 1.0)
    return t * t * (3 - 2 * t)


def rgba(c, a=None):
    if len(c) == 3:
        return (*c, 255 if a is None else a)
    if a is None:
        return c
    return (*c[:3], a)


def rounded(draw, box, radius, fill=None, outline=None, width=1):
    x1, y1, x2, y2 = box
    draw.rounded_rectangle([sc(x1), sc(y1), sc(x2), sc(y2)], radius=sc(radius), fill=rgba(fill) if fill else None,
                           outline=rgba(outline) if outline else None, width=sc(width) if outline else 1)


def ellipse(draw, box, fill=None, outline=None, width=1):
    x1, y1, x2, y2 = box
    draw.ellipse([sc(x1), sc(y1), sc(x2), sc(y2)], fill=rgba(fill) if fill else None,
                 outline=rgba(outline) if outline else None, width=sc(width) if outline else 1)


def line(draw, pts, fill, width=1):
    draw.line([(sc(x), sc(y)) for x, y in pts], fill=rgba(fill), width=max(1, sc(width)), joint="curve")


def polygon(draw, pts, fill, outline=None, width=1):
    p = [(sc(x), sc(y)) for x, y in pts]
    draw.polygon(p, fill=rgba(fill) if fill else None)
    if outline:
        draw.line(p + [p[0]], fill=rgba(outline), width=max(1, sc(width)), joint="curve")


def text(draw, x, y, s, size=13, color=(255, 255, 255), bold=False, anchor="la", alpha=255):
    draw.text((sc(x), sc(y)), s, font=font(size, bold), fill=rgba(color, alpha), anchor=anchor)


def blur_layer(size, drawer, blur=10):
    layer = Image.new("RGBA", size, (0, 0, 0, 0))
    d = ImageDraw.Draw(layer, "RGBA")
    drawer(d)
    if blur:
        layer = layer.filter(ImageFilter.GaussianBlur(sc(blur)))
    return layer


def snowflake(draw, cx, cy, r, color=(255, 255, 255), width=2.0, alpha=255):
    col = rgba(color, alpha)
    w = max(1, sc(width))
    for k in range(6):
        a = math.radians(k * 60 + 30)
        dx, dy = math.cos(a), math.sin(a)
        draw.line([(sc(cx), sc(cy)), (sc(cx + dx * r), sc(cy + dy * r))], fill=col, width=w)
        for frac, blen in ((0.58, 0.28), (0.82, 0.18)):
            bx, by = cx + dx * r * frac, cy + dy * r * frac
            for sign in (-1, 1):
                ba = a + sign * math.radians(55)
                draw.line([(sc(bx), sc(by)), (sc(bx + math.cos(ba) * r * blen), sc(by + math.sin(ba) * r * blen))],
                          fill=col, width=max(1, sc(width * 0.75)))
    ellipse(draw, (cx - 2.4, cy - 2.4, cx + 2.4, cy + 2.4), fill=col)


def heart(draw, cx, cy, size, color=(255, 120, 150)):
    pts = []
    for i in range(80):
        t = 2 * math.pi * i / 80
        x = 16 * math.sin(t) ** 3
        y = 13 * math.cos(t) - 5 * math.cos(2 * t) - 2 * math.cos(3 * t) - math.cos(4 * t)
        pts.append((cx + x * size / 32, cy - y * size / 32))
    polygon(draw, pts, color)


def star(draw, cx, cy, r, color=(255, 226, 120)):
    pts = []
    for i in range(10):
        a = -math.pi / 2 + i * math.pi / 5
        rr = r if i % 2 == 0 else r * 0.45
        pts.append((cx + math.cos(a) * rr, cy + math.sin(a) * rr))
    polygon(draw, pts, color)


# ----------------------------------------------------------------------------- background
base = Image.new("RGBA", (W * S, H * S), (12, 20, 46, 255))
px = base.load()
for yy in range(H * S):
    t = yy / (H * S - 1)
    if t < 0.55:
        u = t / 0.55
        c1, c2 = (10, 18, 46), (38, 54, 102)
    else:
        u = (t - 0.55) / 0.45
        c1, c2 = (38, 54, 102), (112, 122, 168)
    px_row = tuple(int(c1[i] + (c2[i] - c1[i]) * u) for i in range(3)) + (255,)
    for xx in range(W * S):
        px[xx, yy] = px_row

glow = Image.new("RGBA", base.size, (0, 0, 0, 0))
gd = ImageDraw.Draw(glow, "RGBA")
gd.ellipse([sc(980), sc(620), sc(1780), sc(1120)], fill=(255, 176, 142, 95))
gd.ellipse([sc(-260), sc(520), sc(420), sc(1040)], fill=(120, 160, 255, 80))
base = Image.alpha_composite(base, glow.filter(ImageFilter.GaussianBlur(sc(120))))
draw = ImageDraw.Draw(base, "RGBA")

# moon + stars
ellipse(draw, (1370, 108, 1470, 208), fill=(255, 246, 220, 34))
ellipse(draw, (1382, 120, 1458, 196), fill=(255, 248, 230, 235))
for _ in range(90):
    sx, sy = random.uniform(20, W - 20), random.uniform(45, 560)
    if 180 < sx < 1110 and 180 < sy < 760:
        continue
    r = random.choice([0.8, 0.9, 1.1, 1.4])
    ellipse(draw, (sx - r, sy - r, sx + r, sy + r), fill=(255, 255, 255, random.randint(90, 200)))

# distant mountain layers
mount_far = [(0, 760), (120, 650), (250, 710), (410, 590), (560, 700), (730, 610), (900, 705), (1080, 600),
             (1250, 700), (1430, 620), (1600, 710), (1600, 1000), (0, 1000)]
polygon(draw, mount_far, (58, 76, 128, 235))
mount_mid = [(0, 800), (170, 710), (330, 780), (520, 690), (700, 785), (900, 715), (1080, 790), (1300, 705),
             (1480, 780), (1600, 735), (1600, 1000), (0, 1000)]
polygon(draw, mount_mid, (82, 104, 158, 240))
# snow caps on mountains
polygon(draw, [(330, 690), (410, 650), (465, 686), (410, 675)], (225, 236, 255, 150))
polygon(draw, [(1000, 690), (1080, 660), (1130, 693), (1080, 683)], (225, 236, 255, 130))
# snow field
ellipse(draw, (-300, 810, 1900, 1250), fill=(206, 220, 246, 245))
ellipse(draw, (200, 880, 1500, 1240), fill=(229, 238, 253, 250))
hills = Image.new("RGBA", base.size, (0, 0, 0, 0))
hd = ImageDraw.Draw(hills, "RGBA")
hd.ellipse([sc(-300), sc(-800), sc(700), sc(240)], fill=(214, 226, 248, 190))
hd.ellipse([sc(980), sc(-860), sc(1960), sc(205)], fill=(220, 232, 250, 185))
base = Image.alpha_composite(base, hills)
draw = ImageDraw.Draw(base, "RGBA")


# ----------------------------------------------------------------------------- helper: soft shadow
def shadow(box, radius, blur=24, alpha=120, offset=(0, 16)):
    x1, y1, x2, y2 = box
    ox, oy = offset

    def paint(d):
        d.rounded_rectangle([sc(x1 + ox), sc(y1 + oy), sc(x2 + ox), sc(y2 + oy)], radius=sc(radius), fill=(0, 0, 0, alpha))

    base.alpha_composite(blur_layer(base.size, paint, blur))


# ----------------------------------------------------------------------------- inactive window (left/back)
shadow((62, 318, 590, 764), 16, blur=24, alpha=95)
rounded(draw, (62, 318, 590, 764), 16, fill=(222, 230, 244, 242), outline=(255, 255, 255, 70))
rounded(draw, (62, 318, 590, 362), 16, fill=(205, 216, 236, 242))
draw.rectangle([sc(62), sc(344), sc(590), sc(362)], fill=(205, 216, 236, 242))
for i, c in enumerate([(255, 95, 86), (255, 189, 46), (39, 201, 63)]):
    ellipse(draw, (82 + i * 22, 334, 96 + i * 22, 348), fill=c)
text(draw, 162, 341, "Календар", 13, (80, 94, 120), bold=True, anchor="lm")
for i in range(5):
    rounded(draw, (86, 392 + i * 44, 560, 420 + i * 44), 7, fill=(240, 245, 252, 230))
    rounded(draw, (100, 399 + i * 44, 104, 413 + i * 44), 2, fill=(110, 146, 220, 180))
    rounded(draw, (118, 402 + i * 44, random.randint(280, 520), 410 + i * 44), 4, fill=(170, 186, 213, 210))
    rounded(draw, (118, 414 + i * 44, random.randint(220, 420), 417 + i * 44), 2, fill=(196, 208, 228, 190))

# inactive window (right lower, behind popover)
shadow((1168, 778, 1546, 900), 12, blur=20, alpha=85)
rounded(draw, (1168, 778, 1546, 900), 12, fill=(213, 223, 240, 232), outline=(255, 255, 255, 58))
rounded(draw, (1168, 778, 1546, 810), 12, fill=(193, 206, 228, 232))
draw.rectangle([sc(1168), sc(796), sc(1546), sc(810)], fill=(193, 206, 228, 232))
for i, c in enumerate([(255, 95, 86), (255, 189, 46), (39, 201, 63)]):
    ellipse(draw, (1184 + i * 18, 789, 1195 + i * 18, 800), fill=c)
for i in range(2):
    rounded(draw, (1188, 824 + i * 34, 1524, 848 + i * 34), 6, fill=(233, 240, 251, 215))
    rounded(draw, (1202, 831 + i * 34, random.randint(1320, 1460), 838 + i * 34), 3, fill=(168, 184, 212, 195))

# ----------------------------------------------------------------------------- active window geometry
WIN = (180, 205, 1100, 760)
WIN_L, WIN_T, WIN_R, WIN_B = WIN
WIN_RADIUS = 18


def cap_profile(x, seed=3, base=0.0, max_h=42.0):
    rnd = random.Random(seed)
    a = 15 + 5 * math.sin((x - 180) / 120.0)
    b = 7 * math.sin((x - 180) / 41.0 + 0.8)
    c = 4 * math.sin((x - 180) / 19.0 + 2.1)
    bumps = [(480, 26, 70), (760, 22, 58), (960, 18, 50), (310, 16, 64), (1070, 12, 40)]
    bump_v = 0.0
    for bx, bh, bw in bumps:
        bump_v += bh * math.exp(-((x - bx) / bw) ** 2)
    return base + max(0.0, max_h * (0.36 + 0.16 * math.sin(seed)) + a + b + c + bump_v) * 0.72


# ----------------------------------------------------------------------------- falling snow (behind active window hole)
# Snow is drawn AFTER the inactive windows (in front of them) and BEFORE the active window
# (so the active rectangle is a clear cutout in the snowfall).
snow_layer = Image.new("RGBA", base.size, (0, 0, 0, 0))
sd = ImageDraw.Draw(snow_layer, "RGBA")
flakes = []
for _ in range(210):
    fx = random.uniform(-20, W + 20)
    fy = random.uniform(32, H - 10)
    size = random.choice([2.2, 2.8, 3.4, 4.2, 5.2, 6.4, 8.0, 10.0, 12.5, 15.5])
    fl = {"x": fx, "y": fy, "r": size, "a": random.randint(150, 245), "star": size >= 8.0 and random.random() < 0.28}
    if WIN_L - size < fx < WIN_R + size and WIN_T - size < fy < WIN_B + size:
        continue
    flakes.append(fl)
flakes.sort(key=lambda f: f["r"])
for f in flakes:
    x, y, r = f["x"], f["y"], f["r"]
    sd.ellipse([sc(x - r * 1.9), sc(y - r * 1.9), sc(x + r * 1.9), sc(y + r * 1.9)], fill=(220, 236, 255, int(f["a"] * 0.16)))
    sd.ellipse([sc(x - r * 1.25), sc(y - r * 1.25), sc(x + r * 1.25), sc(y + r * 1.25)], fill=(238, 246, 255, int(f["a"] * 0.32)))
    sd.ellipse([sc(x - r * 0.72), sc(y - r * 0.72), sc(x + r * 0.72), sc(y + r * 0.72)], fill=(252, 253, 255, f["a"]))
    if f["star"] and r >= 9:
        snowflake(sd, x, y, r * 1.9, (255, 255, 255), width=1.3, alpha=int(f["a"] * 0.85))
# a few soft motion streaks
for _ in range(16):
    x = random.uniform(20, W - 20)
    y = random.uniform(50, 860)
    ln = random.uniform(9, 22)
    if WIN_L - 10 < x < WIN_R + 10 and WIN_T - 10 < y < WIN_B + 10:
        continue
    sd.line([(sc(x), sc(y)), (sc(x - 4), sc(y + ln))], fill=(255, 255, 255, 80), width=sc(1.4))
base = Image.alpha_composite(base, snow_layer)
draw = ImageDraw.Draw(base, "RGBA")

# ----------------------------------------------------------------------------- active window (clear cutout, no flakes)
shadow(WIN, WIN_RADIUS, blur=34, alpha=150, offset=(0, 24))
rounded(draw, WIN, WIN_RADIUS, fill=(247, 249, 253, 255), outline=(255, 255, 255, 220), width=1.2)
# title bar
rounded(draw, (WIN_L, WIN_T, WIN_R, WIN_T + 52), WIN_RADIUS, fill=(232, 238, 248, 255))
draw.rectangle([sc(WIN_L), sc(WIN_T + 28), sc(WIN_R), sc(WIN_T + 52)], fill=(232, 238, 248, 255))
draw.line([(sc(WIN_L), sc(WIN_T + 52)), (sc(WIN_R), sc(WIN_T + 52))], fill=(210, 220, 236, 255), width=sc(1.2))
for i, c in enumerate([(255, 95, 86), (255, 189, 46), (39, 201, 63)]):
    ellipse(draw, (WIN_L + 20 + i * 23, WIN_T + 20, WIN_L + 35 + i * 23, WIN_T + 35), fill=c)
# sidebar
SB_R = WIN_L + 232
rounded(draw, (WIN_L + 1, WIN_T + 53, SB_R, WIN_B - 1), 0, fill=(239, 243, 250, 255))
draw.rectangle([sc(SB_R - 1), sc(WIN_T + 53), sc(SB_R + 1), sc(WIN_B - 1)], fill=(219, 227, 240, 255))
text(draw, WIN_L + 24, WIN_T + 80, "Щоденник", 12, (120, 134, 160), bold=True)
sidebar_items = [("Снігові нотатки", True), ("Плани на зиму", False), ("Сніговики", False), ("Прогулянки", False), ("Фото зими", False)]
for i, (name, active) in enumerate(sidebar_items):
    yy = WIN_T + 112 + i * 36
    if active:
        rounded(draw, (WIN_L + 14, yy - 12, SB_R - 14, yy + 18), 8, fill=(208, 224, 250, 255))
    ellipse(draw, (WIN_L + 28, yy - 2, WIN_L + 38, yy + 8), fill=(88, 130, 220) if active else (170, 185, 210))
    text(draw, WIN_L + 48, yy + 3, name, 12.5, (48, 62, 92) if active else (112, 126, 152), bold=active, anchor="lm")
rounded(draw, (WIN_L + 14, WIN_B - 70, SB_R - 14, WIN_B - 22), 10, fill=(229, 236, 247, 255))
text(draw, WIN_L + 28, WIN_B - 53, "❄  Сезон: зима", 11.5, (96, 114, 148), anchor="lm")
text(draw, WIN_L + 28, WIN_B - 36, "Заметів: 3 · Сніговиків: 2", 10, (126, 142, 170), anchor="lm")
# toolbar title
text(draw, (SB_R + WIN_R) / 2, WIN_T + 26, "Зимові нотатки", 14, (56, 70, 100), bold=True, anchor="mm")
# main content
CX = SB_R + 38
rounded(draw, (CX, WIN_T + 86, WIN_R - 40, WIN_T + 196), 14, fill=(76, 123, 222, 255))
# gradient-ish overlay on card
rounded(draw, (CX + 250, WIN_T + 86, WIN_R - 40, WIN_T + 196), 14, fill=(104, 164, 236, 190))
snowflake(draw, CX + 46, WIN_T + 128, 19, (255, 255, 255), width=2.2, alpha=235)
text(draw, CX + 82, WIN_T + 120, "Ідеальний день для сніговика", 20, (255, 255, 255), bold=True, anchor="lm")
text(draw, CX + 82, WIN_T + 150, "Сніг іде за активним вікном, а замет росте на його верхній грані.", 11.5, (235, 244, 255), anchor="lm")
text(draw, CX + 82, WIN_T + 169, "Скочуйте сніжки, складайте велику → середню → малу та кидайте їх пінгвіну.", 11.5, (235, 244, 255), anchor="lm")
# body text lines
text(draw, CX, WIN_T + 228, "Сьогодні в планах", 16, (42, 56, 86), bold=True)
line_sets = [(0, 510, 80), (1, 450, 70), (2, 480, 75)]
for row, width, _ in line_sets:
    yy = WIN_T + 262 + row * 24
    rounded(draw, (CX, yy, CX + width, yy + 9), 4, fill=(177, 191, 214, 200))
    rounded(draw, (CX + width + 10, yy, CX + width + 10 + _, yy + 9), 4, fill=(210, 219, 234, 180))
# checklist cards
cards_y = WIN_T + 338
for i, (label, sub) in enumerate([("Скотити велику сніжку на заметі", "радіус 28–36 pt"), ("Зліпити сніговика біля вікна", "велика → середня → мала"), ("Нагодувати пінгвіна увагою", "клік або наведення курсору")]):
    yy = cards_y + i * 58
    rounded(draw, (CX, yy, WIN_R - 40, yy + 46), 10, fill=(240, 244, 251, 255), outline=(222, 230, 242, 255))
    ellipse(draw, (CX + 14, yy + 13, CX + 34, yy + 33), fill=(88, 132, 224) if i < 2 else (255, 255, 255), outline=(88, 132, 224), width=1.6)
    if i < 2:
        line(draw, [(CX + 19, yy + 23), (CX + 23, yy + 27), (CX + 30, yy + 18)], (255, 255, 255), width=2.0)
    text(draw, CX + 46, yy + 18, label, 12.5, (52, 66, 96), bold=True, anchor="lm")
    text(draw, CX + 46, yy + 34, sub, 10.5, (132, 146, 172), anchor="lm")
# bottom status strip inside window
rounded(draw, (CX, WIN_B - 62, WIN_R - 40, WIN_B - 28), 8, fill=(236, 242, 250, 255))
ellipse(draw, (CX + 14, WIN_B - 49, CX + 24, WIN_B - 39), fill=(46, 190, 120))
text(draw, CX + 32, WIN_B - 44, "Активне вікно · сніг вирізано маскою evenOdd", 10.5, (104, 120, 150), anchor="lm")

# ----------------------------------------------------------------------------- snow cap on active window top
cap_layer = Image.new("RGBA", base.size, (0, 0, 0, 0))
cd = ImageDraw.Draw(cap_layer, "RGBA")
WIN_BASE = WIN_T + 2


def window_cap_height(x):
    w = WIN_R - WIN_L
    u = x - WIN_L
    if u < 0 or u > w:
        return 0.0
    edge = max(0.0, smooth(u / 82.0) * smooth((w - u) / 82.0))
    return edge * (cap_profile(x, seed=7) * 0.92 + 2.0)


def window_cap_surface(x):
    return WIN_BASE - window_cap_height(x)


top_pts = [(x, window_cap_surface(x)) for x in range(WIN_L, WIN_R + 1, 4)]
poly = [(WIN_L, WIN_BASE + 3)] + top_pts + [(WIN_R, WIN_BASE + 3)]
# Rounded sand-like overflow lobes at both top corners: the snow does not end in a cut, it
# spills softly over the corner and droops a little outside the window side.
for cx0 in (WIN_L + 8, WIN_R - 8):
    cd.ellipse([sc(cx0 - 24), sc(WIN_BASE - 21), sc(cx0 + 24), sc(WIN_BASE + 33)], fill=(247, 251, 255, 252))
cd.polygon([(sc(x), sc(y)) for x, y in poly], fill=(247, 251, 255, 252))
for x in range(WIN_L + 8, WIN_R - 7, 4):
    h = window_cap_height(x)
    if h > 2.5:
        cd.rectangle([sc(x), sc(WIN_BASE - max(1.5, h * 0.16)), sc(x + 4), sc(WIN_BASE + 1)], fill=(214, 230, 250, 130))
# Clip all snow inside the active window rectangle: above the top edge is kept, plus the
# corner lobes outside the left/right sides; nothing is painted over the window body.
mask = Image.new("L", base.size, 255)
md = ImageDraw.Draw(mask)
md.rectangle([sc(WIN_L + 1), sc(WIN_BASE + 1), sc(WIN_R - 1), sc(WIN_B + 4)], fill=0)
cap_layer.putalpha(ImageChops.multiply(cap_layer.getchannel("A"), mask))
sh = Image.new("RGBA", base.size, (0, 0, 0, 0))
shd = ImageDraw.Draw(sh, "RGBA")
shd.polygon([(sc(x), sc(y + 7)) for x, y in poly], fill=(29, 48, 86, 90))
base.alpha_composite(sh.filter(ImageFilter.GaussianBlur(sc(5))))
base = Image.alpha_composite(base, cap_layer)
draw = ImageDraw.Draw(base, "RGBA")
line(draw, top_pts, (190, 213, 242, 235), width=2.1)


def cap_surface(x, seed=7):
    return window_cap_surface(x)


# ----------------------------------------------------------------------------- snowman drawing
def draw_snowman(draw, cx, base_y, radii, hat="top", scarf=(214, 52, 56), arm_phase=0.0, tilt=0.0):
    r0, r1, r2 = radii
    c0 = base_y - (r0 - 2)
    c1 = c0 - (r0 + r1 - 2)
    c2 = c1 - (r1 + r2 - 2)
    fill = (248, 251, 255)
    outline = (177, 204, 236)
    # shadow on snow
    ellipse(draw, (cx - r0 * 1.08, base_y - 5, cx + r0 * 1.08, base_y + 7), fill=(135, 168, 215, 85))
    # twig arms (behind snow)
    ay = c1 - r1 * 0.05
    for sign in (-1, 1):
        pts = [(cx + sign * r1 * 0.82, ay), (cx + sign * r1 * 1.65, ay - r1 * 0.42),
               (cx + sign * r1 * 2.05, ay - r1 * 0.31)]
        line(draw, pts, (92, 58, 36), width=max(2.2, r1 * 0.095))
        line(draw, [(cx + sign * r1 * 1.65, ay - r1 * 0.42), (cx + sign * r1 * 1.72, ay - r1 * 0.78)],
             (92, 58, 36), width=max(2.2, r1 * 0.09))
    # tiers
    for (cy, r) in ((c0, r0), (c1, r1), (c2, r2)):
        ellipse(draw, (cx - r, cy - r, cx + r, cy + r), fill=fill, outline=outline, width=1.8)
        ellipse(draw, (cx - r * 0.62, cy - r * 0.65, cx - r * 0.08, cy - r * 0.28), fill=(255, 255, 255, 150))
        # soft lower shade
        dd = ImageDraw.Draw(draw._image, "RGBA")
    # coal buttons
    for frac in (-0.36, 0.0, 0.36):
        bx, by, br = cx, c1 + r1 * frac, max(2.0, r1 * 0.1)
        ellipse(draw, (bx - br, by - br, bx + br, by + br), fill=(32, 34, 44))
    # scarf band + tail
    ny = c2 + r2 * 0.86
    draw.arc([sc(cx - r2 * 1.06), sc(ny - r2 * 0.48), sc(cx + r2 * 1.06), sc(ny + r2 * 0.48)], 10, 170,
             fill=rgba(scarf), width=sc(max(4.0, r2 * 0.3)))
    line(draw, [(cx + r2 * 0.48, ny + 2), (cx + r2 * 0.82, ny + r1 * 0.72), (cx + r2 * 0.42, ny + r1 * 0.80)],
         scarf, width=max(4.0, r2 * 0.26))
    ellipse(draw, (cx + r2 * 0.42 - 4, ny + r1 * 0.80 - 5, cx + r2 * 0.42 + 5, ny + r1 * 0.80 + 6), fill=scarf)
    # eyes
    er = max(2.0, r2 * 0.12)
    for sign in (-1, 1):
        ex, ey = cx + sign * r2 * 0.32, c2 - r2 * 0.18
        ellipse(draw, (ex - er, ey - er * 1.08, ex + er, ey + er * 1.08), fill=(28, 30, 40))
        ellipse(draw, (ex - er * 0.72, ey - er * 0.82, ex - er * 0.18, ey - er * 0.28), fill=(255, 255, 255, 220))
    # carrot nose
    polygon(draw, [(cx, c2 - r2 * 0.03), (cx + r2 * 1.5, c2 + r2 * 0.10), (cx, c2 + r2 * 0.24)], (247, 132, 44),
            outline=(196, 86, 22), width=1.2)
    # hat
    hx, hy = cx, c2 - r2 + 2
    dark = (26, 28, 38)
    if hat == "top":
        rounded(draw, (hx - r2 * 1.32, hy - 5, hx + r2 * 1.32, hy + 3), 3, fill=dark)
        rounded(draw, (hx - r2 * 0.78, hy - r2 * 1.05, hx + r2 * 0.78, hy - 2), 3, fill=dark)
        rounded(draw, (hx - r2 * 0.80, hy - r2 * 0.30, hx + r2 * 0.80, hy - r2 * 0.12), 1, fill=scarf)
    elif hat == "beanie":
        ellipse(draw, (hx - r2 * 1.05, hy - r2 * 1.0, hx + r2 * 1.05, hy + r2 * 0.16), fill=(64, 122, 204), outline=dark, width=1)
        rounded(draw, (hx - r2 * 1.10, hy - r2 * 0.20, hx + r2 * 1.10, hy + r2 * 0.12), r2 * 0.16, fill=scarf)
        ellipse(draw, (hx - r2 * 0.25, hy - r2 * 1.22, hx + r2 * 0.25, hy - r2 * 0.72), fill=(250, 251, 255), outline=(200, 212, 230))
    elif hat == "bucket":
        polygon(draw, [(hx - r2 * 0.72, hy), (hx + r2 * 0.72, hy), (hx + r2 * 1.0, hy - r2 * 1.0), (hx - r2 * 1.0, hy - r2 * 1.0)],
                (150, 172, 196), outline=(84, 108, 136), width=1.5)
        rounded(draw, (hx - r2 * 1.08, hy - r2 * 1.08, hx + r2 * 1.08, hy - r2 * 0.94), 2, fill=(178, 198, 218), outline=(84, 108, 136), width=1)
    else:  # earmuffs
        draw.arc([sc(hx - r2 * 1.06), sc(hy - r2 * 0.76), sc(hx + r2 * 1.06), sc(hy + r2 * 1.36)], 200, 340,
                 fill=(32, 36, 48), width=sc(max(3.0, r2 * 0.17)))
        for sign in (-1, 1):
            ellipse(draw, (hx + sign * r2 * 1.0 - r2 * 0.38, hy - r2 * 0.20 - r2 * 0.42,
                           hx + sign * r2 * 1.0 + r2 * 0.38, hy - r2 * 0.20 + r2 * 0.42), fill=(196, 92, 120), outline=(120, 52, 72), width=1.4)


# Snowmen and a waiting stack on the active window's snow cap
for sx, radii, hat, scarf in [(478, (34, 23, 16), "top", (212, 48, 52)), (966, (25, 17, 12), "beanie", (54, 112, 204))]:
    by = cap_surface(sx) - radii[0] * 0.06 + 2
    draw_snowman(draw, sx, by, radii, hat=hat, scarf=scarf)

# unfinished stack of two snowballs (large + medium) waiting for the small one
stx = 812
sby = cap_surface(stx) + 2
rA, rB = 25, 17
cAy = sby - (rA - 2)
cBy = cAy - (rA + rB - 2)
ellipse(draw, (stx - rA, cAy - rA, stx + rA, cAy + rA), fill=(248, 251, 255), outline=(177, 204, 236), width=1.8)
ellipse(draw, (stx - rA * 0.6, cAy - rA * 0.65, stx - rA * 0.1, cAy - rA * 0.25), fill=(255, 255, 255, 150))
ellipse(draw, (stx - rB, cBy - rB, stx + rB, cBy + rB), fill=(248, 251, 255), outline=(177, 204, 236), width=1.8)
ellipse(draw, (stx - rB * 0.6, cBy - rB * 0.65, stx - rB * 0.1, cBy - rB * 0.25), fill=(255, 255, 255, 150))
# magenta-ish snap hint ring above the stack
ellipse(draw, (stx - 13, cBy - rB - 31, stx + 13, cBy - rB - 5), outline=(255, 214, 76), width=2.4)
ellipse(draw, (stx - 21, cBy - rB - 39, stx + 21, cBy - rB + 3), outline=(255, 214, 76, 110), width=1.4)

# ----------------------------------------------------------------------------- ballistic dotted arc + flying snowball
p0, p1, p2 = (1018, 214), (742, 26), (505, 118)  # quadratic Bezier start, control, end near big snowman


def bez(t):
    x = (1 - t) ** 2 * p0[0] + 2 * (1 - t) * t * p1[0] + t * t * p2[0]
    y = (1 - t) ** 2 * p0[1] + 2 * (1 - t) * t * p1[1] + t * t * p2[1]
    return x, y


for i in range(4, 28):
    t = i / 31.0
    bx, by = bez(t)
    r = 1.4 + 1.1 * t
    ellipse(draw, (bx - r, by - r, bx + r, by + r), fill=(255, 255, 255, int(150 + 80 * t)))
fbx, fby = bez(0.56)
shadow_fb = Image.new("RGBA", base.size, (0, 0, 0, 0))
sfb = ImageDraw.Draw(shadow_fb, "RGBA")
sfb.ellipse([sc(fbx - 20), sc(fby + 18), sc(fbx + 28), sc(fby + 44)], fill=(6, 14, 34, 90))
base.alpha_composite(shadow_fb.filter(ImageFilter.GaussianBlur(sc(6))))
draw = ImageDraw.Draw(base, "RGBA")
ellipse(draw, (fbx - 17, fby - 17, fbx + 17, fby + 17), fill=(248, 251, 255), outline=(170, 199, 235), width=2.2)
ellipse(draw, (fbx - 10, fby - 11, fbx - 1, fby - 3), fill=(255, 255, 255, 170))
for dx, dy, rr in [(-5, 4, 2.2), (6, -1, 1.9), (2, 8, 1.6)]:
    ellipse(draw, (fbx + dx - rr, fby + dy - rr, fbx + dx + rr, fby + dy + rr), fill=(154, 184, 222, 210))

# ----------------------------------------------------------------------------- Dock
DOCK = (470, 922, 1130, 992)
shadow(DOCK, 28, blur=26, alpha=135, offset=(0, 14))
rounded(draw, DOCK, 28, fill=(232, 240, 252, 52), outline=(255, 255, 255, 78), width=1.2)
# subtle dock inner top highlight
rounded(draw, (476, 925, 1124, 989), 25, fill=(255, 255, 255, 14))


def dock_icon(cx, cy, size, color, accent=None, kind="dot"):
    rounded(draw, (cx - size / 2, cy - size / 2, cx + size / 2, cy + size / 2), 12, fill=color)
    rounded(draw, (cx - size / 2 + 4, cy - size / 2 + 4, cx + size / 2 - 4, cy - size / 2 + 8), 2, fill=(255, 255, 255, 40))
    if kind == "finder":
        ellipse(draw, (cx - 14, cy - 8, cx + 14, cy + 20), fill=(255, 255, 255, 235))
        line(draw, [(cx, cy - 8), (cx, cy + 20)], (60, 120, 220), width=2)
        ellipse(draw, (cx - 8, cy - 2, cx - 4, cy + 2), fill=(30, 40, 66))
        ellipse(draw, (cx + 4, cy - 2, cx + 8, cy + 2), fill=(30, 40, 66))
    elif kind == "safari":
        ellipse(draw, (cx - 17, cy - 17, cx + 17, cy + 17), fill=(245, 250, 255), outline=(190, 206, 228), width=2)
        line(draw, [(cx, cy), (cx + 10, cy - 11)], (220, 60, 60), width=3.2)
        line(draw, [(cx, cy), (cx - 10, cy + 11)], (90, 140, 220), width=3.2)
    elif kind == "messages":
        ellipse(draw, (cx - 15, cy - 13, cx + 15, cy + 13), fill=(255, 255, 255, 245))
        polygon(draw, [(cx - 10, cy + 8), (cx - 15, cy + 17), (cx - 2, cy + 11)], (255, 255, 255, 245))
    elif kind == "mail":
        rounded(draw, (cx - 17, cy - 12, cx + 17, cy + 12), 5, fill=(245, 250, 255, 245))
        line(draw, [(cx - 15, cy - 9), (cx, cy + 2), (cx + 15, cy - 9)], (110, 160, 230), width=2.2)
    elif kind == "photos":
        cols = [(255, 190, 70), (255, 110, 100), (235, 90, 190), (110, 120, 245), (70, 190, 220), (90, 205, 130)]
        for i, c in enumerate(cols):
            a = i * math.pi / 3
            ellipse(draw, (cx + math.cos(a) * 10 - 6, cy + math.sin(a) * 10 - 6, cx + math.cos(a) * 10 + 6, cy + math.sin(a) * 10 + 6), fill=(*c, 230))
        ellipse(draw, (cx - 5, cy - 5, cx + 5, cy + 5), fill=(255, 255, 255, 240))
    elif kind == "notes":
        rounded(draw, (cx - 16, cy - 17, cx + 16, cy + 17), 4, fill=(255, 250, 235, 245))
        draw.rectangle([sc(cx - 16), sc(cy - 17), sc(cx + 16), sc(cy - 8)], fill=(250, 205, 70, 245))
        for j in range(3):
            line(draw, [(cx - 10, cy + j * 7), (cx + 10, cy + j * 7)], (190, 176, 146), width=1.4)
    elif kind == "music":
        ellipse(draw, (cx - 11, cy + 4, cx + 0, cy + 15), fill=(255, 255, 255, 240))
        ellipse(draw, (cx + 4, cy - 5, cx + 15, cy + 6), fill=(255, 255, 255, 240))
        line(draw, [(cx - 1, cy + 9), (cx - 1, cy - 11), (cx + 14, cy - 15), (cx + 14, cy + 1)], (255, 255, 255, 240), width=2.6)
    elif kind == "settings":
        ellipse(draw, (cx - 12, cy - 12, cx + 12, cy + 12), fill=(240, 244, 250), outline=(160, 172, 190), width=4)
        ellipse(draw, (cx - 4, cy - 4, cx + 4, cy + 4), fill=(130, 142, 160))
    elif kind == "trash":
        rounded(draw, (cx - 11, cy - 8, cx + 11, cy + 17), 4, fill=(226, 236, 250, 215), outline=(170, 188, 214), width=1.4)
        line(draw, [(cx - 14, cy - 9), (cx + 14, cy - 9)], (190, 204, 224), width=2.4)
        line(draw, [(cx - 5, cy - 12), (cx + 5, cy - 12)], (190, 204, 224), width=2.2)
        for dx in (-4, 0, 4):
            line(draw, [(cx + dx, cy - 2), (cx + dx, cy + 11)], (180, 196, 218), width=1.4)


icons = [
    ("finder", (70, 152, 245), "finder"),
    ("safari", (245, 250, 255), "safari"),
    ("messages", (70, 200, 90), "messages"),
    ("mail", (80, 150, 244), "mail"),
    ("photos", (250, 250, 252), "photos"),
    ("notes", (250, 205, 70), "notes"),
    ("music", (245, 88, 96), "music"),
    ("settings", (150, 160, 176), "settings"),
]
ix = 520
for _, col, kind in icons:
    dock_icon(ix, 956, 54, col, kind=kind)
    ellipse(draw, (ix - 2, 989, ix + 2, 993), fill=(255, 255, 255, 130))
    ix += 68
line(draw, [(1050, 936), (1050, 980)], (255, 255, 255, 70), width=1.3)
dock_icon(1084, 956, 54, (110, 124, 150), kind="trash")

# Dock snow cap: constrained to the flat part of the Dock's top edge, inset from the rounded
# ends of the bar so snow never spills over the half-round plate.
DX1, DX2 = 499, 1101
dock_cap = Image.new("RGBA", base.size, (0, 0, 0, 0))
dxs = list(range(DX1, DX2 + 1, 4))


def dock_cap_height(x):
    if x <= DX1 or x >= DX2:
        return 0.0
    bumps = [(560, 15, 52), (735, 11, 44), (890, 20, 50), (1045, 12, 42)]
    v = 7 + 3.2 * math.sin((x - DX1) / 44.0) + 2.0 * math.sin((x - DX1) / 16.0 + 1.2)
    for bx, bh, bw in bumps:
        v += bh * math.exp(-((x - bx) / bw) ** 2)
    edge = smooth((x - DX1) / 38.0) * smooth((DX2 - x) / 38.0)
    return max(0.0, v * edge)


dock_shadow = Image.new("RGBA", base.size, (0, 0, 0, 0))
dsd = ImageDraw.Draw(dock_shadow, "RGBA")
dtops = [(x, 926 - dock_cap_height(x)) for x in dxs]
dpoly = [(DX1, 927)] + dtops + [(DX2, 927)]
dsd.polygon([(sc(x), sc(y + 4)) for x, y in dpoly], fill=(20, 36, 70, 80))
base = Image.alpha_composite(base, dock_shadow.filter(ImageFilter.GaussianBlur(sc(4))))
dcd = ImageDraw.Draw(dock_cap, "RGBA")
dcd.polygon([(sc(x), sc(y)) for x, y in dpoly], fill=(246, 251, 255, 250))
dcd.line([(sc(x), sc(y)) for x, y in dtops], fill=(186, 210, 240, 255), width=sc(2.0), joint="curve")
base = Image.alpha_composite(base, dock_cap)
draw = ImageDraw.Draw(base, "RGBA")

# ----------------------------------------------------------------------------- penguin on the Dock
PENG_X = 846
PENG_FEET = 925 - dock_cap_height(PENG_X) + 1
PS = 0.95


def draw_penguin(draw, cx, feet_y, s=1.0):
    dark = (22, 27, 42)
    white = (244, 249, 255)
    orange = (247, 142, 36)
    blush = (247, 150, 164, 160)
    # shadow on snow
    ellipse(draw, (cx - 42 * s, feet_y - 6, cx + 42 * s, feet_y + 5), fill=(120, 150, 200, 85))
    # feet
    for sign in (-1, 1):
        ellipse(draw, (cx + sign * 17 * s - 13 * s, feet_y - 8, cx + sign * 17 * s + 13 * s, feet_y + 2), fill=orange)
    # flippers
    for sign in (-1, 1):
        polygon(draw, [(cx + sign * 29 * s, feet_y - 62 * s), (cx + sign * 47 * s, feet_y - 28 * s),
                       (cx + sign * 32 * s, feet_y - 28 * s)], dark)
    # body + head
    ellipse(draw, (cx - 35 * s, feet_y - 92 * s, cx + 35 * s, feet_y - 12 * s), fill=dark)
    ellipse(draw, (cx - 27 * s, feet_y - 113 * s, cx + 27 * s, feet_y - 65 * s), fill=dark)
    # belly
    ellipse(draw, (cx - 23 * s, feet_y - 70 * s, cx + 23 * s, feet_y - 18 * s), fill=white)
    # face patch
    ellipse(draw, (cx - 19 * s, feet_y - 104 * s, cx + 19 * s, feet_y - 76 * s), fill=white)
    # cheeks
    ellipse(draw, (cx - 20 * s, feet_y - 86 * s, cx - 12 * s, feet_y - 81 * s), fill=blush)
    ellipse(draw, (cx + 12 * s, feet_y - 86 * s, cx + 20 * s, feet_y - 81 * s), fill=blush)
    # beak
    polygon(draw, [(cx - 7 * s, feet_y - 88 * s), (cx + 7 * s, feet_y - 88 * s), (cx, feet_y - 77 * s)], orange,
            outline=(196, 98, 18), width=1.2)
    # eyes (happy squint)
    for sign in (-1, 1):
        ex = cx + sign * 9 * s
        draw.arc([sc(ex - 5 * s), sc(feet_y - 97 * s), sc(ex + 5 * s), sc(feet_y - 88 * s)], 200, 340,
                 fill=rgba(dark), width=sc(2.6 * s))
    # shovel held in right flipper
    hx1, hy1 = cx + 32 * s, feet_y - 50 * s
    hx2, hy2 = cx + 78 * s, feet_y - 18 * s
    line(draw, [(hx1, hy1), (hx2, hy2)], (132, 88, 48), width=max(2.5, 4.2 * s))
    bx, by = hx2 + 9 * s, hy2 + 5 * s
    ellipse(draw, (bx - 13 * s, by - 7 * s, bx + 13 * s, by + 11 * s), fill=(188, 205, 226), outline=(96, 118, 146), width=1.8)
    line(draw, [(bx - 6 * s, by - 1 * s), (bx + 4 * s, by + 6 * s)], (236, 244, 254), width=1.6)
    # flipper over handle
    ellipse(draw, (cx + 25 * s, feet_y - 64 * s, cx + 39 * s, feet_y - 36 * s), fill=dark)


draw_penguin(draw, PENG_X, PENG_FEET, s=PS)
# hearts and stars floating above the penguin
heart(draw, PENG_X - 34, PENG_FEET - 134, 15, (255, 112, 148))
heart(draw, PENG_X - 62, PENG_FEET - 152, 10, (255, 142, 170))
star(draw, PENG_X + 22, PENG_FEET - 142, 11, (255, 228, 126))
star(draw, PENG_X + 48, PENG_FEET - 126, 7, (255, 236, 164))
star(draw, PENG_X + 2, PENG_FEET - 162, 6, (255, 236, 164))

# ----------------------------------------------------------------------------- menu bar (topmost)
rounded(draw, (0, 0, W, 33), 0, fill=(10, 16, 34, 218))
draw.line([(0, sc(33)), (sc(W), sc(33))], fill=(255, 255, 255, 26), width=sc(1))
# tiny apple-like leaf mark
ellipse(draw, (20, 9, 30, 22), fill=(235, 242, 255, 235))
ellipse(draw, (27, 11, 37, 24), fill=(235, 242, 255, 235))
polygon(draw, [(28, 9), (36, 3), (35, 10)], (235, 242, 255, 235))
text(draw, 46, 16.5, "SnowyPenguin", 14, (247, 250, 255), bold=True, anchor="lm")
mx = 176
for label in ["Файл", "Вигляд", "Вікно", "Довідка"]:
    text(draw, mx, 16.5, label, 13, (228, 234, 248), anchor="lm", alpha=225)
    mx += 66 if label == "Файл" else 70
# right side: selected snowflake, wifi, battery, clock
rounded(draw, (1474, 4, 1508, 29), 7, fill=(62, 126, 244, 245))
snowflake(draw, 1491, 16.5, 9.5, (255, 255, 255), width=1.7)
# wifi
for i, r in enumerate((4, 8, 12)):
    draw.arc([sc(1528 - r), sc(20 - r), sc(1528 + r), sc(20 + r)], 215, 325, fill=(232, 238, 250, 235), width=sc(2.0))
ellipse(draw, (1526.5, 18.5, 1529.5, 21.5), fill=(232, 238, 250, 235))
# battery
rounded(draw, (1548, 10, 1574, 23), 4, fill=None, outline=(232, 238, 250, 220), width=1.3)
rounded(draw, (1550.5, 12.5, 1567, 20.5), 2, fill=(232, 238, 250, 225))
rounded(draw, (1575, 14, 1577, 19), 1, fill=(232, 238, 250, 220))
text(draw, 1588, 16.5, "14:05", 12.5, (232, 238, 250), anchor="rm")

# ----------------------------------------------------------------------------- SwiftUI settings popover
PX, PY, PW, PH = 1200, 36, 362, 732
shadow((PX, PY, PX + PW, PY + PH), 16, blur=30, alpha=150, offset=(0, 14))
rounded(draw, (PX, PY, PX + PW, PY + PH), 16, fill=(35, 39, 54, 251), outline=(255, 255, 255, 34), width=1.1)
rounded(draw, (PX + 16, PY + 10, PX + PW - 16, PY + 14), 2, fill=(255, 255, 255, 14))

# header
rounded(draw, (PX + 16, PY + 16, PX + 54, PY + 54), 12, fill=(48, 138, 224, 255))
snowflake(draw, PX + 35, PY + 35, 11, (255, 255, 255), width=1.9)
text(draw, PX + 66, PY + 24, "SnowyPenguin", 19, (250, 252, 255), bold=True, anchor="lm")
text(draw, PX + 66, PY + 45, "Сніг, замети, сніговики та пінгвін", 10.5, (164, 174, 198), anchor="lm")
ellipse(draw, (PX + PW - 32, PY + 26, PX + PW - 22, PY + 36), fill=(64, 206, 132))
draw.line([(PX + 16, sc(PY + 66)), (sc(PX + PW - 16), sc(PY + 66))], fill=(255, 255, 255, 24), width=sc(1))

LX, RX = PX + 16, PX + PW - 16
MUTED = (156, 168, 194)
TXT = (238, 242, 250)


def slider(y, value, value_text):
    text(draw, LX, y, value_text[0], 13, TXT, anchor="lm")
    text(draw, RX, y, value_text[1], 12, MUTED, anchor="rm")
    ty = y + 22
    rounded(draw, (LX, ty - 2.5, RX, ty + 2.5), 3, fill=(68, 76, 98, 255))
    fill_x = LX + (RX - LX) * value
    rounded(draw, (LX, ty - 2.5, max(LX + 6, fill_x), ty + 2.5), 3, fill=(74, 164, 246, 255))
    ellipse(draw, (fill_x - 8, ty - 8, fill_x + 8, ty + 8), fill=(248, 251, 255, 255))
    ellipse(draw, (fill_x - 4.5, ty - 4.5, fill_x + 4.5, ty + 4.5), fill=(74, 164, 246, 255))


slider(PY + 82, 0.55, ("Інтенсивність снігу", "55%"))
slider(PY + 126, 0.25, ("Швидкість заметів", "×0.5"))
slider(PY + 170, 0.333, ("Розмір сніжинок", "100%"))

# snowflake pattern selector (any subset or all)
text(draw, LX, PY + 214, "Патерни сніжинок", 13, TXT, bold=True, anchor="lm")
text(draw, RX - 42, PY + 214, "5 з 5", 11, MUTED, anchor="rm")
text(draw, RX, PY + 214, "Усі", 11.5, (104, 164, 250), anchor="rm")
chips = [("round", "Круглі"), ("star", "Зірочки"), ("crystal", "Кристали"), ("hex", "Стільники"), ("sparkle", "Іскри")]
chip_w = (RX - LX - 8) / 2.0
for idx, (kind, label) in enumerate(chips):
    col = idx % 2
    row = idx // 2
    x1 = LX + col * (chip_w + 8)
    y1 = PY + 226 + row * 32
    x2, y2 = x1 + chip_w, y1 + 26
    rounded(draw, (x1, y1, x2, y2), 7, fill=(48, 82, 136, 150), outline=(92, 152, 244, 165), width=1.1)
    icx, icy = x1 + 15, y1 + 13
    if kind == "round":
        ellipse(draw, (icx - 4, icy - 4, icx + 4, icy + 4), fill=(236, 244, 255))
    elif kind == "star":
        star(draw, icx, icy, 5.6, (236, 244, 255))
    elif kind == "crystal":
        snowflake(draw, icx, icy, 6.0, (236, 244, 255), width=1.3)
    elif kind == "hex":
        pts = [(icx + math.cos(math.pi / 6 + k * math.pi / 3) * 5.4, icy + math.sin(math.pi / 6 + k * math.pi / 3) * 5.4) for k in range(6)]
        draw.line([(sc(px), sc(py)) for px, py in pts] + [(sc(pts[0][0]), sc(pts[0][1]))], fill=(236, 244, 255), width=sc(1.8), joint="curve")
    else:
        star(draw, icx, icy, 6.0, (236, 244, 255))
        star(draw, icx, icy, 3.2, (48, 82, 136))
    text(draw, x1 + 28, y1 + 13.5, label, 11.5, (244, 247, 253), anchor="lm")
    ellipse(draw, (x2 - 18, y1 + 8, x2 - 8, y1 + 18), fill=(76, 158, 246))
    line(draw, [(x2 - 15.5, y1 + 13), (x2 - 13.5, y1 + 15.5), (x2 - 10, y1 + 10.5)], (255, 255, 255), width=1.4)
text(draw, LX, PY + 329, "Можна вибрати один, кілька або всі одразу; хоча б один лишається.", 10.2, MUTED, anchor="lm")

# focus picker
text(draw, LX, PY + 352, "Поведінка снігу при фокусі вікна", 13, TXT, anchor="lm")
rounded(draw, (LX, PY + 364, RX, PY + 396), 8, fill=(48, 53, 72, 255), outline=(255, 255, 255, 38), width=1.1)
text(draw, LX + 12, PY + 380, "Замет росте (сніг за вікном)", 12.5, (244, 247, 253), anchor="lm")
line(draw, [(RX - 22, PY + 376), (RX - 17, PY + 382), (RX - 12, PY + 376)], (176, 188, 212), width=1.8)
text(draw, LX, PY + 412, "Сніг падає за активним вікном, а на його верхній", 10.8, MUTED, anchor="lm")
text(draw, LX, PY + 426, "грані росте замет, який можна скочувати.", 10.8, MUTED, anchor="lm")

slider(PY + 450, 0.375, ("Розмір пінгвіна", "56 pt"))

# battery saver toggle
text(draw, LX, PY + 496, "Режим економії заряду", 13, TXT, anchor="lm")
TX1, TY1 = RX - 38, PY + 487
rounded(draw, (TX1, TY1, TX1 + 38, TY1 + 21), 11, fill=(56, 156, 112, 255))
ellipse(draw, (TX1 + 19, TY1 + 1.5, TX1 + 36.5, TY1 + 19.5), fill=(250, 252, 255, 255))
text(draw, LX, PY + 522, "На акумуляторі: рідший сніг, 12 FPS у спокої,", 10.8, MUTED, anchor="lm")
text(draw, LX, PY + 536, "60 FPS лише під час взаємодій.", 10.8, MUTED, anchor="lm")

draw.line([(sc(LX), sc(PY + 550)), (sc(RX), sc(PY + 550))], fill=(255, 255, 255, 24), width=sc(1))

# destructive button
rounded(draw, (LX, PY + 562, RX, PY + 598), 9, fill=(86, 44, 56, 255), outline=(255, 126, 138, 55), width=1.1)
tx0, ty0 = LX + 20, PY + 580
line(draw, [(tx0 - 7, ty0 - 7), (tx0 + 7, ty0 - 7)], (255, 142, 152), width=2.0)
line(draw, [(tx0 - 3, ty0 - 10), (tx0 + 3, ty0 - 10)], (255, 142, 152), width=2.0)
rounded(draw, (tx0 - 6, ty0 - 5, tx0 + 6, ty0 + 9), 2, fill=None, outline=(255, 142, 152), width=1.8)
for dxx in (-2.5, 2.5):
    line(draw, [(tx0 + dxx, ty0 - 1), (tx0 + dxx, ty0 + 5)], (255, 142, 152), width=1.4)
text(draw, LX + 36, PY + 580, "Прибрати всіх сніговиків", 13, (255, 158, 166), bold=True, anchor="lm")
rounded(draw, (RX - 36, PY + 570, RX - 8, PY + 590), 10, fill=(255, 255, 255, 24))
text(draw, RX - 22, PY + 580, "3", 12, (255, 186, 192), bold=True, anchor="mm")

draw.line([(sc(LX), sc(PY + 610)), (sc(RX), sc(PY + 610))], fill=(255, 255, 255, 24), width=sc(1))


def status_row(y, icon, label, value_color):
    ellipse(draw, (LX, y - 5, LX + 10, y + 5), fill=value_color)
    if icon == "check":
        line(draw, [(LX + 2, y), (LX + 4.5, y + 3), (LX + 8.5, y - 3)], (18, 30, 38), width=1.5)
    elif icon == "play":
        polygon(draw, [(LX + 3, y - 3.5), (LX + 8, y), (LX + 3, y + 3.5)], (18, 30, 38))
    text(draw, LX + 18, y, label, 11.5, (188, 198, 220), anchor="lm")


status_row(PY + 624, "check", "Accessibility: дозвіл надано", (64, 206, 132))
status_row(PY + 643, "play", "Активно", (64, 206, 132))
rounded(draw, (LX, PY + 655, LX + 10, PY + 665), 2, fill=(150, 164, 192))
text(draw, LX + 18, PY + 660, "Живлення від мережі", 11.5, (188, 198, 220), anchor="lm")
ellipse(draw, (LX, PY + 674, LX + 10, PY + 684), fill=(98, 170, 232))
text(draw, LX + 18, PY + 679, "Звичайний режим", 11.5, (188, 198, 220), anchor="lm")
rounded(draw, (RX - 58, PY + 696, RX, PY + 720), 7, fill=(52, 57, 76, 255), outline=(255, 255, 255, 36), width=1)
text(draw, RX - 29, PY + 708, "Вийти", 12, (236, 240, 250), anchor="mm")

# soft dark vignette at the bottom corners for depth
vig = Image.new("RGBA", base.size, (0, 0, 0, 0))
vd = ImageDraw.Draw(vig, "RGBA")
vd.ellipse([sc(-300), sc(880), sc(500), sc(1250)], fill=(8, 14, 32, 110))
vd.ellipse([sc(1180), sc(900), sc(1900), sc(1240)], fill=(8, 14, 32, 100))
base = Image.alpha_composite(base, vig.filter(ImageFilter.GaussianBlur(sc(60))))

# Lightweight caption so the file is self-describing when viewed outside the repo.
draw = ImageDraw.Draw(base, "RGBA")
text(draw, 28, 974, "Приблизний вигляд SnowyPenguin · ілюстрація, не скриншот", 10.5, (245, 249, 255), anchor="lm", alpha=150)
snowflake(draw, 432, 974, 6, (255, 255, 255), width=1.2, alpha=140)

final = base.convert("RGB").resize((W, H), Image.Resampling.LANCZOS)
OUT.parent.mkdir(parents=True, exist_ok=True)
final.save(OUT, "PNG", optimize=True)
print(f"wrote {OUT} ({final.size[0]}x{final.size[1]})")
