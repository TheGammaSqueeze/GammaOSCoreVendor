# RG DDS top panel motion calibration (2026-12-21)

Camera calibrated overdrive, BFI check and live NV3051F register experiments on the TOP panel
(adb 6d86ffd), following the KPA method (`/work/kpa/BFI_AND_OVERDRIVE.md` 6, 7, 8, 9.4).

## Result in one paragraph

The KPA profile is far too weak for this glass: it barely moves the trail (mean first-frame ghost
0.20 off, 0.18 KPA). Rises from black to a mid level need about twice the KPA cap, and the falls
from full scale to a mid level are the slow side and need a large falling cap. The new top profile
**`6,2,22,20,2,6,16,0`** (kuphi, kuplo, gam, kdn, thr, capup, capdn, head) at **strength 100**
cuts the first-frame ghost from about 0.20 to 0.01 to 0.03 on the four box pattern and removes the
second and third ghost copies, with no visible halo. It is baked into the vendor conf and flashed.
No panel register shortens the transition once overdrive is on; panel drive stays stock.

## Measurement method

Tools in `/work/rgdds/cam/`:

| File | What it does |
|---|---|
| `odmeasure.py` | per frame of a 4K 30 fps clip: finds the screen and the four boxes, the motion direction from the box centre change against the previous frame, a median profile across the middle rows of each box along the motion axis, projected on the box-minus-gray colour (s = 1 box colour, 0 gray). Stores the trailing and leading profiles aligned on the 50% point in panel pixels, per channel residuals, trail width, tail area, halo, leading-edge deficit |
| `chan.py` | per channel normalised residual behind the box, split into RISING channels (box 0 back to the field) and FALLING channels (box 255 back to the field). r1/f1 = 3..10 panel px behind (the previous panel frame: the boxes move 8 px a frame), r2/f2 = 11..18 px (two frames back). Positive = still on the box side (trail/tint), negative = overshot past the field (halo of the complementary colour) |
| `ghost.py` | the same on the box-colour projection, per box, plus luma fringe and leading smear |
| `odrun.sh`, `sweep.sh` | set live knobs, check awake and backlight, record a 3 to 5 s 4K clip, measure |
| `regsweep.sh`, `nvreg.sh` (device: `/data/local/tmp/nvreg.sh`) | live NV3051F register writes on the top panel, measure, write the stock byte back |
| `retention.sh`, `retcmp.py`, `flicker.py`, `ratio.py`, `crops.py`, `plotcmp.py` | retention, flicker, gray level, visual crops, profile plots |
| `keepawake.sh` | R3 on the pad node every 40 s (the home sleeps after 120 s) |

Why it works with this camera: the Osmo's exposure turned out to be shorter than one panel frame
(the leading edge of every box is a single sharp step), so each frame freezes the panel and the
trailing edge shows the panel's own staircase of ghosts at the previous box positions (8 px per
frame): about 0.2 of the box colour one frame back, 0.05 two frames back, 0.01 three back. That
staircase is the LC response, not camera smear. Every condition is ~120 frames x 4 boxes; medians.

Noise: repeated identical conditions vary by about +-0.02 on rising and +-0.04 on falling
residuals. Every decision below was repeated in shuffled order (placebo control, KPA 7.4).

## Validation (tool sees overdrive)

Baseline (overdrive gains 0) against the KPA profile, alternated: KPA lowered the mean first-frame
ghost by only 0.01 to 0.03, consistently on the red box (rising G/B channels), within noise for the
others. Larger caps then produced unmistakable changes, including overshoot (negative residuals)
at caps of 10 and more, so the tool clearly resolves the correction; the KPA profile is simply too
weak here.

## Overdrive sweeps (strength 100, field gray 128 unless noted)

Cap sweep (`runs/cap1`), mean of rising / falling channels, first frame back:

| Knobs | RISE r1 | FALL f1 |
|---|---|---|
| off `0,0,16,0,2,3,2,0` | 0.18 | 0.35 |
| KPA `8,2,22,6,2,3,2,0` | 0.15 | 0.41 |
| `16,4,22,12,2,6,6,0` | 0.01 | 0.48 |
| `16,4,22,12,2,10,10,0` | -0.27 (overshoot) | 0.38 |
| `24,6,22,16,2,16,16,0` | -0.65 | 0.39 |

