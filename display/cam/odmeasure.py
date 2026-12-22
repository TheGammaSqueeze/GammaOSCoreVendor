#!/usr/bin/env python3
# Motion edge metrics for the four box overdrive pattern, from camera frames of the RG DDS top panel.
# Usage: odmeasure.py <dir of frames | clip.mkv> [--label L] [--json out.json] [--crops dir]
#
# Per frame: find the lit screen, the four boxes (saturated blobs), the motion direction (box centre
# change against the neighbouring frame), then per box a median profile across the box's middle rows
# along the motion axis. Each pixel is projected on the box-minus-gray colour vector:
#   s = 0 at the gray field, 1 at the box colour.
# Metrics (panel pixels, the screen's long side = 1200 panel px):
#   trail_w   trailing edge 90% -> 10% width (geometric camera smear included, same for every condition)
#   tail      area of s beyond the trailing 50% crossing (panel px * s): residual box colour (tint)
#   tail_far  same, only beyond 8 panel px past the 10% crossing (the lingering tint)
#   halo_hi / halo_lo  luma above / below the gray level behind the box (fraction of gray luma)
#   lead_w    leading edge 10% -> 90% width
#   lead_def  mean (1 - s) in the first quarter of the box after the leading 90% point (wrong shade band)
import sys, os, glob, json, argparse, subprocess, tempfile
import numpy as np
import cv2

def frames_of(src):
    if os.path.isdir(src):
        return sorted(glob.glob(os.path.join(src, "*.jpg")))
    d = tempfile.mkdtemp(prefix="odm_")
    subprocess.run(["ffmpeg", "-loglevel", "error", "-i", src, "-q:v", "2", f"{d}/f_%04d.jpg"], check=True)
    return sorted(glob.glob(f"{d}/*.jpg"))

def screen_box(img):
    g = cv2.cvtColor(img, cv2.COLOR_BGR2GRAY)
    m = (g > 60).astype(np.uint8)
    n, lab, st, _ = cv2.connectedComponentsWithStats(m)
    i = 1 + np.argmax(st[1:, cv2.CC_STAT_AREA])
    x, y, w, h = st[i, :4]
    return x, y, w, h

def find_boxes(rgb):
    # rgb float 0..255, screen crop. Saturation map.
    mx = rgb.max(2); mn = rgb.min(2)
    sat = (mx - mn) / (mx + 1)
    m = (sat > 0.45).astype(np.uint8)
    m = cv2.morphologyEx(m, cv2.MORPH_OPEN, np.ones((9, 9), np.uint8))
    n, lab, st, cen = cv2.connectedComponentsWithStats(m)
    cand = [(st[i], cen[i]) for i in range(1, n) if st[i, cv2.CC_STAT_AREA] > 0.004 * m.size]
    cand.sort(key=lambda c: -c[0][cv2.CC_STAT_AREA])
    cand = cand[:4]
    return cand

def analyse(files, long_axis_panel=1200):
    recs = []
    prev = None
    geo = None
    for fi, f in enumerate(files):
        img = cv2.imread(f)
        if img is None: continue
        if geo is None:
            geo = screen_box(img)
        x0, y0, w, h = geo
        crop = img[y0 + 8:y0 + h - 8, x0 + 8:x0 + w - 8, ::-1].astype(np.float32)
        H, W = crop.shape[:2]
        # Boxes are stacked along the long screen axis and move along the short one.
        vert_stack = H > W
        if not vert_stack:
            crop = crop.transpose(1, 0, 2); H, W = W, H
        scale = long_axis_panel / H   # panel px per image px
        boxes = find_boxes(crop)
        if len(boxes) < 4:
            prev = None; continue
        boxes.sort(key=lambda c: c[1][1])
        cur = []
        for bi, (st, c) in enumerate(boxes):
            bx, by, bw, bh, _ = st
            rows = crop[by + int(bh * 0.25): by + int(bh * 0.75)]
            prof = np.median(rows, axis=0)   # W x 3
            cur.append((c[0], prof, bx, bw))
        if prev is not None:
            for bi in range(4):
                v = cur[bi][0] - prev[bi][0]
                if abs(v) * scale < 3: continue      # turnaround or stalled frame
                r = edge_metrics(cur[bi][1], cur[bi][2], cur[bi][3], 1 if v > 0 else -1, scale)
                if r:
                    r.update(frame=fi, box=bi, v=v * scale)
                    recs.append(r)
        prev = cur
    return recs

def crossing(s, start, step, level, limit):
    i = start
    while 0 <= i < len(s) and abs(i - start) < limit:
        if s[i] <= level: return i
        i += step
    return None

