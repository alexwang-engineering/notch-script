#!/usr/bin/env python3
"""Draws the NotchScript app icon (own design): a prompter hanging from a notch, glowing, with script lines."""
import sys
from PIL import Image, ImageDraw, ImageFilter

S = 2048                      # drawn at 2x, saved at 1024
def rr(d, box, r, **kw): d.rounded_rectangle(box, radius=r, **kw)

def gradient_h(w, h, stops):
    g = Image.new("RGB", (w, h))
    px = g.load()
    for x in range(w):
        t = x / (w - 1)
        for i in range(len(stops) - 1):
            a, b = stops[i], stops[i + 1]
            if a[0] <= t <= b[0]:
                u = (t - a[0]) / (b[0] - a[0])
                c = tuple(int(a[1][k] + (b[1][k] - a[1][k]) * u) for k in range(3))
                break
        for y in range(h): px[x, y] = c
    return g

# tile
m, r = 200, 370
tile_mask = Image.new("L", (S, S), 0)
rr(ImageDraw.Draw(tile_mask), (m, m, S - m, S - m), r, fill=255)
bg = Image.new("RGB", (S, S))
bp = bg.load()
for y in range(S):
    t = min(max((y - m) / (S - 2 * m), 0), 1)
    c = (int(34 + (8 - 34) * t), int(40 + (9 - 40) * t), int(78 + (18 - 78) * t))
    for x in range(S): bp[x, y] = c

# prompter silhouette: notch + body
cx = S // 2
notch = (cx - 250, m, cx + 250, m + 190)
body = (cx - 640, m + 190, cx + 640, m + 190 + 720)
sil = Image.new("L", (S, S), 0)
d = ImageDraw.Draw(sil)
d.rectangle(notch, fill=255)
rr(d, body, 150, fill=255)
# concave fillets where the notch meets the body
f = 60
for sx, x0 in ((-1, notch[0]), (1, notch[2])):
    box = (x0 - f, body[1] - f, x0, body[1]) if sx < 0 else (x0, body[1] - f, x0 + f, body[1])
    d.rectangle(box, fill=255)
    cxy = (x0 - f, body[1] - f) if sx < 0 else (x0 + f, body[1] - f)
    d.ellipse((cxy[0] - f, cxy[1] - f, cxy[0] + f, cxy[1] + f), fill=0)
d.rectangle(notch, fill=255)

# glow: outline of the body only
edge = Image.new("L", (S, S), 0)
rr(ImageDraw.Draw(edge), body, 150, outline=255, width=14)
ImageDraw.Draw(edge).rectangle((notch[0] + 4, body[1] - 20, notch[2] - 4, body[1] + 20), fill=0)
colors = gradient_h(S, S, [(0, (124, 245, 208)), (0.5, (107, 168, 255)), (1, (192, 132, 252))])
img = bg.copy()
soft = edge.filter(ImageFilter.GaussianBlur(46)).point(lambda v: min(255, int(v * 2.6)))
img.paste(colors, (0, 0), soft)
img.paste((0, 0, 0), (0, 0), sil)
img.paste(colors, (0, 0), edge.filter(ImageFilter.GaussianBlur(1.5)))
img.paste((0, 0, 0), (0, 0), Image.eval(sil, lambda v: 0).copy())

# script lines
d = ImageDraw.Draw(img)
lines = [(0.62, (255, 255, 255), 0.30), (0.80, (255, 255, 255), 1.0), (0.54, (255, 255, 255), 0.42)]
y = body[1] + 150
for i, (frac, col, alpha) in enumerate(lines):
    w = int((body[2] - body[0] - 260) * frac)
    c = tuple(int(v * alpha) for v in col)
    rr(d, (cx - w // 2, y, cx + w // 2, y + 76), 38, fill=c)
    if i == 1:                                   # the word being spoken
        rr(d, (cx + w // 2 - 300, y, cx + w // 2, y + 76), 38, fill=(124, 245, 208))
        d.rectangle((cx + w // 2 - 330, y, cx + w // 2 - 300, y + 76), fill=(0, 0, 0))
    y += 160

out = Image.new("RGBA", (S, S), (0, 0, 0, 0))
shadow = Image.new("RGBA", (S, S), (0, 0, 0, 0))
shadow.paste((0, 0, 0, 110), (0, 24), tile_mask)
out = Image.alpha_composite(out, shadow.filter(ImageFilter.GaussianBlur(28)))
out.paste(img, (0, 0), tile_mask)
out = out.resize((1024, 1024), Image.LANCZOS)
dest = sys.argv[1] if len(sys.argv) > 1 else "Resources/AppIcon.iconset"
import os
os.makedirs(dest, exist_ok=True)
for size in (16, 32, 128, 256, 512):
    out.resize((size, size), Image.LANCZOS).save(f"{dest}/icon_{size}x{size}.png")
    out.resize((size * 2, size * 2), Image.LANCZOS).save(f"{dest}/icon_{size}x{size}@2x.png")
out.save("Resources/icon_1024.png")
