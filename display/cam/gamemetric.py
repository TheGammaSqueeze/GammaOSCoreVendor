# gamemetric.py <run dir> [label...]: ghost score of the Green Hill hill line in lit frames.
# Band = the hills over the sky; probe = sky just above them (lit check and sky colour).
# Per lit frame: sky = within 40 of the sky colour; column = R > B + 20 (yellow/orange/brown);
# ghost = bluish but not sky (the violet/cyan trail copies and halos), palm greens excluded. Score = ghost / column pixels (median of frames).
import sys, os, numpy as n
from PIL import Image, ImageFilter
d = sys.argv[1]; labels = sys.argv[2:] or sorted(x for x in os.listdir(d) if os.path.isdir(os.path.join(d, x)))
BAND = (1300, 780, 2600, 1150); PROBE = (1300, 700, 2600, 780)
for L in labels:
    sc = []
    for f in sorted(os.listdir(os.path.join(d, L))):
        im = Image.open(os.path.join(d, L, f))
        p = n.asarray(im.crop(PROBE), dtype=float).reshape(-1, 3)
        if p[:, 2].mean() < 200: continue                      # this band not lit in this frame
        sky = n.median(p, axis=0)
        b = n.asarray(im.crop(BAND).filter(ImageFilter.MedianFilter(5)), dtype=float).reshape(-1, 3)
        dsky = n.sqrt(((b - sky) ** 2).sum(1))
        col = b[:, 0] >= b[:, 2] - 10                            # yellow, orange, brown, pale tops
        green = (b[:, 1] > b[:, 0] + 50) & (b[:, 1] > b[:, 2])    # the palm and bushes
        ghost = (b[:, 2] > b[:, 0] + 30) & (dsky > 30) & ~green   # violet / cyan copies and halos
        sc.append(ghost.sum() / max(1, col.sum()))
    if sc: print(f"{L:8s} lit {len(sc):3d}  ghost/column {n.median(sc):.3f}  (p25 {n.percentile(sc,25):.3f} p75 {n.percentile(sc,75):.3f})")
    else: print(f"{L:8s} lit   0")