def edge_metrics(prof, bx, bw, d, scale):
    W = len(prof)
    c = bx + bw / 2.0
    far = np.r_[0:max(1, int(bx - 1.2 * bw)), min(W - 1, int(bx + 2.2 * bw)):W]
    far = far[(far >= 0) & (far < W)]
    if len(far) < 20: return None
    G = np.median(prof[far], axis=0)
    core = prof[int(bx + 0.35 * bw): int(bx + 0.65 * bw)]
    B = np.median(core, axis=0)
    vec = B - G; n2 = float(vec @ vec)
    if n2 < 400: return None
    s = ((prof - G) @ vec) / n2
    s = cv2.GaussianBlur(s.reshape(1, -1).astype(np.float32), (1, 0), 1.5).ravel() if False else s
    ci = int(c)
    lim = int(bw * 1.5)
    # trailing side: walk from centre against the motion direction
    t90 = crossing(s, ci, -d, 0.9, lim); t50 = crossing(s, ci, -d, 0.5, lim); t10 = crossing(s, ci, -d, 0.1, lim)
    l90 = crossing(s, ci, d, 0.9, lim); l10 = crossing(s, ci, d, 0.1, lim)
    if None in (t90, t50, t10, l90, l10): return None
    win = int(60 / scale)
    tail_idx = [t50 - d * k for k in range(1, win)]
    tail_idx = [i for i in tail_idx if 0 <= i < W]
    tail = float(np.clip(s[tail_idx], 0, None).sum() * scale)
    far_start = t10 - d * int(8 / scale)
    fidx = [far_start - d * k for k in range(0, win)]
    fidx = [i for i in fidx if 0 <= i < W]
    tail_far = float(np.clip(s[fidx], 0, None).sum() * scale)
    lum = prof @ np.array([0.299, 0.587, 0.114])
    Lg = float(np.array([0.299, 0.587, 0.114]) @ G)
    hidx = [t10 - d * k for k in range(0, int(30 / scale))]
    hidx = [i for i in hidx if 0 <= i < W]
    halo = (lum[hidx] - Lg) / Lg
    # leading wrong-shade band: first quarter of the box after the leading 90% point
    q = int(bw * 0.25)
    lidx = [l90 - d * k for k in range(0, q)]
    lidx = [i for i in lidx if 0 <= i < W]
    lead_def = float(np.mean(1 - np.clip(s[lidx], 0, 1.2)))
    # per channel residual behind the box (signed, 8-bit camera units, mean over the tail window)
    chan = (prof[tail_idx] - G).mean(axis=0) if tail_idx else np.zeros(3)
    # trailing profile aligned on the 50% crossing, from 40 panel px inside the box to 80 outside,
    # 1 panel px steps: s and the luma deviation (fraction of gray luma)
    xs = np.arange(-40, 81)
    pos = t50 - d * xs / scale
    ap = np.interp(pos, np.arange(W), s).tolist()
    al = np.interp(pos, np.arange(W), (lum - Lg) / Lg).tolist()
    rgbp = [np.interp(pos, np.arange(W), (prof[:, k] - G[k])).tolist() for k in range(3)]
    # leading side the same way, aligned on the leading 50% point (positive = outside, ahead)
    l50 = crossing(s, ci, d, 0.5, lim)
    lpos = (l50 if l50 is not None else l10) + d * xs / scale
    lp = np.interp(lpos, np.arange(W), s).tolist()
    ll = np.interp(lpos, np.arange(W), (lum - Lg) / Lg).tolist()
    # leading side in absolute camera RGB too (positive = ahead of the box, in the field)
    lrgbp = [np.interp(lpos, np.arange(W), prof[:, k]).tolist() for k in range(3)]
    return dict(aprof=ap, aluma=al, argb=rgbp, lprof=lp, lluma=ll, lrgb=lrgbp,
                field_rgb=[float(v) for v in G], box_rgb=[float(v) for v in B], trail_w=abs(t90 - t10) * scale, tail=tail, tail_far=tail_far,
                halo_hi=float(halo.max()), halo_lo=float(halo.min()),
                lead_w=abs(l90 - l10) * scale, lead_def=lead_def,
                dR=float(chan[0]), dG=float(chan[1]), dB=float(chan[2]))

KEYS = ["trail_w", "tail", "tail_far", "halo_hi", "halo_lo", "lead_w", "lead_def"]

def summarise(recs):
    out = {}
    for b in range(4):
        rr = [r for r in recs if r["box"] == b]
        if not rr: continue
        out[b] = {k: float(np.median([r[k] for r in rr])) for k in KEYS}
        out[b]["n"] = len(rr)
    out["all"] = {k: float(np.median([r[k] for r in recs])) for k in KEYS} if recs else {}
    out["all"]["n"] = len(recs)
    return out

if __name__ == "__main__":
    ap = argparse.ArgumentParser()
    ap.add_argument("src"); ap.add_argument("--label", default="")
    ap.add_argument("--json")
    a = ap.parse_args()
    recs = analyse(frames_of(a.src))
    s = summarise(recs)
    names = {0: "red", 1: "green", 2: "blue", 3: "yellow", "all": "ALL"}
    print(f"== {a.label} ({a.src})")
    print("box     n  " + " ".join(f"{k:>9}" for k in KEYS))
    for b, v in s.items():
        print(f"{names[b]:6} {v['n']:3d}  " + " ".join(f"{v[k]:9.3f}" for k in KEYS))
    if a.json:
        json.dump(dict(label=a.label, src=a.src, summary={str(k): v for k, v in s.items()}, recs=recs), open(a.json, "w"))
