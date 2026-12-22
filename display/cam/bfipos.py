#!/usr/bin/env python3
# bfipos.py <flat dir> <moving dir> [label]: what the strobe lights, across the screen's width.
#
# Captures at 1/8000 s and 25 fps with BFI on. <flat dir>: a flat field of the box colour;
# <moving dir>: four boxes of that colour sweeping over a field of another level. The camera's
# rolling shutter meets the strobe, so only a band of rows is lit in each frame and it drifts
# through the screen from frame to frame: a box is read in the frames where its rows are lit,
# and over the clip those frames fall all through the lit window, as the eye adds them up.
#
# The panel writes its rows one after the other through the refresh, along the screen's width as
# the viewer holds the console, while the backlight lights all of them at once. Rows written long
# before the flash show the new frame settled; rows written during or just before it show the old
# frame, or the change half way. So the error depends on WHERE on the screen the box is, and the
# place of the worst strip moves with the strobe's timing. Printed per strip of the width:
#   lead  = the bands inside the box's leading edge (1 - s: what is missing of the box level)
#   trail = the bands behind it (s: what is left of the box level), b0 the newest refresh.
# A whole band at 1 on both sides is the picture one refresh behind (harmless); values between
# are the old and the new picture lit together: the double image.
import sys, glob, os, json, numpy as np, cv2
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from odstrobe import screen_geo

PW, PH, SIDE, GAP = 1200.0, 720.0, 120.0, 48.0
STEP = 984.0 * 2 / 1500.0 * (1000.0 / 60.0)
LUT = np.array([((v / 255.0 + 0.055) / 1.055) ** 2.4 if v > 10 else v / 255.0 / 12.92 for v in range(256)], np.float32)
W3 = np.array([0.0722, 0.7152, 0.2126], np.float32)
XS = np.arange(0.5, 88.0)
NB = 6

def profiles(files, geo):
    x0, y0, w, h = geo
    out = []
    for f in files:
        img = cv2.imread(f)
        if img is None: continue
        lin = LUT[img[y0:y0 + h, x0:x0 + w]] @ W3
        fr = []
        for b in range(4):
            top = (GAP + b * (SIDE + GAP)) / PH * h
            rows = lin[int(top + 0.3 * SIDE / PH * h): int(top + 0.7 * SIDE / PH * h)]
            # lit all through these rows, or not counted: the darkest and the brightest row agree
            rl = np.median(rows, axis=1)
            fr.append((np.convolve(np.median(rows, axis=0), np.ones(3) / 3, mode="same"), float(rl.min()), float(rl.max())))
        out.append(fr)
    return out

def lit_field(pr, b):
    lv = np.array([p[b][1] for p in pr]); top = np.percentile(lv, 97)
    keep = [i for i, p in enumerate(pr) if p[b][1] > 0.85 * top and p[b][2] < 1.15 * top]
    return keep, top

