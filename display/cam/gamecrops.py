# gamecrops.py <run dir> <x0> <y0> <x1> <y1> <out.jpg> [label...]: rows = profiles, columns = 3 frames
import sys, os
from PIL import Image, ImageDraw
d, x0, y0, x1, y1, out = sys.argv[1], *map(int, sys.argv[2:6]), sys.argv[6]
labels = sys.argv[7:] or sorted(os.listdir(d))
w, h = x1 - x0, y1 - y0; s = 0.6
cols = []
rows = []
for L in labels:
    fs = sorted(f for f in os.listdir(os.path.join(d, L)) if f.endswith('.jpg'))
    pick = [fs[len(fs) * k // 4] for k in (1, 2, 3)]
    rows.append((L, [Image.open(os.path.join(d, L, f)).crop((x0, y0, x1, y1)).resize((int(w*s), int(h*s))) for f in pick]))
W, H = int(w*s), int(h*s)
c = Image.new('RGB', (W*3, H*len(rows)), 'black'); dr = ImageDraw.Draw(c)
for r, (L, ims) in enumerate(rows):
    for k, im in enumerate(ims): c.paste(im, (k*W, r*H))
    dr.rectangle((0, r*H, 130, r*H+28), fill='black'); dr.text((6, r*H+6), L, fill='white')
c.save(out, quality=92); print(out, c.size)
