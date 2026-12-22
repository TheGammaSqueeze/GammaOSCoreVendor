#!/usr/bin/env python3
# Four box pattern metrics under BFI: odmeasure's edge analysis on frames where only part of the
# screen is lit (the camera's rolling shutter meets the strobe). Record at 25 fps so the dark band
# drifts through the screen (0.4 panel frame per capture) and every box has lit captures.
#   - the screen is found on the brightest of the first frames, not the first one;
#   - a box is named by its height on the screen (red, green, blue, yellow from the top), so a
#     capture with one lit box still counts;
#   - a box is scored only when the field beside it is lit: field luma >= 0.8 x that box's 90th
#     percentile over the clip.
# Usage: odstrobe.py <frames dir | clip> --label L --json out.json   (chan.py reads the json)
import sys, os, json, argparse
import numpy as np, cv2
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from odmeasure import frames_of, edge_metrics

LUMA = np.array([0.299, 0.587, 0.114])

def screen_geo(files):
    acc = None
    for f in files[:24]:
        g = cv2.cvtColor(cv2.imread(f), cv2.COLOR_BGR2GRAY)
        acc = g if acc is None else np.maximum(acc, g)
    # The lit screen fills most of the picture, so the median is the field's level: the cut sits at
    # half of it (a dim exposure with a dark field stays above the black surround), 60 at most.
    cut = min(60.0, max(12.0, 0.5 * float(np.median(acc))))
    m = (acc > cut).astype(np.uint8)
    n, lab, st, _ = cv2.connectedComponentsWithStats(m)
    i = 1 + np.argmax(st[1:, cv2.CC_STAT_AREA])
    return st[i, :4]

# The box colours, in chan.py's order (red, green, blue, yellow).
BOX_RGB = np.array([[255, 0, 0], [0, 255, 0], [0, 0, 255], [255, 255, 0]], np.float32)

def boxes_by_slot(rgb):
    # Box pixels: far from the field colour (the frame's median, the field covers most of it), so
    # a saturated field such as the Green Hill sky is not taken for a box. Each blob is named by
    # its own colour, not its position: the pattern's stacking order depends on the path drawing it.
    field = np.median(rgb.reshape(-1, 3), 0)
    d = np.abs(rgb - field).max(2)
    m = ((d > 60) & (rgb.max(2) > 60)).astype(np.uint8)
    m = cv2.morphologyEx(m, cv2.MORPH_OPEN, np.ones((9, 9), np.uint8))
    n, lab, st, cen = cv2.connectedComponentsWithStats(m)
    out = {}
    for i in range(1, n):
        if st[i, cv2.CC_STAT_AREA] < 0.004 * m.size: continue
        bx, by, bw, bh, _ = st[i]
        if not 0.6 < bw / bh < 1.8: continue   # a box (stretched while moving), not a screen edge strip
        core = rgb[by + bh // 4: by + 3 * bh // 4, bx + bw // 4: bx + 3 * bw // 4].reshape(-1, 3)
        c = np.median(core, 0); c = c / (c.max() + 1) * 255
        b = int(np.argmin(((BOX_RGB - c) ** 2).sum(1)))
        if b not in out or st[i, cv2.CC_STAT_AREA] > out[b][0][4]:
            out[b] = (st[i], cen[i])
    return out

STACK_X = False

def analyse(files, long_axis_panel=1200):
    # The boxes are stacked along the panel's long side; the camera may show it either way.
    global STACK_X
    x0, y0, w, h = screen_geo(files)
    STACK_X = False
    img = cv2.imread(files[len(files) // 2])[y0:y0 + h, x0:x0 + w, ::-1].astype(np.float32)
    bx = boxes_by_slot(img); bxt = boxes_by_slot(img.transpose(1, 0, 2))
    STACK_X = len(bxt) > len(bx)
    recs = []; prev = {}
    for fi, f in enumerate(files):
        img = cv2.imread(f)
        if img is None: continue
        crop = img[y0 + 8:y0 + h - 8, x0 + 8:x0 + w - 8, ::-1].astype(np.float32)
        if STACK_X: crop = crop.transpose(1, 0, 2)   # boxes stacked along x: make them stack along y
        H, W = crop.shape[:2]; scale = long_axis_panel / H
        cur = {}
        for b, (st, c) in boxes_by_slot(crop).items():
            bx, by, bw, bh, _ = st
            rows = crop[by + int(bh * 0.25): by + int(bh * 0.75)]
            prof = np.median(rows, axis=0)
            far = np.r_[0:max(1, int(bx - 1.2 * bw)), min(W - 1, int(bx + 2.2 * bw)):W]
            fl = float(np.median(prof[far], axis=0) @ LUMA) if len(far) > 20 else 0.0
            cur[b] = (c[0], prof, bx, bw, fl)
        for b, v in cur.items():
            if b not in prev: continue
            mv = v[0] - prev[b][0]
            if abs(mv) * scale < 3: continue
            r = edge_metrics(v[1], v[2], v[3], 1 if mv > 0 else -1, scale)
            if r:
                r.update(frame=fi, box=b, v=mv * scale, field=v[4]); recs.append(r)
        prev = cur
    # lit gate per box
    keep = []
    for b in range(4):
        rr = [r for r in recs if r["box"] == b]
        if not rr: continue
        lim = 0.8 * np.percentile([r["field"] for r in rr], 90)
        keep += [r for r in rr if r["field"] >= lim]
    return keep

if __name__ == "__main__":
    ap = argparse.ArgumentParser(); ap.add_argument("src"); ap.add_argument("--label", default=""); ap.add_argument("--json")
    a = ap.parse_args()
    recs = analyse(frames_of(a.src))
    print(f"{a.label}: lit records per box " + " ".join(f"{'rgby'[b]}{sum(1 for r in recs if r['box']==b)}" for b in range(4)))
    if a.json: json.dump(dict(label=a.label, src=a.src, recs=recs), open(a.json, "w"))
