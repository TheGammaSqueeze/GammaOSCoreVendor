#!/usr/bin/env python3
# g2gall.py <run dir> [label]: the gray to gray matrix from g2gmatrix.sh's five captures
# (<run dir>/f<level>/f_*.jpg, field <level>, the four other levels as boxes).
#
# A 1/8000 s frame freezes the panel: behind the box lies one band per refresh the box has moved
# on (each a pixel that many refreshes into its change back to the field), and inside its leading
# edge one band per refresh of the change to the box level. 25 fps against the panel's 60 Hz lands
# on five moments within the refresh, so the mean over the clip covers the refresh evenly.
# Here every level is known from the capture where it is the field, read on the same rows the box
# sweeps, so nothing is estimated from the box itself (a box 120 px wide is less than six refreshes
# long, a slow rise leaves little of it at its final level).
#   s = 0 at the field, 1 at the box level (camera luma made linear)
#   error of a step = the sum over the first four bands of what is missing, in refreshes:
#   0 for a panel that switches at once, about 0.5 for one that just makes it within a refresh,
#   negative where it overshoots. "abs" sums magnitudes, so overshoot counts against the step.
import sys, glob, os, json, numpy as np, cv2
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from odstrobe import screen_geo

LEVELS = [int(v) for v in os.environ.get("G2G_LEVELS", "0 64 128 192 255").split()]   # five gray levels
PW, PH, SIDE, GAP = 1200.0, 720.0, 120.0, 48.0
STEP = 984.0 * 2 / 1500.0 * (1000.0 / 60.0)
LUT = np.array([((v / 255.0 + 0.055) / 1.055) ** 2.4 if v > 10 else v / 255.0 / 12.92 for v in range(256)], np.float32)
W3 = np.array([0.0722, 0.7152, 0.2126], np.float32)
XS = np.arange(0.5, 110.0)
OFFS = [0.0] * 4

def profiles(files, geo):
    x0, y0, w, h = geo
    for f in files:
        img = cv2.imread(f)
        if img is None: continue
        lin = LUT[img[y0:y0 + h, x0:x0 + w]] @ W3
        out = []
        for b in range(4):
            top = (GAP + b * (SIDE + GAP)) / PH * h
            rows = lin[int(top + 0.25 * SIDE / PH * h): int(top + 0.75 * SIDE / PH * h)]
            out.append(np.convolve(np.median(rows, axis=0), np.ones(3) / 3, mode="same"))
        yield out

