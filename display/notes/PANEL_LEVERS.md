# RG DDS panel levers (read-only survey, 2026-12-21)

Everything here was read from the live device tree of the DDS (adb 6d86ffd, root) with plain file
reads under /sys/firmware/devicetree. Nothing was written to the panels, the DSI link, regulators,
debugfs or sysfs. debugfs is not mounted on the unit and was left that way. The full decoded init
and off tables of both panels are in `panel_init_decoded.txt` next to this file.

## 1. Identity

| | Top | Bottom |
|---|---|---|
| DT node | `soc/qcom,mdss_mdp@ae00000/qcom,mdss_dsi_nv3051f_720p_video` | `.../qcom,mdss_dsi_nv3051f_sec_720p_video` |
| Panel name | `nv3051f 720x1200 video mode dsi panel 2lane` | `nv3051f sec 720x960 video mode dsi panel 2lane` |
| Display node | `qcom,dsi-display-primary`, DSI ctrl 0 / phy 0 | `qcom,dsi-display-secondary`, ctrl 1 / phy 1 |
| Boot selection | `msm_drm.dsi_display0=qcom,mdss_dsi_nv3051f_720p_video:` on the cmdline | secondary picked by `qcom,dsi-default-panel` |
| Mode | DSI video, non-burst sync events, 2 lanes, 24 bpp, 60 Hz | same |
| Timings | h 720+46 fp+44 bp+2 pw, v 1200+26+35+2, link 741.2 Mbps/lane | h 720+10+15+8, v 960+92+90+8, link 625.8 Mbps/lane |
| Backlight | PMIC PWM (pmxr2230 pwms@ea00), 100 us period, levels 1..255 | PWM (pwms@eb00) per `sec-bl-pmic-control-type`, 255 max |
| Rails (DT) | vddio 1.8 V, vci 3.3 V (`dsi_panel_pwr_supply_nv3051f`), vdd | same entries plus GPIO regulators @2/@3 |
| Reset | high 10 ms, low 10 ms, high 10 ms | same |
| TE | DCS TE, not used in video mode | same |

Driver IC: **NewVision NV3051F** (Shanghai New Vision Microelectronics), on both panels. Same family
as the NV3051D in the RG353/RG503 class handhelds (mainline has a `newvision,nv3051d` panel driver
with an init table of the same shape: `FF 30 / FF 52 / FF page` unlock, page 01 power, page 02 gamma,
page 03 GIP). Glass vendor is not named anywhere in the DT (no demura id for the bottom; top has a
`qcom,demura-panel-id` that is a Qualcomm reference placeholder, not a vendor code).

The two tables are the same IC config on two different glasses: page 02 gamma is byte-identical,
page 01 differs in three bytes, page 03 (GIP) differs in its gate-signal timing bytes.

## 2. Init sequence structure (both panels)

All commands are DCS short writes (0x15, one parameter), sent in LP mode. No per-command delays
except sleep-out (200 ms) and display-on (100 ms). Off table: 0x28 (16 ms), 0x10 (50 ms).

Page select is three writes: `FF 30`, `FF 52`, `FF nn`. Pages used: 01, 02, 03, 00.

### Page 01: power and analog (top / bottom where they differ)

| Reg | Top | Bottom | Likely meaning (NV305x family, public init tables, not a datasheet) | Confidence |
|---|---|---|---|---|
| E3 | 00 | 00 | page 01 OTP/enable latch control | low |
| 20 | 90 | 90 | power control / pump enable | low |
| 25 | 0A | (not sent, IC default) | gate rail level (VGH/VGL step) | low |
| 28 | 5F | 5F | gate or source rail level | low |
| 29 | C4 | **C3** | **glass trim, VCOM candidate** | medium |
| 2A | AF | **BF** | **glass trim, VCOM candidate** | medium |
| 30 | 58 | 58 | source/pump setting | low |
| 37 38 39 | 9C A7 1F | same | the "9C A7" pair is present in every NV305x table seen publicly; commonly labelled VCOM adjust or GVDDP/GVDDN reference | low-medium |
| 44, 49 | 00, 3C | same | | unknown |
| 59, 5C | FE, 00 | same | | unknown |
| 80 | 20 | same | | unknown |
| 91 92 | 77 77 | same | gate rail (VGH / VGL) regulation, symmetric pair | medium |
| A0 A1 A3 A4 | 55 50 58 9C | same | source amp / reference block (GVDD/GVCL type) | low |
| A7..B8 | 02 01 01 FC 28 06 06 06 03 08 26 28 28 03 08 26 08 26 | same | timing block (source output / precharge / equalize timings) | low |
| C0..C3 | 00 00 00 0F | same | | unknown |