def run(flat, moving):
    ff = sorted(glob.glob(flat + "/f_*.jpg")); mf = sorted(glob.glob(moving + "/f_*.jpg"))
    acc = None
    for f in ff[:40]:
        g = cv2.cvtColor(cv2.imread(f), cv2.COLOR_BGR2GRAY)
        acc = g if acc is None else np.maximum(acc, g)
    m = (acc > 0.4 * np.median(acc)).astype(np.uint8)
    n, lab, st, _ = cv2.connectedComponentsWithStats(m)
    geo = [int(v) for v in st[1 + np.argmax(st[1:, cv2.CC_STAT_AREA]), :4]]
    # A short flash against 25 fps leaves rows that are never lit in a clip, and the screen is not
    # found whole: then the place found in an earlier capture is used ($BFIPOS_GEO keeps it).
    gf = os.environ.get("BFIPOS_GEO", "/dev/shm/bfipos_geo.json")
    whole = 0.25 * acc.size < geo[2] * geo[3] < 0.9 * acc.size and 1.4 < geo[2] / max(1, geo[3]) < 1.9
    if whole: json.dump(geo, open(gf, "w"))
    elif os.path.exists(gf): geo = json.load(open(gf))
    else: sys.exit("screen not found and no earlier place kept: capture once at the 50% level first")
    k = geo[2] / PW; bw = int(SIDE * k)
    pf = profiles(ff, geo); pm = profiles(mf, geo)
    res = {}; lit_share = []
    for b in range(4):
        kf, _ = lit_field(pf, b); km, _ = lit_field(pm, b)
        lit_share.append(len(km) / max(1, len(pm)))
        if len(kf) < 5 or len(km) < 10: continue
        box = np.median([pf[i][b][0] for i in kf], axis=0)
        fld = np.median([pm[i][b][0] for i in km], axis=0)
        lvl = box - fld
        if abs(float(np.median(lvl))) < 0.003: continue
        lvl = np.where(np.abs(lvl) < 1e-4, 1e-4 * np.sign(np.median(lvl)), lvl)
        for i in km:
            if i == 0: continue
            s = (pm[i][b][0] - fld) / lvl
            cs = np.concatenate([[0], np.cumsum(s)]); win = cs[bw:] - cs[:-bw]
            c = int(np.argmax(win)) + bw / 2.0
            # direction from the frame before, lit or not is no matter for a rough place: the box
            # is not visible in a dark frame, so use the triangle's slope from lit neighbours
            j = i - 1
            while j >= 0 and j not in km_set(km): j -= 1
            if j < 0 or i - j > 6: continue
            sp = (pm[j][b][0] - fld) / lvl
            cs2 = np.concatenate([[0], np.cumsum(sp)]); w2 = cs2[bw:] - cs2[:-bw]
            mv = (c - (int(np.argmax(w2)) + bw / 2.0)) / k / (i - j)
            if not 25 < abs(mv) < 75: continue
            dr = 1 if mv > 0 else -1
            start = int(c + dr * (bw / 2.0 + 60 * k)); q = start; hit = None
            if not 3 <= start < len(s) - 3: continue
            while abs(q - start) < 130 * k:
                if s[q] > 0.12 and s[q - dr] > 0.12 and s[q - 2 * dr] > 0.12: hit = q; break
                q -= dr
            if hit is None: continue
            lead = hit + 0.5 * dr; trail = lead - dr * SIDE * k
            tp = trail - dr * XS * k; lp = lead - dr * XS * k
            if min(tp.min(), lp.min()) < 2 or max(tp.max(), lp.max()) > len(s) - 3: continue
            idx = np.arange(len(s))
            pos = (lead - dr * SIDE * k / 2.0) / k                      # box centre, panel px
            key = (min(NB - 1, int(pos / PW * NB)), dr)
            res.setdefault(key, ([], []))
            res[key][0].append(1.0 - np.interp(lp, idx, s)); res[key][1].append(np.interp(tp, idx, s))
    return res, lit_share

_kms = {}
def km_set(km):
    t = id(km)
    if t not in _kms: _kms[t] = set(km)
    return _kms[t]

def bands(v):
    return [float(v[(XS >= q * STEP) & (XS < (q + 1) * STEP)].mean()) for q in range(4)]

if __name__ == "__main__":
    flat, moving = sys.argv[1], sys.argv[2]; label = sys.argv[3] if len(sys.argv) > 3 else ""
    res, lit = run(flat, moving)
    print(f"{label} lit share of the frames per box row: " + " ".join(f"{v:.2f}" for v in lit))
    print(f"{label} strip of the width (0 = the camera's left) | n | lead b0 b1 b2 | trail b0 b1 b2 | worst mix")
    out = {}; tot = []
    for bi in range(NB):
        L = []; T = []
        for dr in (1, -1):
            if (bi, dr) in res: L += res[(bi, dr)][0]; T += res[(bi, dr)][1]
        if len(L) < 6: print(f"{label}   strip {bi}: too few lit captures ({len(L)})"); continue
        lb = bands(np.mean(L, 0)); tb = bands(np.mean(T, 0))
        # mix: how far a band is from being wholly the old or wholly the new picture
        mix = max(min(abs(v), abs(1 - v)) for v in lb[:2] + tb[:2])
        late = abs(tb[1]) + abs(tb[2]) + abs(lb[1]) + abs(lb[2])
        tot.append((mix, late))
        out[bi] = dict(n=len(L), lead=lb, trail=tb, mix=mix)
        print(f"{label}   strip {bi} | {len(L):3d} | {lb[0]:+.2f} {lb[1]:+.2f} {lb[2]:+.2f} | {tb[0]:+.2f} {tb[1]:+.2f} {tb[2]:+.2f} | {mix:.2f}")
    if tot:
        print(f"{label} MEAN mix {np.mean([t[0] for t in tot]):.3f}  worst strip {max(t[0] for t in tot):.2f}  mean late {np.mean([t[1] for t in tot]):.3f}")
    if len(sys.argv) > 4: json.dump(out, open(sys.argv[4], "w"))