Rises are fixed by capup 6; capup 10 already overshoots into a complementary halo. Falls barely
moved with these gains, so the falling side was swept separately (`runs/fall1`, capup 6):

| kdn / capdn | FALL f1 | f2 | mean box ghost g1 |
|---|---|---|---|
| off | 0.34 | 0.13 | 0.21 |
| 6 / 2 | 0.49 | 0.18 | 0.15 |
| 12 / 6 | 0.41 | 0.14 | 0.12 |
| 16 / 10 | 0.29 | 0.10 | 0.07 |
| 24 / 16 | 0.05 | 0.02 | 0.005 |
| 31 / 31 | 0.05 | 0.02 | 0.01 |

The falling side needs the full swing (a fall 255 -> 128 has to be driven to about 0 for one
frame); capdn 16 is enough, more gives nothing. (Weak falling drive reads WORSE than off on the
falling channel: the rising channels of the same box are corrected and the falling one is left
behind, which shows as a stronger residual of that one channel.)

Level dependence (fields 64 and 192, `runs/f64`, `runs/f192`, `runs/cd_*`):

- rising gain: kuphi 8 overshoots a 0 -> 64 rise (r1 -0.05), kuphi 6 is exact (0.00); at 0 -> 128
  and 0 -> 192 the cap 6 limits both the same. capup 8 overshoots 0 -> 192 (-0.12 to -0.14).
  So kuphi 6, capup 6.
- falling to a dark level (255 -> 64): no setting helps (0.22 off, 0.25 to 0.26 with any capdn
  6..16, kdn 12..24). The target sits near the rail; overdrive cannot go below 0. Not harmful in
  a visible way, slightly higher residual.
- falling 255 -> 192 (small step): kdn 24 slightly overshoots; kdn 20 chosen (same at 128, since
  the cap clamps there, gentler on small falls).
- head 1: no gain on the trail (mean g1 0.03 vs 0.01..0.03), the KPA found it washes out games;
  stays 0.

Final shuffled A/B (`runs/final`):

| Run | RISE r1 | FALL f1 | mean box ghost g1 | g2 |
|---|---|---|---|---|
| fin `6,2,22,20,2,6,16,0` | 0.002 | 0.094 | 0.030 | -0.002 |
| off | 0.179 | 0.322 | 0.197 | 0.051 |
| KPA | 0.130 | 0.386 | 0.182 | 0.049 |
| fin | 0.000 | 0.089 | 0.028 | -0.002 |
| KPA | 0.128 | 0.398 | 0.189 | 0.049 |
| off | 0.184 | 0.336 | 0.203 | 0.053 |
| fin | -0.004 | 0.037 | 0.008 | -0.001 |
| head 1 | 0.038 | -0.069 | -0.010 | -0.014 |

The trail is reduced to about a seventh of the baseline; the second-frame ghost is gone. Luma fringe
behind the box stays within +-0.03 of the field (no bright or dark halo above noise).

Visual check (KPA 7.2 questions), crops: `/work/rgdds/cam/runs/final/crops_off_kpa_fin.png`
(rows: off, KPA, fin, off, fin; boxes red, green, blue, yellow).
1. Trail: off shows two to three stacked pale copies behind every box (clearest on yellow and
   blue); KPA the same, slightly fainter on red; fin a single faint edge line.
2. Halo: none visible with fin; capup 10+ runs showed a clear complementary (cyan/magenta) halo.
3. Tint / wrong shade: the pale box tint behind the boxes is gone with fin. A thin dark line at the
   leading edge of saturated boxes remains (rail transitions, the KPA head case), unchanged by fin.

Before / after crops for the record: `/work/rgdds/cam/runs/final/crops_off_kpa_fin.png`;
profile plots: `/work/rgdds/cam/runs/val/cmp.png` (off vs KPA, shows how little KPA does).

## BFI with the best profile (`runs/bfi`)

