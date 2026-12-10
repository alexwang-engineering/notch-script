import glob, sys
from PIL import Image, ImageDraw
M0, MC = int(sys.argv[1]), int(sys.argv[2])
ro = sorted(glob.glob('ro/*.png')); ma = sorted(glob.glob('ma/*.png')); rc = sorted(glob.glob('rc/*.png'))
R0, RC = 2, 19
win = ma[M0 + 660:M0 + 744]
opens = [0, 4, 8, 12, 16, 20, 24, 28, 34, 48]
closes = [0, 4, 8, 12, 16, 20, 24, 28]
W, H, cols = 416, 170, 5
def crop(p): return Image.open(p).convert('RGB').crop((104, 0, 936, 340)).resize((W, H))
rows = [('CueNotch - opening', [ro[R0 + i] for i in opens]), ('NotchScript - opening', [ma[M0 + i] for i in opens]),
        ('CueNotch - closing', [rc[RC + i] for i in closes]), ('NotchScript - closing', [win[MC + i] for i in closes])]
out = Image.new('RGB', (W * cols, 4 * 2 * (H + 4) + 4 * 28), (18, 18, 20)); d = ImageDraw.Draw(out); y = 0
for name, ps in rows:
    d.text((10, y + 8), name + '   frames ' + ', '.join(str(i) for i in (opens if 'open' in name else closes)) + ' at 60 fps', fill=(230, 230, 230)); y += 28
    for k, p in enumerate(ps):
        out.paste(crop(p), ((k % cols) * W, y + (k // cols) * (H + 4)))
    y += ((len(ps) + cols - 1) // cols) * (H + 4)
out = out.crop((0, 0, out.width, y))
out.save('final-compare.jpg', quality=86)
print(out.size)
