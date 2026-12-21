#!/usr/bin/env python3
# flicker.py <clip dir> : flat field flicker. Per frame the screen's mean per image row (the camera's
# rolling-shutter readout axis), detrended by the median over all frames (removes the static vignette
# and moire), then: band = mean std of the residual along rows (rolling-shutter banding from a panel
# flicker), fstd = std of the frame means (frame-to-frame beat), mean = overall luma.
import sys, glob, cv2, numpy as np
sys.path.insert(0, __import__("os").path.dirname(__import__("os").path.abspath(__file__))); from odmeasure import screen_box
fs = sorted(glob.glob(sys.argv[1] + "/*.jpg")); geo = None; P = []; M = []
for f in fs:
    i = cv2.imread(f)
    if i is None or i.shape[1] != 3840: continue
    if geo is None: geo = screen_box(i)
    x, y, w, h = geo
    c = cv2.cvtColor(i[y + h // 10:y + h * 9 // 10, x + w // 10:x + w * 9 // 10], cv2.COLOR_BGR2GRAY).astype(float)
    P.append(c.mean(1)); M.append(c.mean())
P = np.array(P); med = np.median(P, 0); R = P - med
R = R - np.array([np.convolve(r, np.ones(301) / 301, mode="same") for r in R]) * 0  # keep low freq bands
print(f"{sys.argv[1]} n={len(M)} mean={np.mean(M):.1f} band={R.std(1).mean():.2f} fstd={np.std(M):.2f}")