| BFI | fin: RISE r1 / FALL f1 / g1 | off: RISE r1 / FALL f1 / g1 |
|---|---|---|
| 0 | 0.001 / 0.051 / 0.012 | 0.176 / 0.325 / 0.189 |
| 25 | 0.005 / 0.093 / 0.046 | 0.166 / 0.242 / 0.204 |
| 50 | -0.024 / 0.071 / 0.037 | 0.152 / 0.248 / 0.196 |
| 75 | 0.063 / 0.070 / 0.096 | 0.195 / 0.221 / 0.228 |

Read with care (KPA 7.3): the camera's short exposure freezes each frame, so it does not show the
sample-and-hold blur that BFI removes for the eye; it only shows the LC ghosts. Under BFI the
rolling shutter adds banding and the white LED's phosphor tints the field cyan/orange from frame
to frame (crops: `/work/rgdds/cam/runs/bfi/crops_bfi.png`). With that caveat: the overdrive keeps
working under BFI 25 and 50 (ghost 0.04 vs 0.20 without overdrive); at 75 the rising channels read
less corrected (0.06), probably because the short lit window samples the transition at a
different point; still far better than no overdrive. BFI 50 + this profile is a good pairing.
The overdrive profile does not need to change with BFI.

## Panel register experiments (live, top panel only)

### Path

`/sys/kernel/debug/dri/0/DSI-1/tx_cmd` (debugfs is mounted on this build) is the msm_drm
connector command node; DSI-1 = crtc-0 = DSI ctrl 0 = the top panel (confirmed by
`cmd_dma_stats` of `qcom,mdss_dsi_nv3051f_720p_video/dsi-ctrl-0`, the command goes out in the
vertical blanking, line 0x4d9). Format: the Qualcomm panel command layout, **every byte with a
0x prefix** (the parser is `kstrtoint(token, 0)`: `21` without the prefix is decimal 21 = 0x15),
`type last vc flags wait len_hi len_lo payload`, e.g. `0x15 0x01 0x00 0x00 0x00 0x00 0x02 0xFF 0x30`.
`rx_cmd` reads: `0x01 0x06 0x01 0x00 0x01 0x00 0x00 0x01 0x0A` then `cat rx_cmd` gives `0x9c`
(power mode: booster, sleep out, normal, display on). Manufacturer registers read back 0x00 on
every page, so writes are confirmed by their visible effect only.

- Positive control: DCS 0x21 inverted the top panel (orange field turned blue), 0x20 restored.
  (The first attempts without the 0x prefix sent DCS 0x15/0x14/0x1C/0x1D: no effect, no harm,
  power mode still 0x9c.)
- Page writes reach the IC: page 02 gamma B3..B7 and D3..D7 set to 00 visibly lifted the mid
  gray (gray/brightest box ratio 0.70 -> 0.98); writing the stock bytes back restored it.
- Restore path: the same gamma change followed by a power key screen off/on came back stock (ratio
  0.695), so the panel re-init on every screen-on restores the whole table. Nothing is persisted.

Helper on the console: `/data/local/tmp/nvreg.sh <page> w <reg> <val> ...` (page unlock
`FF 30, FF 52, FF nn`, writes, back to page 00). Source copy in `/work/rgdds/cam/nvreg.sh`.

### Sweep (overdrive gains 0, native response; stock between every value)

`runs/reg1` (one step each side), noise between the stock runs: rise 0.165..0.184, fall 0.304..0.338.

| Reg (p01) | Stock | Tried | Result |
|---|---|---|---|
| 29 (VCOM candidate) | C4 | B4, D4 | no change in motion, gray level or flicker banding |
| 2A (VCOM candidate) | AF | 9F, BF | no change |
| 91 | 77 | 67, 57 | no change (a first 67 run looked 10% better, not repeated: placebo) |
| 91 | 77 | 87 | picture broken while set (boxes no longer found in the frames); stock restored it |
| 92 | 77 | 67, 87 | no change |
| A0, A1, A3, A4 | 55 50 58 9C | +-0x10 | no change beyond noise |
| 37, 38 | 9C, A7 | +-0x10 | no change |
| 25 | 0A | 05, 0F | no change |
| 28 | 5F | 6F | a black vertical band through the picture (source/column fault); stock restored it |
| 28 | 5F | 4F, 3F, 2F, 1F | **small real gain on the native falls**: f1 0.25..0.29 vs 0.30..0.34 stock, rises 0.15..0.16 vs 0.17..0.18, repeated 3x shuffled (`runs/reg2`, `runs/reg3`) |
| 30 | 58 | 48, 68 | no change |