Why 0x29/0x2A are the VCOM candidates: VCOM is the one value a panel maker trims per glass, and these
are the only page 01 bytes besides 0x25 that differ between the two glasses. That is inference, not
a datasheet fact; confirm it before relying on it.

### Page 02: gamma

B0..C1 (18 bytes) is the positive-polarity gamma curve and D0..E1 (18 bytes) the negative one. Both
are monotonic ramps from 00 to 3F/43 with the usual NV/ST shape, so this mapping is solid. Identical
on both panels:

```
pos B0..C1: 00 0F 12 32 24 3F 25 3F 0E 06 11 10 10 13 1B 10 17 08
neg D0..E1: 00 0D 12 2A 2E 3F 29 43 10 08 13 10 12 13 1F 1A 1F 0A
```

### Page 03: GIP (gate-in-panel scan signals)

04..0B, 28..2D, 34..37, 40..59, 80..A9: STV/CKV clock and output mapping. The top/bottom differences
(28..2D, 44..49, 54..59: top 44/CA..D0, bottom 33/DA..E0) are the gate clock rise/fall timing for the
two scan heights. These set how long each row's gate is open (the LC charging window).

### Page 00 tail

`36 01` (MADCTL: one flip bit, mirrored scan), `53 2C` (WRCTRLD: BCTRL + DD + BL on; panel-side
backlight control block on, but brightness is via the SoC PWM, not DCS 0x51), `11` sleep out, `29`
display on.

No register in either table is labelled or behaves like a response-time compensation / overdrive
enable. NV3051 class TCONs are video-mode, line-buffer only, with no frame memory, so true per-pixel
overdrive inside the IC is not expected to exist (same conclusion as the KPA ST7123).

## 3. Read-only DCS reads: not done, and why

- The msm_drm stack has no documented userspace read node. The DSI debugfs entries (when debugfs is
  mounted) are for command injection, which is a write path; mounting debugfs would itself be a
  change on a console in use.
- Any manufacturer register read on the NV3051F needs the page unlock (`FF 30 52 nn`) first, which
  is a write that changes the IC state. Only standard DCS reads (0x0A power mode, 0x0C pixel format,
  0xDA..0xDC ID) are side-effect free, and there is no safe pure-read route to send even those.
- Conclusion: no reads were performed. Current values are the init-table values above; nothing
  rewrites them after boot (no other panel command sets in the DT besides on/off).

## 4. Levers per panel

Causes as in `/work/kpa/BFI_AND_OVERDRIVE.md`: A = LC response, B = sample-and-hold.

| Lever | Where | Top now | Bottom now | What a change would do | Risk |
|---|---|---|---|---|---|
| VCOM (candidate) | p01 29/2A | C4/AF | C3/BF | re-centre the DC midpoint; no response gain on its own, needed when rails move | wrong value: flicker on dot/column patterns, image retention (the pairmini lesson). Per-glass, so top and bottom must be tuned separately |
| Gate rails VGH/VGL | p01 91/92 (likely), 25/28 | 77/77, 0A, 5F | 77/77, -, 5F | harder gate charge, rows settle faster within the line time | inverted/washed image past the limit; higher stress; must be paired with a VCOM sweep |
| Source references (GVDD/GVCL type) | p01 A0..A4 | 55 50 58 9C | same | bigger source swing = faster G2G (the pairmini AVDD/AVEE win) | brightness/contrast shift, lines, retention from DC imbalance; highest stress class |
| Pump / power | p01 20, 30, 80 | 90, 58, 20 | same | rail stiffness under load | unknown encoding; can blank or brown out the panel |
| Gamma | p02 B0..C1 / D0..E1 | above | same | static mid-tone steepening, a weak static stand-in for overdrive | banding, colour shift; the SoC side (SDE GC/PCC, SF shader overdrive already in `overdrive_sf_wip.patch`) can do the same with no panel risk |
| GIP / gate timing | p03 | above | different | wider gate-on window per row, more charge time | blank or half-blank screen on wrong values (KPA D7 result); interdependent bytes, impractical |
| Refresh / porches | DT timings | 60 Hz, link 741 Mbps | 60 Hz, link 626 Mbps | cause B; both panels have large porch slack (bottom vfp+vbp = 182 lines) so a modest rate increase via porch trim is possible without raising the link rate | panel may not lock above its rated rate; LC gets less settle time (worsens A) |
| Backlight strobe / BFI | SoC PWM, 100 us period | 1..255 | 1..255 | cause B, the KPA-proven path | brightness loss, flicker; no panel registers involved |

