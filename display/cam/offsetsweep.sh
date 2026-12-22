#!/bin/bash
# offsetsweep.sh <name> <offset_us> ... : BFI lit window start after vblank, top panel, baked
# overdrive profile, sky-blue four box pattern, 30 s 25 fps clips, odstrobe + chan.
CAM=$(cd "$(dirname "$0")" && pwd); A="adb -s ${RGDDS_SERIAL:-6d86ffd} shell"
N=$1; shift; OUT=$CAM/runs/$N; mkdir -p $OUT
$A setprop sys.gammaos.overdrive.pattern rgb,0866E6,m
i=0
for o in "$@"; do
  i=$((i+1)); $A sh /data/local/tmp/bfi_set.sh top_offset_us=$o bottom_offset_us=$o >/dev/null; sleep 3
  C=$(bash $CAM/clip.sh ${SEC:-30} 3840x2160 25 2>/dev/null | head -1)
  python3 $CAM/odstrobe.py "${C%.mkv}" --label "off$o" --json $OUT/$(printf %02d $i)_o$o.json
  rm -rf "${C%.mkv}" "$C"
done
$A sh /data/local/tmp/bfi_set.sh top_offset_us=16000 bottom_offset_us=16000 >/dev/null
$A setprop sys.gammaos.overdrive.pattern 0
python3 $CAM/chan.py $OUT/*.json