VCOM: neither candidate changed anything the camera can see. The flat-field flicker metric
(rolling-shutter band amplitude) stayed at 0.06 for every value; the camera is not sensitive enough
to find the VCOM centre, so the factory values stay (KPA result too: stock VCOM centred).

### 0x28 with the overdrive on (`runs/combo`)

`fin` with 28 = 5F vs 3F, alternated 3x: f1 0.045 / 0.064 / 0.081 (5F) vs 0.048 / 0.078 / 0.094
(3F). **No gain once the overdrive is on**: the software overshoot already does what the lower
0x28 does a little of.

Retention check with 28 = 3F: home UI static 60 s, then flat gray: difference images at +-1% show
no trace of the UI for stock or 3F (amp 0.15% vs 0.24%, both noise; images
`shot_20261221_190416..190517` stock, `190544..190646` 3F in `C:\rgdds_cam`). No flicker change.

Conclusion: the panel drive stays stock. Details for future work are in `PANEL_LEVERS.md` 6.

## What was baked

- `GammaOSCoreVendor/tools/overdrive_table.py`: new TOP default `6,2,22,20,2,6,16,0`; the bottom
  panel keeps the KPA profile explicitly (different glass, not measured; the old tool copied the
  top values to the bottom).
- `vendor/etc/gammaos/overdrive.conf` regenerated (top block above, bottom KPA).
- Vendor rebuilt (`bash build.sh`, log `/work/rgdds/build_vendor_od1221.log`) and flashed to the
  console (fastbootd, `C:\rgdds\vendor_od1221.img`); every other vendor file was verified identical
  to the console's before flashing. After the reboot the home logs
  `overdrive: primary panel 720x1200, kuphi 6 kuplo 2 gam 22 kdn 20 thr 2 capup 6 capdn 16 head 0`.
  The release package under `C:\rgdds\release_1.5.1` was NOT touched.
- Post-flash check (`runs/postflash2`): the vendor profile and the same live knobs measure the same
  (rise r1 0.068/0.070 vs 0.081/0.070, fall f1 -0.02 vs -0.01/-0.02). Right after the reboot the
  panel was slower overall (off: rise 0.22, fall 0.38 vs 0.18 / 0.32 warm), so the rises read a
  small residual (0.07) and the falls a slight overshoot; the LC response depends on panel
  temperature. The profile was tuned on a warm panel (about 90 minutes of the pattern), which is
  the normal playing state.
- `persist.gammaos.overdrive.strength` is now **100** (the profile is tuned at 100; the owner's 200
  would double the gains: kuphi 12 overshoots the 0 -> 64 rises and kdn 40 overshoots small falls).
- Not committed (GammaOSCoreVendor has the tool and conf as untracked files).

## Console state left

Pattern off, overdrive enabled (persist 1, vendor profile, no live knobs), strength 100, BFI 50
running (test tools), panel registers stock (rebooted since the last write), home running,
`svc power stayon` back to off, keep-awake loop stopped.

## Recommendations

1. Keep `6,2,22,20,2,6,16,0` at strength 100 as the top default. If the overdrive gets a strength
   slider in the UI, 100 is the calibrated point; 150+ adds halos.
2. Calibrate the bottom panel the same way (different glass: page 01 29/2A/25 and the GIP differ);
   point the camera at it and run `sweep.sh` with `persist.gammaos.overdrive.panels bottom`.
3. The remaining residual is the dark-target falls (255 -> 64) and the leading edge of saturated
   colours: both are rail limits the single-frame rule cannot fix. A per-origin falling gain (like
   the rising curve) would let kdn drop for dark targets; a two-frame rule would be needed for the
   rest.
4. SurfaceFlinger and retroarch-nano read the same conf: check a real game in RetroArch by eye for
   halos with this profile (the profile is applied at the native frame there).

## Later the same day

The owner asked for 0x28 to be baked anyway: top panel page 01 `28 = 3F` is in `dtbo_a` of the test
console (`display/dtbo/patch_top_panel.py`, see `display/README.md`). The tools and conf are now
committed in this repo under `display/` and `tools/`.