def run(d):
    files = {L: sorted(glob.glob(f"{d}/f{L}/f_*.jpg")) for L in LEVELS}
    geo = [int(v) for v in screen_geo(files[max(LEVELS)])]
    k = geo[2] / PW; bw = int(SIDE * k)
    prof = {L: list(profiles(files[L], geo)) for L in LEVELS}
    # the camera's value of every level on every box row
    # per place along the row: the screen is far from even in the camera (it reads a third darker
    # toward the ends), and a box covers any one place in a tenth of the frames, so the median
    # over the clip is the bare field there
    F = {L: [np.median([p[b] for p in prof[L]], axis=0) for b in range(4)] for L in LEVELS}
    res = {}
    for L in sorted(LEVELS, reverse=True):
        others = [x for x in LEVELS if x != L]
        # the boxes may be stacked either way up in the camera's picture: take the order whose
        # top box sits nearer the level seen there
        p0 = prof[L][len(prof[L]) // 2][0]; d0 = p0 - F[L][0]
        q = int(np.argmax(np.abs(np.convolve(d0, np.ones(bw // 2) / (bw // 2), mode="same"))))
        ext = float(d0[q])
        order = others if abs(F[others[0]][0][q] - F[L][0][q] - ext) < abs(F[others[3]][0][q] - F[L][0][q] - ext) else others[::-1]
        # First the leading edge of every box in every frame: the outermost place off the field.
        prev = [None] * 4; frames = []
        for p in prof[L]:
            fr = [None] * 4
            for b in range(4):
                pr = p[b]; lvl = F[order[b]][b] - F[L][b]
                if abs(float(np.median(lvl))) < 0.003: continue
                lvl = np.where(np.abs(lvl) < 1e-4, 1e-4 * np.sign(np.median(lvl)), lvl)
                s = (pr - F[L][b]) / lvl
                cs = np.concatenate([[0], np.cumsum(s)]); win = cs[bw:] - cs[:-bw]
                c = int(np.argmax(win)) + bw / 2.0
                pc, prev[b] = prev[b], c
                if pc is None: continue
                mv = (c - pc) / k
                if not 25 < abs(mv) < 75: continue
                dr = 1 if mv > 0 else -1
                start = int(c + dr * (bw / 2.0 + 60 * k)); j = start; hit = None
                if not 3 <= start < len(s) - 3: continue
                while abs(j - start) < 130 * k:
                    if s[j] > 0.12 and s[j - dr] > 0.12 and s[j - 2 * dr] > 0.12: hit = j; break
                    j -= dr
                if hit is not None: fr[b] = (s, dr, hit + 0.5 * dr)
            frames.append(fr)
        if L == max(LEVELS):
            # Every box falls from the bright field here, fast and plain to see: the small offsets
            # between the rows (the camera is not perfectly square to the panel) come from this capture.
            off = [0.0] * 4
            for b in range(1, 4):
                dd = [fr[b][2] - fr[0][2] for fr in frames if fr[0] and fr[b] and fr[0][1] == fr[b][1]]
                off[b] = float(np.median(dd)) if len(dd) >= 8 else 0.0
            OFFS[:] = off
        # The four boxes sit at one place along the row. A slow step's first band is too faint to
        # see, which puts its edge a refresh late (always inward), so the outermost of the four
        # is the edge of all.
        acc = {b: ([], []) for b in range(4)}
        for fr in frames:
            ok = [b for b in range(4) if fr[b]]
            if not ok: continue
            dr = fr[ok[0]][1]
            if any(fr[b][1] != dr for b in ok): continue
            base = max(dr * (fr[b][2] - OFFS[b]) for b in ok) * dr
            for b in ok:
                s = fr[b][0]; lead = base + OFFS[b]; trail = lead - dr * SIDE * k
                idx = np.arange(len(s))
                tp = trail - dr * XS * k; lp = lead - dr * XS * k
                if min(tp.min(), lp.min()) < 2 or max(tp.max(), lp.max()) > len(s) - 3: continue
                acc[b][0].append(1.0 - np.interp(lp, idx, s)); acc[b][1].append(np.interp(tp, idx, s))
        for b in range(4):
            if len(acc[b][0]) < 8: continue
            m = XS < 4 * STEP
            for kind, v, a, z in (("lead", np.mean(acc[b][0], 0), L, order[b]), ("trail", np.mean(acc[b][1], 0), order[b], L)):
                band = [float(v[(XS >= q * STEP) & (XS < (q + 1) * STEP)].mean()) for q in range(4)]
                res[f"{a}>{z}:{kind}"] = dict(n=len(acc[b][0]), band=band, err=float(v[m].sum() / STEP), abs=float(np.abs(v[m]).sum() / STEP))
    return res, F

def show(res, label=""):
    for kind in ("lead", "trail"):
        print(f"{label} {kind}: error in refreshes, rows = from, columns = to (first band in brackets)")
        print("        " + "".join(f"{z:>14}" for z in LEVELS))
        for a in LEVELS:
            row = ""
            for z in LEVELS:
                r = res.get(f"{a}>{z}:{kind}")
                row += f"{'':>14}" if r is None else f"  {r['err']:+5.2f} ({r['band'][0]:+.2f})"
            print(f"  {a:>4}  " + row)
    # The trail side is the one to judge by: it settles on the field of its own frame, where the
    # lead side settles on a box level read in another capture (off by the camera's flare).
    t = {q: r for q, r in res.items() if q.endswith(":trail")}
    late = [sum(abs(x) for x in r["band"][1:]) for r in t.values()]
    sgn = [sum(r["band"][1:]) for r in t.values()]
    print(f"{label} TRAIL after the first refresh: mean |error| {np.mean(late):.3f}, worst left {max(sgn):+.2f}, "
          f"worst overshoot {min(sgn):+.2f}; first refresh mean {np.mean([r['band'][0] for r in t.values()]):.3f}")
    v = [r["abs"] for r in res.values()]
    up = [r["abs"] for q, r in res.items() if int(q.split('>')[0]) < int(q.split('>')[1].split(':')[0])]
    dn = [r["abs"] for q, r in res.items() if int(q.split('>')[0]) > int(q.split('>')[1].split(':')[0])]
    print(f"{label} MEAN abs error {np.mean(v):.3f} (rises {np.mean(up):.3f}, falls {np.mean(dn):.3f}, worst {max(v):.2f}) over {len(v)} steps")

if __name__ == "__main__":
    d = sys.argv[1]; label = sys.argv[2] if len(sys.argv) > 2 else os.path.basename(d.rstrip("/"))
    res, F = run(d)
    json.dump(dict(res=res, levels={str(a): [float(np.median(v)) for v in b] for a, b in F.items()}), open(d + "/g2g.json", "w"))
    print(label, "camera levels (top row):", " ".join(f"{L}={float(np.median(F[L][0])):.3f}" for L in LEVELS))
    show(res, label)
