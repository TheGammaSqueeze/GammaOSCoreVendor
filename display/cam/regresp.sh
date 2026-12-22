#!/bin/bash
# regresp.sh <name> <od knobs> "label reg val stock" ... : native response of the TOP panel per page 01
# register value. For each: write the value, 6 s clip of the moving four box pattern, write stock back.
# "stock - - -" measures with nothing written. Ends with lab.py over all.
CAM=$(cd "$(dirname "$0")" && pwd); A="adb -s ${RGDDS_SERIAL:-6d86ffd} shell"; N=$1; K=$2; shift 2; OUT=$CAM/runs/$N; mkdir -p $OUT
$A setprop sys.gammaos.overdrive.pattern rgb,0866E6,m; $A setprop sys.gammaos.overdrive.od "$K"; sleep 3
i=0
for c in "$@"; do
  set -- $c; L=$1; i=$((i+1))
  [ "$($A 'dumpsys power | grep -c mWakefulness=Awake' | tr -d '\r')" = 1 ] || { echo "asleep, stopping"; break; }
  [ "$2" = - ] || { $A "sh /data/local/tmp/nvreg.sh 01 w $2 $3" >/dev/null; sleep 1; }
  C=$(bash $CAM/clip.sh ${SEC:-6} 1920x1080 25 2>/dev/null | head -1)
  # stock back, then a screen off and on: the panel gets its whole init table again
  [ "$2" = - ] || $A "sh /data/local/tmp/nvreg.sh 01 w $2 $4 >/dev/null; sh /data/local/tmp/key.sh pmic_pwrkey 116 >/dev/null; sleep 2; sh /data/local/tmp/key.sh pmic_pwrkey 116 >/dev/null; sleep 4"
  python3 $CAM/odstrobe.py "${C%.mkv}" --label "$L" --json $OUT/$(printf %02d $i)_$L.json 2>/dev/null || echo "$L: NO PICTURE in the clip"
  rm -rf "${C%.mkv}" "$C"
done
$A 'setprop sys.gammaos.overdrive.od ""; setprop sys.gammaos.overdrive.pattern ""'
python3 $CAM/lab.py $OUT/*.json
echo DONE
