# RG DDS display: motion clarity guide

How the RG DDS panels were tuned for moving pictures in December 2026: LCD overdrive, backlight
strobing (BFI), the brightness floor, panel register changes, and the camera rig used to measure
all of it. Written so the next person (or agent) can repeat the work on the bottom panel, on a new
panel batch, or on another console with the same tools.

Everything here was measured on one console (adb serial `6d86ffd`), top panel, warm.

## Contents of this folder

| Path | What |
|---|---|
| `README.md` | this guide |
| `bfi/` | backlight strobe: kernel module `rgdds_bfi.c`, vblank daemon `bfid.c`, start/stop/set scripts, build script, its own README with the timing measurements |
| `cam/` | the camera measurement tools (capture, box tracking, ghost metrics, sweeps, register writes, retention) |
| `dtbo/patch_top_panel.py` | bakes a page 01 register value into the top panel's power-on table in a dtbo image |
| `dtbo/patch_top_rate.py`, `dtbo/rate_run.sh` | sets the top panel's refresh rate in a dtbo image; flashes a rate, reboots and measures it |
| `notes/OVERDRIVE.md` | the overdrive rule, every knob and prop, the test pattern, the bring-up order |
| `notes/CALIBRATION_1221.md` | the full calibration log: every sweep table, the A/B runs, the register experiments |
| `notes/PANEL_LEVERS.md` | read-only survey of the panel ICs and what each register could do, plus the live write results |
| `notes/panel_init_decoded.txt` | both panels' decoded power-on and power-off command tables (stock) |
| `notes/crops_off_kpa_fin.png` | before/after crops: rows off, KPA, final, off, final; boxes red, green, blue, yellow |
| `notes/crops_bfi.png` | the same with BFI 0/25/50/75 |