### Risk notes

- Every panel register change only takes effect if sent; on this platform that means editing the
  DT on-command (dtbo) or injecting commands over DSI in video mode. Both are writes and were out of
  scope. The IC reloads its OTP/defaults on reset, so a bad value is recoverable by a power cycle as
  long as it is not baked into the dtbo.
- The retention mechanism is the same as on the KPA and pairmini: any change to rails or source
  references moves the drive midpoint; without a matching VCOM re-centre the panel builds a DC bias
  and shows sticking images. Always sweep VCOM after a rail change, per panel.
- Two different glasses: values tuned on the top panel must not be copied to the bottom.

## 5. Suggested order if write work is approved later

1. SoC-side software overdrive and BFI first (no panel risk; same as the KPA conclusion).
2. Confirm the VCOM register with a single-step test on 29/2A only (one byte, one panel, flicker test
   pattern, power cycle to restore).
3. Only then rails (91/92, A0..A4) together with a VCOM sweep, one panel at a time.

## 6. Live write experiments on the TOP panel (2026-12-21, owner authorised)

Full data in `CALIBRATION_1221.md`. Summary for future work:

- Write path: `/sys/kernel/debug/dri/0/DSI-1/tx_cmd` (DSI-1 = top, ctrl 0; DSI-2 = bottom). Every
  byte needs a `0x` prefix (`kstrtoint(token, 0)`), layout `type last vc flags wait len_hi len_lo
  payload`. Proven with DCS 0x21/0x20 (inversion) and a page 02 gamma change. Helper
  `/data/local/tmp/nvreg.sh <page> w|r ...` (copy in `cam/nvreg.sh`) does the `FF 30 / FF 52 / FF nn`
  unlock and returns to page 00.
- Reads: `rx_cmd` with `0x01 0x06 0x01 0x00 0x01 0x00 0x00 0x01 0x0A` returns DCS 0x0A = 0x9c.
  Manufacturer registers on pages 01/02 read back 0x00: no readback of the trims.
- Restore: a screen off/on (power key) re-sends the whole init table; verified with a gamma change.
  Nothing is persisted by these writes.
- Measured (native response, overdrive off, steps of 0x10 around stock): 29, 2A (VCOM candidates),
  91, 92, A0, A1, A3, A4, 37, 38, 25, 30 show no effect on the trail, the gray level or the
  camera's flicker metric. 91 = 87 corrupted the picture; 28 = 6F drew a black vertical band (both
  recovered by writing stock).
- 28 (stock 5F) lowered to 1F..4F: about 15% faster native falls and 8% faster rises, repeated in
  shuffled order, no retention (60 s static UI, then gray, nothing at +-1%) and no flicker change.
  With the calibrated software overdrive on it gives nothing measurable, so it is NOT recommended.
  If it is ever wanted (for example overdrive off by default), the way to ship it would be the top
  panel's on-command table in the dtbo (`qcom,mdss-dsi-on-command`, page 01 entry `15 00 00 00 00 00
  02 28 5F` -> `28 3F`), never a runtime write, and only after a longer retention soak.
- VCOM centre could not be located: the camera does not resolve the flicker of a 0x10 VCOM step. The
  factory trim stays.

Update 2026-12-21 evening: top panel `28 = 3F` baked into the dtbo on the owner's request (see
`display/README.md`, "Baking a panel register into the dtbo"). Bottom panel stock.
