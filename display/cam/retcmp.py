#!/usr/bin/env python3
# retcmp.py label ref ui gray1 gray2: ghost of the UI in the gray fields after a static UI.
# Each gray shot is normalised to the reference's mean, blurred (removes moire), differenced; ghost =
# correlation of the difference with the UI's luma pattern, amp = std of the difference (in % of gray).
import sys, cv2, numpy as np
sys.path.insert(0, __import__("os").path.dirname(__import__("os").path.abspath(__file__))); from odmeasure import screen_box
lab, ref, ui, g1, g2 = sys.argv[1:6]
def load(f, geo):
    i = cv2.imread(f, 0).astype(float); x, y, w, h = geo
    c = i[y + h // 10:y + h * 9 // 10, x + w // 10:x + w * 9 // 10]
    return cv2.GaussianBlur(cv2.resize(c, (c.shape[1] // 4, c.shape[0] // 4)), (0, 0), 3)
geo = screen_box(cv2.imread(ref)); R = load(ref, geo); U = load(ui, geo); U = (U - U.mean()) / U.std()
out = [lab]
for g in (g1, g2):
    G = load(g, geo); D = G / G.mean() - R / R.mean()
    corr = float((D - D.mean()).ravel() @ U.ravel() / (np.linalg.norm(D - D.mean()) * np.linalg.norm(U) + 1e-9))
    out.append(f"corr {corr:+.3f} amp {100 * D.std():.2f}%")
print("  ".join(out), "|", ref, ui, g1, g2)
