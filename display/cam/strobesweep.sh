#!/bin/bash
# strobesweep.sh <name> "<label> <knobs>" ... : four box pattern on the Green Hill sky colour,
# BFI left as it is, 25 fps 4K clips, odstrobe.py per condition, then chan.py on all.
CAM=$(cd "$(dirname "$0")" && pwd); S=${RGDDS_SERIAL:-6d86ffd}; A="adb -s $S shell"
N=$1; shift; OUT=$CAM/runs/$N; mkdir -p $OUT
FIELD=${FIELD:-rgb,0866E6,m}
$A setprop sys.gammaos.overdrive.pattern "$FIELD"
i=0
for c in "$@"; do
  set -- $c; L=$1; K=$2; i=$((i+1))
  $A setprop sys.gammaos.overdrive.od "$K"; sleep 2
  C=$(bash $CAM/clip.sh ${SEC:-10} 3840x2160 25 2>/dev/null | head -1)
  python3 $CAM/odstrobe.py "${C%.mkv}" --label "$L [$K]" --json $OUT/$(printf %02d $i)_$L.json
  rm -rf "${C%.mkv}" "$C"
done
$A setprop sys.gammaos.overdrive.od '""'
$A setprop sys.gammaos.overdrive.pattern 0
python3 $CAM/chan.py $OUT/*.json