Related code outside this repo (all on the GSI tree's `develop`):

| Where | What |
|---|---|
| `frameworks/native/services/surfaceflinger/GammaOverdrive.{h,cpp}`, `libs/renderengine/skia/SkiaRenderEngine.cpp` | overdrive for Android apps, per layer, in SurfaceFlinger (SkSL pass; HWC device composition kept) |
| nano-common `src/NanoOverdrive.h`, `src/NanoMenuDrm.cpp` | shared conf loader, knobs, test pattern, panel selector and the rule; the nano home's GL pass |
| `gammaos/emulators/retroarch-nano` `src/nano_overdrive.*`, `patches/0016-gammaos-overdrive-native-frame.patch` | overdrive on the game's native frame on the CPU, before scaling and shaders |
| `frameworks/base/services/core/java/com/android/server/display/LocalDisplayAdapter.java` | the 0% brightness fix for the mirrored bottom backlight |
| this repo `tools/overdrive_table.py`, `vendor/etc/gammaos/overdrive.conf`, `vendor/build.prop` | per panel overdrive profile and defaults |

## Hardware facts that matter

- Two NV3051F panels: top 720x1200 (DSI ctrl 0, `qcom,mdss_dsi_nv3051f_720p_video`), bottom
  720x960 (DSI ctrl 1, `..._sec_720p_video`). Different glass: never copy top values to the bottom.
- No overdrive register in the IC. Overdrive has to be done in software on the frame.
- Backlights: PMIC LPG PWM, top `pwms@ea00`, bottom `pwms@eb00`, 9-bit duty.
  `actual_brightness` always reads 0 on this kernel: it cannot tell you whether a panel is lit.
- 60 Hz (period 16.644 ms bottom, 16.667 ms top, measured from vblank).
- Input node numbers change between boots: find the power key by name (`pmic_pwrkey` in
  `/sys/class/input/event*/device/name`), never by a fixed eventN.

## The camera rig

A DJI Osmo Pocket 4 in webcam mode, on the Windows host, passed into WSL with usbipd:

1. Windows, admin PowerShell, once: `usbipd bind --busid 4-3` (find the bus id with `usbipd list`).
2. WSL: `usbipd.exe attach --wsl --busid 4-3` (run the .exe from a `/mnt/c` working directory),
   then `sudo modprobe uvcvideo`. The camera shows as `/dev/video0`. `cam/shot.sh` does all of
   this itself and reattaches after a host sleep.
3. Framing with UVC controls: `v4l2-ctl -d /dev/video0 -c zoom_absolute=100` (100 to 400; 100 frames
   the whole top screen), `pan_absolute`, `tilt_absolute`. There is no exposure control.

Limits: webcam mode tops out at 30 fps at every size (MJPG or HEVC, 1080p, 4K, 1728x3072,
1080x1920). The 60 fps modes of the camera are not offered over UVC. That turned out not to matter:

**Why a 30 fps camera can measure a 60 Hz panel.** The camera's exposure is shorter than one panel
frame (the leading edge of every box is one sharp step). Each captured frame therefore freezes the
panel, and the trailing edge of a moving box shows the panel's own staircase of ghosts at the box's
previous positions (8 px per frame). That staircase is the liquid crystal response, not camera
smear. The rainbow ripples over the gray are moire between the camera sensor and the pixel grid;
ignore them.

Scripts (`cam/`, environment: `RGDDS_SERIAL` adb serial, `CAM_BUSID` usbipd bus id, `CAM_OUT`
output folder, defaults are the values used here):

| Script | Use |
|---|---|
| `shot.sh [WxH]` | one 4K still, prints the path |
| `clip.sh <sec> [WxH] [fps]` | a clip plus a contact sheet `tile.jpg` |
| `odmeasure.py` | per frame: finds the screen and the four boxes, the motion direction, a median profile across each box along the motion, projected on the box-minus-gray colour (1 = box colour, 0 = gray). Trail, halo, leading-edge deficit |
| `chan.py` | per colour channel residual behind the box, split into rising channels (0 back to the field) and falling channels (255 back to the field). `r1/f1` one frame back (3..10 px), `r2/f2` two frames back. Positive = trail, negative = overshoot (halo) |
| `ghost.py` | the box-colour projection per box: `g1` first-frame ghost, `g2` second |
| `odrun.sh <label> <knobs> [sec]` | set live knobs, check the console is awake and lit, record, measure |
| `sweep.sh <name> "<label> <knobs>" ...` | a list of `odrun` conditions into `cam/runs/<name>`, prints the ghost table (`vendor` as knobs = the baked profile) |
| `regsweep.sh`, `nvreg.sh` | live panel register writes (see below), measure, write stock back |
| `retention.sh`, `retcmp.py` | static UI for 60 s, then flat gray, difference images |
| `flicker.py`, `flat.py`, `ratio.py`, `crops.py`, `plotcmp.py` | flicker band amplitude, gray level, visual crops, profile plots |
| `keepawake.sh` | a pad press every 40 s so the home does not sleep during long runs |

## Method

The KPA method (GammaOS Pico), with a camera instead of the user's eyes:

1. **Test pattern** in the very path being judged: `setprop sys.gammaos.overdrive.pattern
   gray:128,m` (mid gray field, red/green/blue/yellow boxes sweeping side to side). Field 64 and
   192 for level dependence. The pattern goes INTO the frame the overdrive corrects, so it gets
   exactly the correction real content gets. `pattern 0` to end.
2. **Live knobs** for every condition: `setprop sys.gammaos.overdrive.od
   KUPHI,KUPLO,GAM,KDN,THR,CAPUP,CAPDN,HEAD`. "Off" is all gains 0: `0,0,16,0,2,3,2,0`. Never flip
   the persisted user switch for a measurement. `od ""` returns to the vendor profile.
3. **Baseline first**: off must show a trail, or overdrive is not needed.
4. **One knob at a time**, about 120 frames x 4 boxes per condition, medians. Noise between
   identical runs is about 0.02 on rises and 0.04 on falls, so every decision was repeated in
   shuffled order (off, final, KPA, final, KPA, off ...) to rule out drift and placebo.
5. **Rises first** (`capup`, then `kuphi`), then **falls** (`capdn`, `kdn`), then `thr`, `head`.
6. **Look at the crops** after the numbers: trail, halo (bright or dark fringe, which edge), tint.
7. **Bake** (below), reboot, check the log shows the numbers, measure once more.
8. **Warm panel**: tune after the panel has run for a while. Cold right after boot the whole panel
   is slower (off trail 0.22 against 0.18 warm).

## Findings: overdrive

| Setting (top, strength 100) | First-frame ghost `g1` | Second-frame `g2` |
|---|---|---|
| off `0,0,16,0,2,3,2,0` | 0.20 | 0.05 |
| KPA `8,2,22,6,2,3,2,0` | 0.18 | 0.05 |
| **final `6,2,22,20,2,6,16,0`** | **0.01 to 0.03** | **0** |

- This glass is slow on **falls** to mid gray, the opposite of the Pico. The KPA profile's falling
  side (kdn 6, capdn 2) does nothing here; a weak falling drive even reads worse than off, because
  the box's other channels get corrected and the falling one is left behind.
- Falls need the full swing: `kdn 20`, `capdn 16` (31 gives nothing more; kdn 24 overshoots small
  falls).
- Rises overshoot easily: `capup 6` (10 already draws a complementary halo), `kuphi 6` (8 overshoots
  0 to 64).
- `head 1` buys nothing on the trail and washes out games: stays 0.
- **Strength 100** is the calibrated point. 200 doubles the gains and overshoots. 150 and up adds halos.
- Not fixable by this single-frame rule: falls to a dark level (255 to 64; the target is near the
  rail, overdrive cannot go below 0) and a thin wrong-shade line at the leading edge of saturated
  colours. A per-origin falling gain or a two-frame rule would be the next step.

## Findings: BFI

- Levels are the dark fraction of each frame: 25 (12.5 ms lit), 50 (8.3 ms, the default), and
  the step the settings call 75, which is 60% dark (6.67 ms lit) since 2026-12-22: at the 6 ms
  floor (64% dark) the owner found it too strong on the console, 6.32 ms (62%) too, 6.67 ms fine.
- **Minimum lit pulse 6 ms.** 4.2 ms left the top panel black, 5 ms flickered slightly, 6 ms is
  steady and even on both panels (judged by eye on the console). No level goes under it.
- **Brightness compensation** keeps both panels at the same brightness while strobing:
  lit duty = driver duty x period / lit time, capped at 511, with a floor of 24 so a low brightness
  never turns a backlight off.
- Overdrive keeps working under BFI 25 and 50 (`g1` 0.04 against 0.20 without overdrive); at 75
  it reads 0.10, but the camera's rolling shutter bands and tints the frame under a strobe, so the
  BFI numbers are rough. The camera cannot show the hold blur BFI removes for the eye.
- BFI 50 with the final profile is the recommended pairing. The profile does not change with BFI.
- Use: `bfi/README.md`. `sh /data/local/tmp/bfi_start.sh 50`, `bfi_set.sh level=25`, `bfi_stop.sh`.
  The daemon setting `*_offset_us` (1 ms) places the lit window after vblank; 0 is not usable.

## Findings: panel registers and voltages

Live writes work, on the top panel through `/sys/kernel/debug/dri/0/DSI-1/tx_cmd` (DSI-2 is the
bottom). **Every byte needs a `0x` prefix** (the parser reads `21` as decimal 21). Layout: `type
last vc flags wait len_hi len_lo payload`. Page unlock `FF 30`, `FF 52`, `FF <page>`; `cam/nvreg.sh
<page> w <reg> <val>` wraps it. Manufacturer registers read back 0x00, so a write is confirmed only
by its visible effect (prove the path first with DCS 0x21 inversion, 0x20 back). A screen off/on by
power key replays the whole init table and restores stock.

| Page 01 register | Stock | Result |
|---|---|---|
| 29, 2A (VCOM candidates) | C4, AF | no measurable change. The camera cannot resolve VCOM flicker, so the centre was not found; factory value kept |
| 91, 92, A0, A1, A3, A4, 37, 38, 25, 30 | | no change at +-0x10 |
| 91 = 87 | 77 | picture broken until stock written back |
| 28 = 6F | 5F | black vertical band until stock written back |
| **28 = 1F..4F** | 5F | **about 15% faster native falls, 8% faster rises**, shuffled repeats, no retention (60 s static UI then gray, nothing at +-1%), no flicker change. Adds nothing measurable once overdrive is on |

**Baked, then reverted:** top panel `28 = 3F` was baked into the dtbo on the owner's request, and
reverted the same evening: the owner saw the picture distort slightly with it (the top row of
pixels misplaced).

Root cause, by a live A/B judged by eye on the running panel (stock power-on, no dtbo change):
the value itself does it, not the dtbo or the power-on sequence. `28 = 3F` misplaces the top row,
`4F` (the smallest step) still does but fainter, stock `5F` is clean, and `6F` breaks columns. So
the register's effect is graded and stock is the only clean value: the faster transitions below
stock come with a damaged first row. The first row is the one driven straight after the vertical
blanking, with no row before it to share its charging, so it fails first when the drive is
weakened; that fits a rail or drive level, as the survey guessed. The camera checks of the
calibration (crops, retention, flicker) could not resolve a single row, which is how `3F` passed.
This register stays stock. Before any panel register is baked again, the edges of the picture
(first and last row and column) must be checked by eye at full size.

### Baking a panel register into the dtbo

Every power-on replays the panel's `qcom,mdss-dsi-on-command` from the device tree, so a live write
is lost on the next screen-on. To keep a value, change the table in the dtbo partition:

```
adb root
adb exec-out "cat /dev/block/by-name/dtbo_a" > dtbo_a.stock.img     # exec-out, NOT shell
python3 dtbo/patch_top_panel.py dtbo_a.stock.img dtbo_a.new.img 0x3F
cmp -l dtbo_a.stock.img dtbo_a.new.img | wc -l                      # 44: one byte per top table
adb push dtbo_a.new.img /data/local/tmp/
adb shell 'dd if=/data/local/tmp/dtbo_a.new.img of=/dev/block/by-name/dtbo_a bs=1M conv=fsync'
adb reboot
# check: the live tree, top 28 3F, bottom still 28 5F
adb shell 'od -An -tx1 -v $(find /sys/firmware/devicetree/base -path "*nv3051f_720p_video/*timing@0/qcom,mdss-dsi-on-command") | tr -d "\n" | grep -o "15 01 00 00 00 00 02 28 .."'
```

Traps found doing it:

- `adb shell cat` of a binary goes through a terminal and turns `\n` into `\r\n`; the image comes out
  larger and every offset shifts. Always `adb exec-out`.
- The 126 device trees in the image are not 4-byte aligned in the file; FDT alignment must be
  counted from each tree's own start.
- The on-command property is under `<panel node>/qcom,mdss-dsi-display-timings/timing@N`, not on
  the panel node itself. Match the panel node anywhere in the path, and never the `_sec_` node.
- Page 03 also has a `28` entry: the patcher tracks the `FF <page>` commands and only touches page 01.
- The bootloader is unlocked (orange), so a changed dtbo boots without a vbmeta change.
- Only the active slot was written; `dtbo_b` is stock. A slot switch loses the change.
- Undo: write the stock dump back the same way, or `fastboot flash dtbo_a dtbo_a.stock.img`.

## Fixes made along the way

| Problem | Cause | Fix |
|---|---|---|
| Panels dark after `bfi_stop` | rewriting the same brightness is a no-op in the LED core, and the module restored stale saved duty | restore from the driver's current state, nudge the brightness, verify the PWM registers before unloading |
| Bottom backlight off at 0% while the top stayed lit | the GSI's mirror to the secondary backlight treated 0.0 as off | `LocalDisplayAdapter.gammaMirrorToSecondary`: only `BRIGHTNESS_OFF_FLOAT` (negative) turns a panel off, 0.0 maps to the lowest level 1 |
| BFI 75 blanked the top panel | 4.2 ms lit pulse too short for the panel/LED | 6 ms minimum pulse (`MIN_LEVEL_LIT_NS` in `bfid.c`) |
| Bottom much darker than top under BFI | no compensation per panel | duty x period / lit, both panels |
| Overdrive forced CLIENT composition of the rotated top layer | the corrected buffer's usage did not allow HWC | buffer usage fixed, layer stays DEVICE |
| retroarch-nano crash on the first frame | overdrive read a previous frame that did not exist yet | first frame is passed through and stored |
| KPA profile did nothing | different glass, falls are the slow side here | camera calibration, final profile above |
| `strength 200` overshoot | gains doubled | profile tuned at 100 |

## Motion under BFI (2026-12-22)

With BFI on, trails show as distinct stepped copies, so this is the case to tune for. Measured
on the four box pattern with the field set to the Green Hill sky (`rgb,0866E6,m`, so the yellow
box is the hill column case), BFI 50, camera at 25 fps (the rolling shutter's dark band then
drifts through the screen) with a 1/250 s manual shutter set on the camera, 30 s clips:
`cam/strobesweep.sh` (profiles), `cam/offsetsweep.sh` (BFI timing), `cam/odstrobe.py` (keeps only
the captures where each box is lit), `cam/chan.py` (per channel residual).

- **BFI timing was the biggest lever.** The panel writes its rows through the frame while the
  strobe lights all of them at once: with the lit window 1 ms after vblank, rows not yet written
  or still settling were lit, a whole copy of the previous frame. Ending the window at the next
  vblank cut the falling trail from 0.24 to 0.15 (repeated twice). `bfi_start.sh` now sets
  `*_offset_us=16000`, which `bfid` clamps to end 1.2 ms before the vblank: the gate write takes up
  to 0.3 ms, and a 0.3 ms margin missed vblanks (a frame left unstrobed, visible flicker).
  `bfid` also waits for vblanks by absolute sequence number.
- **Overdrive under BFI: the calibrated profile stays.** `kdn` 28 tied; larger `capdn`, the falling
  side at maximum, a stronger rising side and `head 2` were worse (head 2 put a blue halo on green
  and overshot the rises). The trail left is the pixel's own limit on big falls (red to black, the
  yellow box's green to the sky level): the drive is already 0 for that frame.
- **Panel tracking (keep driving on the next frames until the pixel arrives) gave nothing** in four
  long A/Bs and made the yellow green slightly worse; not kept.
- Panel registers: `0x20` and `0x80` (charge pump / power) glitched the top panel until a reboot.
  Together with the earlier results, no panel register is a usable lever.

## First app launch after a boot showed nothing (vendor allocator race)

Seen while testing this work, not caused by it. On 8 of 10 boots the first SurfaceFlinger app
launch from the nano home showed nothing, and the screens stayed that way until a reboot. The
signature in logcat, in this order:

1. `qdgralloc: AlignUnCompressedRGB: Warning!! Symbols compute_surface_padding ... not found`
2. SurfaceFlinger `GraphicBufferMapper: validateBufferSize failed: 3` / `registerBuffer failed`
3. kgsl `GPU PAGE FAULT` (write, CCU) in the `gammaos-nano` overlay process

Cause: the display allocator is started early (`init.gammaos-boot.rc`, post-fs, for boot speed),
so its first buffer is the home's, made while the home opens the GPU for the very first time.
`libgrallocutils` reads the GPU chip ID through `libadreno_utils` on that first buffer; a read
inside the GPU's first open fails, and the allocator falls back for the whole boot to layout
functions this GPU's `libadreno_utils` does not export (it has `a6x_`/`a7x_` names only). Buffers
are then sized wrongly and SurfaceFlinger refuses them. The warning was in every failing cycle and
in no good one (20 of 20); restarting only the allocator after boot fixed that boot.

Fix: `vendor/bin/gammaos_gpu_ready` (source `hal/gpuready/`) opens the GPU and reads its device
info once, run by `exec` just before the allocator starts. 10 of 10 boots good after it.

Ruled out on the way, each by test: the dtbo register change, overdrive, the overlay's
`MADV_PAGEOUT` of its own memory, and a `glFinish` before it.

Tools: `cam/bootsoak.sh [cycles]` (reboot, screen off/on, launch, judged without the camera by
Android's Displayed line, SurfaceFlinger's composed layers and GPU faults) and `cam/soak.sh [runs]`
(also 5 minute sleeps from the home and inside the app, and the camera when attached).
`cam/key.sh <input device name> <key code>` presses a key on the node with that name (the event
numbers change between boots); push it to `/data/local/tmp`.

## Refresh rate, compositor path and the full register walk (2026-12-22)

Tools: `cam/pathab.sh` (same pattern through DRM direct or SurfaceFlinger), `cam/lab.py` (colour
error of the trailing and leading edge per box, Lab delta E normalised by the box to field
distance, summed over 40 px), `cam/vtest.py` with `cam/live.sh` (one second health check per
register value on a live camera feed), `cam/regresp.sh` (response per register value),
`dtbo/patch_top_rate.py` and `dtbo/rate_run.sh`. The camera's 4K stream over usbip can return
squeezed half width frames after a 1080p session, so everything here runs at 1080p25 and `clip.sh`
refuses a clip of the wrong size.

### DRM direct against SurfaceFlinger

The nano home drew the same four box pattern, composed by itself (`sys.gammaos.nano.force_drm=1`)
or through SurfaceFlinger, each condition twice in shuffled order, BFI off, about 430 records per
box. Rise and fall residuals (r1/f1): DRM 0.189/0.321 and SurfaceFlinger 0.194/0.327 with overdrive
off, 0.064/0.320 and 0.059/0.313 with it on. No difference: the response belongs to the panel.

This run found a SurfaceFlinger abort: the overdrive output pool copied the layer's format, and the
home's RGBX buffers cannot be drawn into by Skia. The pool is now always RGBA and the render engine
refuses an output it cannot draw into (GSI `develop`). The test pattern also follows the panel's 90
degree mounting now, in SurfaceFlinger and in the home.

### Overdrive profile check with the colour metric

Totals (lower is better): off 19.7, rise drive only 19.4, fall drive only 16.8, shipped profile 16.8.
Six variants of the fall side, a half strength rise side and a lower threshold all land at 16.5 to
16.9. The rise drive speeds the rising channels but slows the falling channel of the same pixel (red
box, red channel residual 0.46 to 0.66). The leading edge stays near 10.4 under every setting: those
edges are at 0 or 255 and cannot be driven further. The shipped profile stays.

### Top panel refresh rate

`patch_top_rate.py <in> <out> <fps>` sets `qcom,mdss-dsi-panel-framerate`, scales
`qcom,mdss-dsi-panel-clockrate` from the stock 741176289 and replaces the precomputed
`qcom,mdss-dsi-panel-phy-timings` with NOP tokens so the kernel calculates them. After the boot the
screen must be turned off and on once for the panel to take the new timings.

| Rate | Link per lane | Picture | Score, overdrive off / on |
|---|---|---|---|
| 60 (stock) | 741 Mbps | clean | 19.7 / 16.3 |
| 72 | 889 Mbps | clean | 19.5 / 16.8 |
| 80 | 988 Mbps | clean | 19.3 / 16.8 |
| 85 | 1050 Mbps | clean on camera | 19.4 / 16.1 |
| 90 | 1112 Mbps | glitches | not measured |
| 100 | 1235 Mbps | no picture | not measured |

The score does not move: the liquid crystal settles in the same time at every rate, and the short
exposure does not see the hold blur that a shorter frame removes. The owner stayed at 60 Hz. BFI
timing and the overdrive profile are tuned for 60 Hz and would need a retune at another rate.

### Every page 01 voltage register, whole range

Health first (`vtest.py`, home screen, stock written back within a second on a fault), then the
response with overdrive off (`regresp.sh`, stock 19.0 to 19.8), then stills of a plain blue field.

| Register (stock) | Result |
|---|---|
| 91 (77) | 47: 19.2, no change. 87 and 0F: no picture under the pattern (0F passed on the home). 97, 0B: black. 07: 24% darker. Low digit: no effect |
| 92 (77), A0 (55), A1 (50), A4 (9C), 25 (0A), 30 (58) | both ends of the range 18.9 to 19.8, no change |
| 28 (5F) | 43: 19.8, no change. 63: 25.0, worse. 67: picture disturbed. 3F: shifts the whole picture on some writes |
| 37 (9C), 38 (A7) | 00: darker field with horizontal bands (flicker); 00 and FF both score about 17, a changed picture and not a faster one |
| 39 (1F) | 00 and 9F: washed out with rainbow bands |
| A3 (58) | 00: colours inverted |
| 29 (C4), 2A (AF) | FF: flicker bands. 2A = 0F: the right edge goes black. 29 = 04, 2A = 2F: no change |

Conclusions: no voltage register makes this panel faster. 37, 38, 29 and 2A behave like VCOM
settings, 39 like a gamma reference, A3 like the source polarity. Two rules for any further register
work: check a saturated field as well as the home screen (the home is mostly white and hides colour
and flicker faults), and turn the screen off and on after every value, because writing the stock
byte back does not always restore the panel.

## Gray to gray: the gain follows the target, no headroom (2026-12-22)

Headroom (mapping the picture into less than 0..255 so the rails can be overshot) removes trails
on the coloured four box pattern, and it washes the picture out: at 9 levels on top and 6 below,
black is level 48 and white 183. That is not acceptable on a shipped console, so every shipped
profile keeps `headhi` and `headlo` at 0.

The coloured boxes on a saturated field are the wrong test for the rule: every channel there sits
at 0 or 255, the one case only headroom can reach. Most of a game's picture is steps between
middle levels, so the pattern takes box colours now:

    setprop sys.gammaos.overdrive.pattern 'gray:128,m;boxes=000000,404040,C0C0C0,FFFFFF'

(four boxes in those colours, top to bottom, without the black outline; home, SurfaceFlinger and
retroarch-nano alike).

### Measuring

Camera at 1/8000 s, ISO 12800, 1080p at 25 fps, BFI off, brightness 150 (at 255 white clips in
the camera). A frame that short freezes the panel: behind a box lies one band per refresh the box
has moved on, each a pixel that many refreshes into its change back to the field. 25 fps against
60 Hz lands on five moments within the refresh; 30 fps locks to the panel and every frame of a
run shows the same moment, which drifts between runs (the same setting read 0.5 and 1.9).

- `cam/g2gmatrix.sh <name> <knobs>`: five captures, each of five gray levels as the field with the
  other four as boxes (`G2G_LEVELS` picks the levels), then `cam/g2gall.py`.
- `cam/g2gboth.sh "<name> <knobs>" ...`: both level sets, about 4.5 minutes a setting.
- `cam/quick.sh <label> <knobs>` (with `CAMFPS=25 SEC=3.4`): 20 seconds on the coloured pattern,
  per channel.

What to read: the TRAIL line, the error left after the first refresh, in refreshes. The first
refresh itself (about 0.4 here) is the panel moving at all and no drive value changes it without
headroom; what the eye takes for a trail is what is left after it. Three things the analysis has
to get right, each of which gave wrong numbers first:

- the screen reads a third darker toward its ends in the camera, so every level is taken per
  place along the row (the median over the clip is the bare field there), not as one number;
- a slow step's first band is too faint to see, which puts that box's edge a refresh late; the
  four boxes share one position, so the outermost edge of the four is the edge of all;
- the trail side settles on the field of its own frame; the lead side settles on a box level read
  in another capture and carries the camera's flare, so it is printed but not judged.

A score that projects all three channels on one axis hides overshoot: blue a quarter too high
behind every box cancelled against leftover red and read as a good result. Judge per channel.

### What the glass does

Overdrive off, error after the first refresh, a few of the forty steps:

| step | 0 to 64 | 0 to 128 | 0 to 192 | 0 to 255 | 255 to 128 | 255 to 0 | 128 to 0 |
|---|---|---|---|---|---|---|---|
| refreshes | 0.61 | 0.37 | 0.35 | 0.02 | 0.43 | 0.02 | 0.00 |

Steps that end at black or white make it alone. The slow ones all end at a middle level, where
there is room to overshoot inside 0..255. With one gain for every step (the matrix at gains of 4
to 48 sixteenths), the gain at which each step lands follows its TARGET, from any origin:

| target | 64 | 128 | 192 | 255 |
|---|---|---|---|---|
| rising gain that lands | 0.50 | 0.34 to 0.40 | 0.19 to 0.26 | none |

The old rule set the rising gain from the origin alone and kept one falling gain, so it left
rises to dim levels short and overshot falls to bright ones (the dark halo: 224 to 160 at -0.60).

### The rule and the profile

    k = rising ? up(origin) * (1 - updst/16 * target) : kdn * (1 - dndst/16 * target)

`updst` and `dndst` are the tenth and eleventh numbers of the knob string and keys of the vendor
file; 0 is the rule as it was. Top panel: `9,12,16,18,2,31,31,0,0,14,12`.

| setting | mean error A / B | worst left | worst overshoot |
|---|---|---|---|
| off | 0.19 / 0.30 | +0.70 | none |
| 6,2,22,20,2,6,16 (before) | 0.106 / 0.132 | +0.29 | -0.60 |
| 9,12,16,18,2,31,31,0,0,14,12 | 0.051 / 0.061 | +0.13 | -0.07 |
| the same through SurfaceFlinger | 0.057 / 0.080 | +0.22 | -0.12 |

Set B (16 48 96 160 224) was not used to pick the numbers. retroarch-nano runs the rule on the
game's own frames, where the pattern has another geometry: checked by its log and by eye only.

A vendor file with `updst` / `dndst` needs a system that knows them: an older one ignores the two
keys and applies the gains in full. Ship the two together.

## Where the strobe lands on the screen (2026-12-22)

Under BFI a moving thing showed a second copy of itself that came and went as it crossed the
screen. The top panel writes its rows one after the other through the whole 16.7 ms refresh, and
on this console the rows run across the screen's width (left to right as the camera sees it).
The backlight lights all rows at once for 8.3 ms at the 50% level. Rows written around the start
of the lit window are lit half way through their change: the old and the new picture together.
So the error depends on where on the screen the thing is, and the strobe's timing only decides
where the bad strip lies.

`cam/bfipos.sh <label> [field] [box] [seconds]` measures it: a flat field of the box level, then
four boxes of it sweeping another level, camera at 1/8000 s and 25 fps (the rolling shutter meets
the strobe, a band of rows is lit in each frame and drifts through the screen; a box is read in
the frames where its rows are lit). `cam/bfipos.py` prints, per sixth of the width, the bands
behind the box and inside its leading edge. `cam/bfisweep.sh` runs a list of timings.

Share of the old picture lit in the first band behind a white box on gray 64 (0 = none, 1 = a
whole second copy), top panel, 0x28 = 3F, per sixth of the width:

| lit window starts | left | | centre | centre | | right |
|---|---|---|---|---|---|---|
| 1.0 ms after the vblank | 0.88 | 0.94 | 0.69 | 0.33 | 0.42 | 0.67 |
| 4.5 ms | 0.86 | 0.86 | 0.86 | 0.67 | 0.44 | 0.31 |
| 7.1 ms (ends at the vblank, as before) | 0.96 | 0.67 | 0.76 | 0.86 | 0.73 | 0.20 |
| 11 ms | 0.43 | 0.34 | 0.50 | 0.67 | 0.82 | 0.80 |
| 14.5 ms (now) | 0.98 | 0.48 | 0.33 | 0.50 | 0.62 | 0.67 |

The window that ended at the vblank, picked earlier from one number for the whole sweep, was
the worst there is for the middle of the screen. Putting the clean part in the middle needs a
window that runs across the next vblank, which `bfid` did not allow: it does now (the two gate
writes stay clear of the vblank itself, 1.2 ms before and 0.4 ms after), and the top panel's
window starts 14.5 ms after the vblank. 1209 gate writes in 10 s: no refresh missed. The bottom
panel is not measured and keeps its window; levels 25 and 75 are not measured either.

With the new `bfid` an offset of 16000 no longer means "end at the vblank": it starts 15.5 ms
after it and runs across.

### Overdrive under the strobe: a stronger push

Under a strobe the eye sees the panel only while it is lit, so arriving early counts for more
than what follows the flash. `cam/bfiod.sh <field> <box> "<label> <knobs>" ...` measures overdrive
settings under the running BFI. Palm green (20E020) on the Green Hill sky (0866E6), the scroll
test's after image, BFI 50 at 14.5 ms; share of the old picture lit in the two middle strips,
and one refresh later:

| gains | middle strips | a refresh later |
|---|---|---|
| off | 0.59 / 0.66 | 0.22 |
| the profile (100%) | 0.13 / 0.27 | 0.01 |
| 140% | 0.06 / 0.20 | -0.03 |
| 180% | 0.05 / 0.20 | -0.02 |
| 240% | 0.05 / 0.19 | -0.01 |

140% buys a little for a slight overshoot and nothing lies beyond it: the drive is at the rail.
Away from the middle the share stays 0.35 to 0.5 whatever the gain (the strobe's geometry). On
a steady backlight 140% overshoots, so it is a number of its own: `strobe = PERCENT` in the top
panel's block scales the gains only while that panel's backlight strobes (the vendor's BFI on,
the panel among `persist.gammaos.bfi.panels`). Checked on the shipped path, no live override:
`strobe = 1` reads 0.59 / 0.69 (as off), `strobe = 140` reads 0.05 / 0.20.

Those readings were taken on the 3F panel setting. On the stock one that ships, 140 overshoots
in play (2026-12-23, BFI 50, moving boxes in a game's colours, the two middle strips, share of
the box level left behind it in the second refresh): behind a black box on grass green -0.09
(the pixel rising to a mid level goes past it, a bright trail), behind light gray on gray 128
-0.08 / -0.05 (a dark trail), each two to three refreshes long. At 120 both are gone (-0.03,
0.00) and the first refresh behind white on grass green still reads 0.24 to 0.34 against 0.36
to 0.41 at 100. The top panel ships `strobe = 120`.

The scale between 100 and 140, 40 s clips, the two middle strips:

| scale | palm on sky, trail | a refresh later | gray 192 on 64, trail | its leading edge |
|---|---|---|---|---|
| 100% | 0.11 / 0.28 | 0.00 | 0.09 / 0.18 | 0.14 / 0.22 |
| 110% | 0.07 / 0.22 | -0.03 | 0.09 / 0.17 | 0.09 / 0.15 |
| 120% | 0.05 / 0.18 | -0.02 | 0.10 / 0.18 | 0.07 / 0.13 |
| 130% | 0.06 / 0.20 | -0.03 | 0.10 / 0.19 | 0.08 / 0.15 |
| 140% | 0.06 / 0.21 | -0.03 | 0.09 / 0.17 | 0.01 / 0.08 |

120% is no cleaner than 140% (the same slight overshoot from 110% up) and 140% gains on the
gray step's leading edge, so 140 stays. The gray step's trailing edge does not answer to the
scale at all: that fall is the panel's own limit.

### Refresh rate and pacing, measured on the console

`cam/vbrate.c` (NDK build, run as root on the console) counts each pipe's vblanks against their
timestamps: the top panel runs at 59.998 Hz (2999 vblanks in 49.98 s), 600 consecutive gaps
16.6672 ms with a spread of 0.0004 ms, none missed.

retroarch-nano's own trace (`setprop sys.gammaos.retroarch_nano.trace 1` before a launch, one
line a flip in /data/local/tmp/ranano_trace.txt) in the 240p Test Suite's scroll test, 49 s
each: with threaded video on and off alike, every refresh got one new frame (2956 flips, none
repeated, none skipped) and the picture's statistics were the same; RetroArch's present times
spread 0.74 ms threaded, 0.41 ms not. `sys.gammaos.retroarch_nano.cfg_test=video_threaded=false`
turns it off for one run.

The camera cannot judge pacing: over USB/IP its 30 fps stream carries about 9% frames that are
bit for bit the frame before (the capture fills the slots), which read as a picture that stops
every 0.36 s. Compare two frames exactly before reading any frame to frame timing from it.

### A faster scan does not help

`dtbo/patch_top_scan.py <in> <out> 4 3` writes the rows faster at the same 60 Hz: the 80 Hz link
clock with the front porch lengthened from 26 to 447 lines, so the 1200 rows are written in
11.9 ms and 4.8 ms of every refresh is a pause for the flash. The panel runs it, and the strobe
is worse at every timing: best middle 0.58 against 0.41, mean over the width 0.63 to 0.75
against 0.60. Not kept.

### Check which dtbo the console carries before measuring (and never leave 0x28 = 3F on it)

The top panel ships with the stock dtbo, 0x28 = 5F: the 3F bake was reverted on 2026-12-21
because it misplaces the top row of pixels (above). `dtbo/` still holds the tools that write
other values, and on 2026-12-22 the 3F image was written to the console by mistake while backing
out the faster scan; the owner saw the misplaced top row again in an Android app and the stock
image went back. Before a measurement, and after any dtbo experiment:

    head -c 37748736 /dev/block/by-name/dtbo_a | md5sum     # stock: a88d1d45fa25cd2f3590270eba6a265d

What was measured on which register that day:

- on stock 5F (what ships): the gray to gray matrix and the top profile (0.051 / 0.061), the
  strobe timing sweep (middle 0.76 at 7.1 ms, 0.33 at 14.5 ms);
- on 3F by mistake: the faster scan comparison, the 10.5 to 15.4 ms fine sweep, the mid-tone
  steps old against new timing, and the strobe scale (100 to 140%). On 3F the panel is a little
  slower gray to gray with overdrive off (0.27 / 0.28 against 0.19 / 0.30) and the top profile
  reads 0.070 / 0.067. The direction of those results matches the 5F ones where both exist, but
  the strobe scale was measured again on 5F on 2026-12-23 and set to 120 (above).

## Console handling rules learned the hard way

- Wake the console only with a real power key press, on the node named `pmic_pwrkey`:
  `P=$(for e in /sys/class/input/event*; do [ "$(cat $e/device/name)" = pmic_pwrkey ] && basename $e; done)`
  then `sendevent /dev/input/$P 1 116 1; sendevent /dev/input/$P 0 0 0; sendevent /dev/input/$P 1 116 0; sendevent /dev/input/$P 0 0 0`.
  `input keyevent KEYCODE_WAKEUP` leaves the nano home asleep in a split state (top backlight 0).
- Never cycle the screen to recover a backlight: the home's render thread stalls, its watchdog kills
  it, and the home service is oneshot, so it does not come back until a reboot.
- Do not toggle persisted user settings for a measurement; use the `sys.` live props.
- The home sleeps after 120 s: `cam/keepawake.sh` during long runs, stop it after.
- Leave nothing running on the console after a session (BFI daemon is the exception if it was on).

## State after this work

- Overdrive on, top panel only (`ro.gammaos.overdrive.panels=top`), profile `6,2,22,20,2,6,16,0`,
  strength 100; vendor default off (`ro.gammaos.overdrive.default=0`) until the user turns it on.
- BFI: vendor service `vendor.gammaos_bfid` with the Toolbox and nano settings.
- dtbo stock (the `28 = 3F` change was reverted).

## Next steps

1. Bottom panel: point the camera at it, `setprop persist.gammaos.overdrive.panels bottom`, run the
   method above, then `tools/overdrive_table.py --bottom ...`. Its own register sweep too
   (it shares no values with the top: 29/2A/25 and the GIP differ).
2. BFI as a vendor service with a settings option (levels 25/50/75), and decide whether overdrive
   follows BFI.
3. Panel registers and refresh rate: closed for the top panel (2026-12-22 section).
4. Check real games in RetroArch by eye for halos with the final profile.
