#!/usr/bin/env python3
# chan.py run.json ... : per channel normalised ghost, rising channels (box 0 -> gray) and falling
# channels (box 255 -> gray) separately. r1/r2 = residual fraction 3..10 / 11..18 px behind
# (positive = still on the box side, negative = overshot past the gray).
import sys, json, numpy as np
xs = np.arange(-40, 81)
def seg(a, lo, hi): return a[(xs >= lo) & (xs <= hi)].mean()
print(f"{'label':40} {'RISE r1':>8} {'r2':>7} {'FALL f1':>8} {'f2':>7}   per box/chan r1")
for f in sys.argv[1:]:
    r = json.load(open(f)); rise1 = []; rise2 = []; fall1 = []; fall2 = []; det = []
    for b in range(4):
        rr = [x for x in r["recs"] if x["box"] == b and "argb" in x]
        if not rr: continue
        A = np.median([x["argb"] for x in rr], 0)  # 3 x 121
        for k in range(3):
            amp = A[k][xs <= -30].mean() - A[k][xs >= 60].mean()
            if abs(amp) < 40: continue
            n = (A[k] - A[k][xs >= 60].mean()) / amp
            a1, a2 = seg(n, 3, 10), seg(n, 11, 18)
            (rise1 if amp < 0 else fall1).append(a1); (rise2 if amp < 0 else fall2).append(a2)
            det.append(f"{'rgby'[b]}{'RGB'[k]}{'+' if amp<0 else '-'}{a1:+.2f}")
    print(f"{r['label'][:40]:40} {np.mean(rise1):8.3f} {np.mean(rise2):7.3f} {np.mean(fall1):8.3f} {np.mean(fall2):7.3f}   " + " ".join(det))
