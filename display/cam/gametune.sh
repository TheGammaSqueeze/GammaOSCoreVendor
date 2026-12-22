#!/bin/bash
# gametune.sh <name> "<label> <knobs>" ... : for each overdrive profile, set the live knobs, record a
# 3 s 4K clip of the running game and keep its frames in runs/<name>/<label>/. The persisted user
# setting is not touched; the live knobs are cleared at the end.
CAM=$(cd "$(dirname "$0")" && pwd)
S=${RGDDS_SERIAL:-6d86ffd}; A="adb -s $S shell"
N=$1; shift; OUT=$CAM/runs/$N; mkdir -p $OUT
for c in "$@"; do
  set -- $c; L=$1; K=$2
  $A setprop sys.gammaos.overdrive.od "$K"
  sleep 2
  C=$(bash $CAM/clip.sh 3 3840x2160 30 2>/dev/null | head -1)
  mkdir -p $OUT/$L; mv "${C%.mkv}"/f_*.jpg $OUT/$L/ 2>/dev/null; rm -rf "${C%.mkv}" "$C"
  echo "$L [$K]: $(ls $OUT/$L | wc -l) frames"
done
$A setprop sys.gammaos.overdrive.od '""'
