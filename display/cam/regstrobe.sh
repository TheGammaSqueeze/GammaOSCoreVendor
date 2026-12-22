#!/bin/bash
# regstrobe.sh <name> "<label> <reg> <val>" ... : top panel page 01 register, live, BFI as it is,
# baked overdrive profile, sky-blue four box pattern; stock written back after each condition.
# WARNING: page 01 0x20 and 0x80 (charge pump / power) left the top panel glitching after the
# stock bytes were written back (2026-12-22); only a reboot (full panel init) cleared it.
# "stock" as reg = no write. A still of each condition is kept for the picture check.
CAM=$(cd "$(dirname "$0")" && pwd); A="adb -s ${RGDDS_SERIAL:-6d86ffd} shell"
N=$1; shift; OUT=$CAM/runs/$N; mkdir -p $OUT
declare -A STOCK=([20]=90 [80]=20 [28]=5F)
$A setprop sys.gammaos.overdrive.pattern rgb,0866E6,m
i=0
for c in "$@"; do
  set -- $c; L=$1; R=$2; V=$3; i=$((i+1))
  [ "$R" != stock ] && $A sh /data/local/tmp/nvreg.sh 01 w $R $V >/dev/null
  sleep 2
  C=$(bash $CAM/clip.sh ${SEC:-30} 3840x2160 25 2>/dev/null | head -1)
  cp "${C%.mkv}/f_0100.jpg" $OUT/${L}.jpg 2>/dev/null
  python3 $CAM/odstrobe.py "${C%.mkv}" --label "$L" --json $OUT/$(printf %02d $i)_$L.json
  rm -rf "${C%.mkv}" "$C"
  [ "$R" != stock ] && $A sh /data/local/tmp/nvreg.sh 01 w $R ${STOCK[$R]} >/dev/null
done
$A setprop sys.gammaos.overdrive.pattern 0
python3 $CAM/chan.py $OUT/*.json
